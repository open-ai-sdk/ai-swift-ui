import Foundation

/// Applies a sequence of `UIMessageChunk` values to produce an incrementally-updated
/// assistant `UIMessage`.
///
/// The reducer is a value type; callers maintain state across calls.
/// Typical usage: create one reducer per assistant message, feed all chunks in order.
public struct UIMessageStreamReducer: Sendable {

    /// The message being constructed. Callers read this after each `apply` call.
    public private(set) var message: UIMessage

    /// Set when a terminal `error` chunk is received.
    public private(set) var error: String?

    /// Set to `true` when a `finish` chunk is received.
    public private(set) var isFinished: Bool = false

    /// The finish reason from the `finish` chunk (e.g. "stop", "length").
    public private(set) var finishReason: String?

    /// Set to `true` when an `abort` chunk is received.
    public private(set) var isAborted: Bool = false

    // MARK: - Private mutable state

    // Tracks open text/reasoning block indices by their id. Reset on `finish-step`
    // (v7 resets ONLY these, never tool indices — late tool chunks survive).
    private var textBlockIndices: [String: Int] = [:]
    private var reasoningBlockIndices: [String: Int] = [:]

    // Tracks tool invocation part indices by toolCallId. Persists across steps so a
    // later `tool-output-available` for a previous-step tool still resolves.
    private var toolPartIndices: [String: Int] = [:]

    // Accumulated raw tool-input deltas per toolCallId for partial-JSON parsing.
    private var partialToolText: [String: String] = [:]

    public init(messageId: String) {
        self.message = UIMessage(id: messageId, role: .assistant, parts: [])
    }

    /// Apply a single chunk, mutating the reducer's `message` state.
    public mutating func apply(_ chunk: UIMessageChunk) {
        switch chunk {
        case .start(let msgId, let metadata):
            resetState(messageId: msgId)
            mergeMetadata(metadata)
        case .startStep:
            // v7: a step boundary part marks where each model step begins.
            message.parts.append(.stepStart)
        case .finishStep:
            // Reset ONLY text/reasoning index maps; tool indices persist (v7 parity).
            // Force-complete any still-streaming text/reasoning part (handles a
            // missing or out-of-order *-end chunk).
            finishStep()
        case .finish(let reason, let metadata):
            isFinished = true
            finishReason = reason
            mergeMetadata(metadata)
        case .error(let text):
            error = text
        case .textStart, .textDelta, .textEnd:
            applyTextChunk(chunk)
        case .reasoningStart, .reasoningDelta, .reasoningEnd:
            applyReasoningChunk(chunk)
        case .toolInputStart, .toolInputDelta, .toolInputAvailable, .toolOutputAvailable,
             .toolInputError, .toolOutputError, .toolOutputDenied, .toolApprovalRequest:
            applyToolChunk(chunk)
        case .toolApprovalResponse:
            applyApprovalResponse(chunk)
        case .source(let id, let url, let title):
            message.parts.append(.sourceURL(SourceURLPart(id: id, url: url, title: title)))
        case .sources(let list):
            for src in list { message.parts.append(.sourceURL(src)) }
        case .data(let name, let payload, let isTransient, let dataId):
            applyDataChunk(name: name, payload: payload, isTransient: isTransient, dataId: dataId)
        case .messageMetadata(let metadata):
            mergeMetadata(metadata)
        case .abort(let reason):
            isAborted = true
            error = reason ?? "aborted"
        case .sourceURL(let sourceId, let url, let title, let providerMetadata):
            message.parts.append(.sourceURL(SourceURLPart(
                id: sourceId, url: url, title: title, providerMetadata: providerMetadata
            )))
        case .sourceDocument(let sourceId, let mediaType, let title, let filename, let providerMetadata):
            message.parts.append(.sourceDocument(SourceDocumentPart(
                id: sourceId, title: title, mediaType: mediaType, url: nil, content: nil,
                filename: filename, providerMetadata: providerMetadata
            )))
        case .file(let url, let mediaType, let filename, let providerMetadata):
            var fp = FilePart(url: url, mediaType: mediaType, filename: filename)
            fp.providerMetadata = providerMetadata
            message.parts.append(.file(fp))
        case .image(let url, let mediaType, let thoughtSignature):
            // v7: images are file parts. Gemini thoughtSignature is carried in
            // providerMetadata (read back via FilePart.thoughtSignature).
            var fp = FilePart(url: url, mediaType: mediaType)
            if let sig = thoughtSignature {
                fp.providerMetadata = .object(["gemini": .object(["thoughtSignature": .string(sig)])])
            }
            message.parts.append(.file(fp))
        case .reasoningFile(let url, let mediaType, let providerMetadata):
            var fp = FilePart(url: url, mediaType: mediaType)
            fp.providerMetadata = providerMetadata
            message.parts.append(.reasoningFile(fp))
        case .custom(let kind, let providerMetadata):
            message.parts.append(.custom(CustomContentPart(kind: kind, providerMetadata: providerMetadata)))
        }
    }

