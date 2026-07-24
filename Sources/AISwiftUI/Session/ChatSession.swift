import Foundation
import Observation

/// The main SwiftUI-facing chat session object.
///
/// `ChatSession` manages the full lifecycle of a chat conversation:
/// optimistic user message appending, assistant response streaming,
/// cancellation, regeneration, tool-result round-trips, and error handling.
///
/// Observe `messages`, `status`, and `error` from SwiftUI views.
///
/// ```swift
/// let session = ChatSession(id: conversationID, transport: transport)
/// await session.send(.user(text: "Hello"))
/// ```
@MainActor
@Observable
public final class ChatSession: Identifiable {

    // MARK: - Public Observable State

    public let id: String

    /// The ordered list of messages in the conversation.
    public internal(set) var messages: [UIMessage]

    /// The current lifecycle status.
    public internal(set) var status: ChatStatus

    /// The last error, if `status == .error`.
    public internal(set) var error: (any Error)?

    /// The finish reason from the last completed stream (e.g. "stop", "length").
    public private(set) var finishReason: String?

    /// Set to `true` when the last stream was aborted.
    public private(set) var isAborted: Bool = false

    // MARK: - Callbacks

    /// Called when the assistant message is fully received.
    public var onFinish: ((UIMessage, String?) -> Void)?

    /// Called when a stream error occurs.
    public var onError: ((any Error) -> Void)?

    /// Called for each `data-*` chunk received.
    public var onData: ((String, Any) -> Void)?

    /// Called when a tool part transitions to `.inputAvailable`.
    /// Return a `JSONValue` to auto-record the result; return `nil` to handle manually.
    public var onToolCall: ((ToolInvocationPart) async -> JSONValue?)?

    /// When set, evaluated after each `addToolOutput`.
    /// If it returns `true` and status is `.ready`, the session auto-resubmits.
    public var sendAutomaticallyWhen: (([UIMessage]) async -> Bool)?

    /// Word-level smoothing delay. Set to enable smooth stream rendering.
    public var smoothStreamDelay: Duration?

    /// Runtime validators for `data-{name}` chunks, keyed by the FULL chunk type
    /// (e.g. `"data-usage"`). A registered chunk whose payload fails validation halts
    /// the stream with a `DataPartValidationError` (v7 parity). No entry ⇒ permissive.
    public var dataPartSchemas: [String: DataPartValidator] = [:]

    // MARK: - Attachments

    /// The uploader for pending attachments. Set to enable attachment pipeline.
    public var attachmentUploader: (any AttachmentUploader)?

    /// Attachments staged for the next send.
    public internal(set) var pendingAttachments: [PendingAttachment] = []

    // MARK: - Internal state

    let transport: any ChatTransport
    private var streamTask: Task<Void, Never>?
    // Fire-and-forget tool-execution tasks spawned from applyChunk. Tracked so that
    // stop() can cancel them — otherwise a tool Task outlives a cancelled stream and
    // can call addToolOutput / trip autoResubmit after the user stopped.
    private var spawnedToolTasks: Set<Task<Void, Never>> = []

    /// Current tool-call iteration depth; reset to 0 on each `send`/`regenerate`.
    var toolIterationCount: Int = 0

    // MARK: - Init

    public init(
        id: String,
        transport: any ChatTransport,
        messages: [UIMessage] = []
    ) {
        self.id = id
        self.transport = transport
        self.messages = messages
        self.status = .ready
    }

    // MARK: - Public API

    /// Send a new user message and start streaming the assistant response.
    public func send(_ message: NewUIMessage, options: ChatRequestOptions? = nil) async {
        guard status == .ready || status == .error else { return }
        error = nil
        status = .submitted
        toolIterationCount = 0
        // A new submission clears any prior abort/stop so autoResubmit can run again.
        isAborted = false

        var outgoing = message
        if !pendingAttachments.isEmpty, let uploader = attachmentUploader {
            let toUpload = pendingAttachments
            pendingAttachments.removeAll()
            do {
                let uploaded = try await withThrowingTaskGroup(of: FilePart.self) { group in
                    for attachment in toUpload {
                        group.addTask { try await uploader.upload(attachment) }
                    }
                    var results: [FilePart] = []
                    for try await part in group { results.append(part) }
                    return results
                }
                outgoing.files += uploaded
            } catch {
                self.error = error
                self.status = .error
                onError?(error)
                return
            }
        }

        messages.append(outgoing.makeMessage())

        let assistantId = UUID().uuidString
        messages.append(UIMessage(id: assistantId, role: .assistant, parts: []))
        await streamAssistant(assistantId: assistantId, options: options, toolIteration: 0)
    }

    /// Stop the current stream. Status will return to `.ready`.
    public func stop() {
        streamTask?.cancel()
        streamTask = nil
        // Cancel any in-flight tool-execution Tasks so they cannot resubmit a
        // cancelled stream after stop returns.
        for task in spawnedToolTasks { task.cancel() }
        spawnedToolTasks.removeAll()
        // Mark aborted so autoResubmitIfNeeded (gated on !isAborted) refuses to
        // resubmit a stream the user cancelled. Cancellation is cooperative and the
        // spawned tool Task may still complete after stop(); isAborted is the hard gate.
        isAborted = true
        if status == .streaming || status == .submitted {
            status = .ready
        }
    }

    /// Remove the last assistant message and re-send the last user message.
    public func regenerate(options: ChatRequestOptions? = nil) async {
        guard status == .ready || status == .error else { return }

        // Capture the assistant message being regenerated so the server knows which
        // message slot this regenerate targets (v7 wire `messageId`).
        let regenerateTargetId = messages.last(where: { $0.role == .assistant })?.id

        while let last = messages.last, last.role == .assistant {
            messages.removeLast()
        }
        guard messages.last?.role == .user else { return }

        error = nil
        status = .submitted
        toolIterationCount = 0
        isAborted = false

        let assistantId = UUID().uuidString
        messages.append(UIMessage(id: assistantId, role: .assistant, parts: []))
        await streamAssistant(
            assistantId: assistantId, options: options, toolIteration: 0,
            trigger: .regenerateMessage, messageId: regenerateTargetId
        )
    }

    /// Clears any prior abort/stop so a new legitimate stream may autoResubmit again.
    /// Used by entry points declared outside this file (the `isAborted` setter is file-private).
    func clearAbortedState() {
        isAborted = false
    }

    /// Clear the current error and reset status to `.ready`.
    public func clearError() {
        error = nil
        if status == .error { status = .ready }
    }

    // MARK: - Internal streaming

    func streamAssistant(
        assistantId: String,
        options: ChatRequestOptions?,
        toolIteration: Int,
        trigger: ChatTrigger = .submitMessage,
        messageId: String? = nil
    ) async {
        toolIterationCount = toolIteration
        // Send history WITHOUT the trailing empty assistant placeholder (matches AI SDK Node behavior).
        // The placeholder remains in self.messages for optimistic UI rendering.
        let outgoingMessages = Array(messages.dropLast())
        let request = TransportSendRequest(
            id: id, messages: outgoingMessages, options: options,
            trigger: trigger, messageId: messageId
        )
        // Cache the assistant message index to avoid O(n) scan per chunk
        var context = ChunkApplyContext(
            reducer: UIMessageStreamReducer(messageId: assistantId),
            currentAssistantId: assistantId,
            assistantIdx: messages.count - 1,
            shouldTrackTools: onToolCall != nil && toolIteration < ChatSession.maxToolIterations,
            options: options
        )

        let task = Task { [weak self] in
            guard let self else { return }
            do {
                await MainActor.run { self.status = .streaming }
                let rawStream = transport.send(request)
                let stream: AsyncThrowingStream<UIMessageChunk, any Error>
                if let delay = smoothStreamDelay {
                    stream = smoothStream(rawStream, delay: delay)
                } else {
                    stream = rawStream
                }
                for try await chunk in stream {
                    if Task.isCancelled { break }
                    do {
                        try await MainActor.run { try self.applyChunk(chunk, context: &context) }
                    } catch {
                        // Schema-validation failure (or any apply error): halt the stream.
                        await MainActor.run {
                            self.handleStreamError(error, assistantId: context.currentAssistantId)
                        }
                        return
                    }
                }
                await MainActor.run {
                    if !Task.isCancelled {
                        self.finalizeStream(
                            assistantId: context.currentAssistantId, reducer: context.reducer
                        )
                    }
                }
            } catch {
                await MainActor.run {
                    self.handleStreamError(error, assistantId: context.currentAssistantId)
                }
            }
        }

        streamTask = task
        await task.value
        streamTask = nil
    }