    // MARK: - Step handling

    private mutating func finishStep() {
        textBlockIndices = [:]
        reasoningBlockIndices = [:]
        for i in message.parts.indices {
            switch message.parts[i] {
            case .text(var p) where p.state == .streaming:
                p.state = .done
                message.parts[i] = .text(p)
            case .reasoning(var p) where p.state == .streaming:
                p.state = .done
                message.parts[i] = .reasoning(p)
            default:
                break
            }
        }
    }

    // MARK: - Text / Reasoning

    private mutating func applyTextChunk(_ chunk: UIMessageChunk) {
        switch chunk {
        case .textStart(let id):
            textBlockIndices[id] = message.parts.count
            message.parts.append(.text(TextPart(text: "", state: .streaming)))
        case .textDelta(let id, let delta):
            guard let idx = textBlockIndices[id],
                  case .text(var p) = message.parts[idx] else { return }
            p.text += delta
            message.parts[idx] = .text(p)
        case .textEnd(let id):
            guard let idx = textBlockIndices[id],
                  case .text(var p) = message.parts[idx] else { return }
            p.state = .done
            message.parts[idx] = .text(p)
            textBlockIndices.removeValue(forKey: id)
        default: break
        }
    }

    private mutating func applyReasoningChunk(_ chunk: UIMessageChunk) {
        switch chunk {
        case .reasoningStart(let id):
            reasoningBlockIndices[id] = message.parts.count
            message.parts.append(.reasoning(ReasoningPart(reasoning: "", state: .streaming)))
        case .reasoningDelta(let id, let delta):
            guard let idx = reasoningBlockIndices[id],
                  case .reasoning(var p) = message.parts[idx] else { return }
            p.reasoning += delta
            message.parts[idx] = .reasoning(p)
        case .reasoningEnd(let id, let signature):
            guard let idx = reasoningBlockIndices[id],
                  case .reasoning(var p) = message.parts[idx] else { return }
            p.signature = signature
            p.state = .done
            message.parts[idx] = .reasoning(p)
            reasoningBlockIndices.removeValue(forKey: id)
        default: break
        }
    }

    // MARK: - Tool