    private struct ChunkApplyContext {
        var reducer: UIMessageStreamReducer
        var currentAssistantId: String
        let assistantIdx: Int
        let shouldTrackTools: Bool
        let options: ChatRequestOptions?
    }

    private func applyChunk(_ chunk: UIMessageChunk, context: inout ChunkApplyContext) throws {
        // Schema-validation gate (v7 `processUIMessageStream`): runs BEFORE the
        // reducer and BEFORE onData so an invalid payload never reaches app code.
        // A registered type with a failing payload hard-throws and halts the stream.
        if case .data(let name, let payload, _, _) = chunk {
            let fullType = "data-\(name)"
            if let validator = dataPartSchemas[fullType],
               let validationError = validator(payload) {
                throw validationError
            }
        }

        if case .start(let serverId, _) = chunk {
            if context.assistantIdx < messages.count,
               messages[context.assistantIdx].id == context.currentAssistantId {
                let old = messages[context.assistantIdx]
                messages[context.assistantIdx] = UIMessage(
                    id: serverId, role: old.role,
                    parts: old.parts, createdAt: old.createdAt
                )
            }
            context.currentAssistantId = serverId
            context.reducer = UIMessageStreamReducer(messageId: serverId)
        }

        // Snapshot tool state only when tracking tools (avoids hot-path alloc)
        let prevInputAvailable: Set<String>?
        if context.shouldTrackTools {
            prevInputAvailable = Set(
                context.reducer.message.toolInvocations
                    .filter { $0.state == .inputAvailable }
                    .map { $0.toolCallId }
            )
        } else {
            prevInputAvailable = nil
        }

        context.reducer.apply(chunk)
        if context.assistantIdx < messages.count {
            messages[context.assistantIdx] = context.reducer.message
        }

        if case .data(let name, let payload, _, _) = chunk {
            onData?(name, payload.rawValue)
        }
        if case .abort(let reason) = chunk {
            isAborted = true
            let err = AbortError(reason: reason)
            error = err
            onError?(err)
        }

        guard let prev = prevInputAvailable else { return }
        let newlyReady = context.reducer.message.toolInvocations.filter {
            $0.state == .inputAvailable && !prev.contains($0.toolCallId)
        }
        // Provider-executed tools ran server-side; the client must NOT execute them
        // via onToolCall (trust boundary: providerExecuted is server-asserted).
        let clientExecutable = newlyReady.filter { !$0.providerExecuted }
        guard !clientExecutable.isEmpty else { return }
        let options = context.options
        let task = Task { [weak self] in
            guard let self else { return }
            await self.runToolCalls(clientExecutable, options: options)
        }
        // Track so stop() can cancel in-flight tool work; completed tasks are
        // cancelled harmlessly and cleared on the next stop()/stream.
        spawnedToolTasks.insert(task)
    }

    /// Executes a batch of newly-ready tool calls via `onToolCall` and records outputs.
    private func runToolCalls(_ tools: [ToolInvocationPart], options: ChatRequestOptions?) async {
        // Defence-in-depth: if stop() cancelled this Task, drop it before executing
        // tools / recording outputs. (autoResubmitIfNeeded also gates on !isAborted.)
        guard !Task.isCancelled else { return }
        for tip in tools {
            if Task.isCancelled { break }
            if let result = await onToolCall?(tip) {
                await addToolOutput(toolCallId: tip.toolCallId, output: result, options: options)
            }
        }
    }

    private func finalizeStream(assistantId: String, reducer: UIMessageStreamReducer) {
        finishReason = reducer.finishReason
        isAborted = reducer.isAborted
        if let idx = messages.firstIndex(where: { $0.id == assistantId }) {
            onFinish?(messages[idx], reducer.finishReason)
        }
        status = .ready
    }

    private func handleStreamError(_ streamError: any Error, assistantId: String) {
        if let idx = messages.firstIndex(where: { $0.id == assistantId }),
           messages[idx].primaryText.isEmpty,
           messages[idx].toolInvocations.isEmpty {
            messages.remove(at: idx)
        }
        error = streamError
        status = .error
        onError?(streamError)
    }
}

// MARK: - AbortError

/// Emitted when an `abort` chunk is received from the server.
public struct AbortError: Error, Sendable, CustomStringConvertible {
    public let reason: String?
    public var description: String { reason ?? "Stream aborted by server" }
}