    private mutating func applyToolChunk(_ chunk: UIMessageChunk) {
        switch chunk {
        case .toolInputStart(let tcId, let toolName, let extras):
            upsertToolPart(tcId: tcId) { p in
                p.toolName = toolName
                p.state = .inputStreaming
                p.input = .null
                Self.applyCallPhaseExtras(extras, to: &p)
            }
        case .toolInputDelta(let tcId, let inputTextDelta):
            // Accumulate raw deltas and parse a partial JSON object so the UI can
            // render tool input as it streams. State stays `.inputStreaming`.
            partialToolText[tcId, default: ""] += inputTextDelta
            // Drop an oversized buffer rather than retaining unbounded bytes until the
            // authoritative tool-input-available arrives (server trust boundary).
            if (partialToolText[tcId] ?? "").utf8.count > PartialJSON.maxBytes {
                partialToolText[tcId] = ""
            }
            let parsed = PartialJSON.decode(partialToolText[tcId] ?? "")
            mutateToolPart(tcId: tcId) { p in
                p.state = .inputStreaming
                if let parsed { p.input = parsed }
            }
        case .toolInputAvailable(let tcId, let toolName, let input, let extras):
            // Authoritative full input always overwrites any partial; clear the buffer.
            partialToolText.removeValue(forKey: tcId)
            upsertToolPart(tcId: tcId) { p in
                p.toolName = toolName
                p.state = .inputAvailable
                p.input = input
                Self.applyCallPhaseExtras(extras, to: &p)
            }
        case .toolOutputAvailable(let tcId, let output, let extras):
            guard let idx = findToolIndex(tcId),
                  case .toolInvocation(var p) = message.parts[idx] else { return }
            p.state = .outputAvailable
            p.output = output
            Self.mergeSticky(providerExecuted: extras.providerExecuted, into: &p)
            if let pm = extras.providerMetadata { p.resultProviderMetadata = pm }
            if let meta = extras.toolMetadata { p.toolMetadata = meta }
            if let preliminary = extras.preliminary { p.preliminary = preliminary }
            message.parts[idx] = .toolInvocation(p)
        case .toolInputError(let tcId, let toolName, let input, let errorText, let extras):
            upsertToolPart(tcId: tcId) { p in
                p.toolName = toolName
                p.state = .outputError
                p.input = input
                p.errorText = errorText
                Self.applyCallPhaseExtras(extras, to: &p)
            }
        case .toolOutputError(let tcId, let errorText, let extras):
            guard let idx = findToolIndex(tcId),
                  case .toolInvocation(var p) = message.parts[idx] else { return }
            p.state = .outputError
            p.errorText = errorText
            Self.mergeSticky(providerExecuted: extras.providerExecuted, into: &p)
            if let pm = extras.providerMetadata { p.resultProviderMetadata = pm }
            if let meta = extras.toolMetadata { p.toolMetadata = meta }
            message.parts[idx] = .toolInvocation(p)
        case .toolOutputDenied(let tcId):
            guard let idx = findToolIndex(tcId),
                  case .toolInvocation(var p) = message.parts[idx] else { return }
            p.state = .outputDenied
            message.parts[idx] = .toolInvocation(p)
        case .toolApprovalRequest(let approvalId, let tcId, let toolName, let input):
            upsertToolPart(tcId: tcId) { p in
                p.toolName = toolName
                p.state = .approvalRequested
                p.input = input
                p.approval = ToolApproval(id: approvalId)
            }
        default: break
        }
    }

    /// Writes the input-phase v7 fields (providerExecuted sticky, providerMetadata
    /// as call metadata, toolMetadata, title) shared by input chunks. Pure (no self).
    private static func applyCallPhaseExtras(_ extras: ToolChunkExtras, to p: inout ToolInvocationPart) {
        mergeSticky(providerExecuted: extras.providerExecuted, into: &p)
        if let pm = extras.providerMetadata { p.callProviderMetadata = pm }
        if let meta = extras.toolMetadata { p.toolMetadata = meta }
        if let title = extras.title { p.title = title }
    }

    /// providerExecuted is sticky: once true it stays true across subsequent chunks.
    private static func mergeSticky(providerExecuted: Bool?, into p: inout ToolInvocationPart) {
        if providerExecuted == true { p.providerExecuted = true }
    }

    private mutating func applyApprovalResponse(_ chunk: UIMessageChunk) {
        guard case .toolApprovalResponse(let approvalId, let approved, let reason,
                                         let providerExecuted, let providerMetadata) = chunk else { return }
        // Match by approval id (reverse scan mirrors v7 getToolInvocationByApprovalId).
        guard let idx = message.parts.lastIndex(where: {
            if case .toolInvocation(let p) = $0 { return p.approval?.id == approvalId }
            return false
        }), case .toolInvocation(var p) = message.parts[idx] else { return }

        let prior = p.approval
        p.state = .approvalResponded
        p.approval = ToolApproval(
            id: approvalId,
            approved: approved,
            reason: reason,
            isAutomatic: prior?.isAutomatic == true ? true : nil,
            signature: prior?.signature
        )
        // providerExecuted is sticky (OR-on-merge): once true it must not flip off,
        // or a later server false could re-expose a provider-executed tool to onToolCall.
        if providerExecuted == true { p.providerExecuted = true }
        if let providerMetadata { p.callProviderMetadata = providerMetadata }
        message.parts[idx] = .toolInvocation(p)
    }

    // MARK: - Tool part lookup

    /// Update an existing tool part by id, or append a new one. Reuses the index on
    /// id-collision (toolCallId is unique across steps within one assistant message).
    private mutating func upsertToolPart(
        tcId: String, mutation: (inout ToolInvocationPart) -> Void
    ) {
        if let idx = findToolIndex(tcId),
           case .toolInvocation(var p) = message.parts[idx] {
            mutation(&p)
            message.parts[idx] = .toolInvocation(p)
        } else {
            var p = ToolInvocationPart(toolCallId: tcId, toolName: "", state: .inputStreaming, input: .null)
            mutation(&p)
            toolPartIndices[tcId] = message.parts.count
            message.parts.append(.toolInvocation(p))
        }
    }

    private mutating func mutateToolPart(
        tcId: String, mutation: (inout ToolInvocationPart) -> Void
    ) {
        guard let idx = findToolIndex(tcId) else { return }
        guard case .toolInvocation(var p) = message.parts[idx] else { return }
        mutation(&p)
        message.parts[idx] = .toolInvocation(p)
    }

    /// Index of the tool part for `tcId`: index-map hit, else a reverse scan over
    /// all parts (v7 `getToolInvocation` fallback). Non-mutating to avoid exclusive
    /// self-access conflicts in callers that also read `message.parts`.
    private func findToolIndex(_ tcId: String) -> Int? {
        if let idx = toolPartIndices[tcId] { return idx }
        return message.parts.lastIndex {
            if case .toolInvocation(let p) = $0 { return p.toolCallId == tcId }
            return false
        }
    }

    // MARK: - Data + metadata

    private mutating func resetState(messageId: String) {
        message = UIMessage(id: messageId, role: .assistant, parts: [])
        textBlockIndices = [:]
        reasoningBlockIndices = [:]
        toolPartIndices = [:]
        partialToolText = [:]
    }

    /// Handles `data-*` chunks. `data-document-references` is promoted to
    /// `.sourceDocument` parts; all others land as generic `DataPart`.
    private mutating func applyDataChunk(name: String, payload: JSONValue, isTransient: Bool = false, dataId: String? = nil) {
        if isTransient {
            return
        }
        if name == "document-references", case .array(let items) = payload {
            for item in items {
                guard case .object(let obj) = item else { continue }
                let id = obj["id"]?.stringValue
                let title = obj["title"]?.stringValue
                message.parts.append(.sourceDocument(SourceDocumentPart(id: id, title: title)))
            }
        } else {
            let next = DataPart(name: name, data: payload, isTransient: isTransient, id: dataId)
            if let dataId,
               let idx = message.parts.firstIndex(where: {
                   guard case .data(let existing) = $0 else { return false }
                   return existing.name == name && existing.id == dataId
               }) {
                message.parts[idx] = .data(next)
            } else {
                message.parts.append(.data(next))
            }
        }
    }

    private mutating func mergeMetadata(_ metadata: [String: JSONValue]?) {
        guard let metadata else { return }
        if message.metadata == nil {
            message.metadata = metadata
            return
        }
        for (key, value) in metadata {
            message.metadata?[key] = value
        }
    }

    /// Convenience: apply an array of chunks in order.
    public mutating func applyAll(_ chunks: [UIMessageChunk]) {
        for chunk in chunks {
            apply(chunk)
        }
    }
}
