import Foundation

/// Optional v7 metadata common to tool-input/output chunks.
///
/// Bundled into a single value so tool chunk cases stay readable; the decoder
/// populates it from the flat wire fields (`providerExecuted`, `providerMetadata`,
/// `toolMetadata`, `dynamic`, `title`, `preliminary`). All fields are optional —
/// absent on the wire decodes as `nil`.
public struct ToolChunkExtras: Sendable, Equatable {
    /// `true` when the provider executed the tool server-side.
    public var providerExecuted: Bool?
    /// Provider-specific metadata attached to the chunk.
    public var providerMetadata: JSONValue?
    /// Tool definition metadata (description, schema hints).
    public var toolMetadata: JSONValue?
    /// `true` when the tool was dynamically defined by the model (v7 `dynamic`).
    public var isDynamic: Bool?
    /// Human-readable tool title.
    public var title: String?
    /// `true` when the output is preliminary (may be superseded).
    public var preliminary: Bool?

    public init(
        providerExecuted: Bool? = nil,
        providerMetadata: JSONValue? = nil,
        toolMetadata: JSONValue? = nil,
        isDynamic: Bool? = nil,
        title: String? = nil,
        preliminary: Bool? = nil
    ) {
        self.providerExecuted = providerExecuted
        self.providerMetadata = providerMetadata
        self.toolMetadata = toolMetadata
        self.isDynamic = isDynamic
        self.title = title
        self.preliminary = preliminary
    }

    /// All-`nil` extras (the common case for chunks with no v7 metadata).
    public static let empty = ToolChunkExtras()
}

/// A single decoded chunk from the AI SDK UI message stream protocol.
/// Each chunk is decoded from a `data: {...}` SSE line.
public enum UIMessageChunk: Sendable {
    // MARK: - Lifecycle
    /// Stream opened; carries the message ID assigned by the server.
    case start(messageId: String, metadata: [String: JSONValue]? = nil)
    /// A new model step has started (may contain multiple tool calls or text).
    case startStep
    /// Current step finished.
    case finishStep
    /// Stream finished successfully; `finishReason` from the server (e.g. "stop", "length").
    case finish(finishReason: String? = nil, metadata: [String: JSONValue]? = nil)
    /// Stream terminated with an error.
    case error(text: String)

    // MARK: - Text
    /// A text block has started; `id` identifies the block within the message.
    case textStart(id: String)
    /// An incremental text delta.
    case textDelta(id: String, delta: String)
    /// The text block has ended.
    case textEnd(id: String)

    // MARK: - Reasoning
    /// A reasoning block has started.
    case reasoningStart(id: String)
    /// An incremental reasoning delta.
    case reasoningDelta(id: String, delta: String)
    /// The reasoning block has ended; `signature` is present when redacted.
    case reasoningEnd(id: String, signature: String?)

    // MARK: - Tool
    /// Tool input streaming has started.
    case toolInputStart(toolCallId: String, toolName: String, extras: ToolChunkExtras)
    /// Incremental tool input JSON delta.
    case toolInputDelta(toolCallId: String, inputTextDelta: String)
    /// Tool input is fully available.
    case toolInputAvailable(toolCallId: String, toolName: String, input: JSONValue, extras: ToolChunkExtras)
    /// Tool output is available.
    case toolOutputAvailable(toolCallId: String, output: JSONValue, extras: ToolChunkExtras)

    // MARK: - Sources
    /// A single source URL reference.
    case source(id: String?, url: String, title: String?)
    /// Multiple source URL references at once.
    case sources([SourceURLPart])

    // MARK: - Custom data
    /// A custom `data-{name}` chunk carrying an arbitrary JSON payload.
    case data(name: String, payload: JSONValue, isTransient: Bool = false, dataId: String? = nil)

    // MARK: - New chunk types (v7)

    /// Message-level metadata from a `message-metadata` chunk.
    case messageMetadata(metadata: [String: JSONValue])

    /// Stream aborted; optional human-readable reason.
    case abort(reason: String?)

    /// A structured source URL reference from a `source-url` chunk.
    case sourceURL(sourceId: String, url: String, title: String?, providerMetadata: JSONValue?)

    /// A structured source document reference from a `source-document` chunk.
    case sourceDocument(sourceId: String, mediaType: String, title: String, filename: String, providerMetadata: JSONValue?)

    /// A file attachment from a `file` chunk (v7 also carries filename + provider metadata).
    case file(url: String, mediaType: String, filename: String?, providerMetadata: JSONValue?)

    /// An image attachment from an `image` chunk (Gemini image generation).
    case image(url: String, mediaType: String, thoughtSignature: String? = nil)

    // MARK: - Tool error/approval chunk types

    /// Tool input was rejected due to an error before execution.
    case toolInputError(toolCallId: String, toolName: String, input: JSONValue, errorText: String, extras: ToolChunkExtras)

    /// Tool execution completed with an error.
    case toolOutputError(toolCallId: String, errorText: String, extras: ToolChunkExtras)

    /// Tool execution was denied (user or policy rejected it).
    case toolOutputDenied(toolCallId: String)

    /// Server is requesting approval before executing a tool.
    case toolApprovalRequest(approvalId: String, toolCallId: String, toolName: String, input: JSONValue)

    /// User/system response to a tool approval request (v7 `tool-approval-response`).
    case toolApprovalResponse(
        approvalId: String, approved: Bool, reason: String?,
        providerExecuted: Bool?, providerMetadata: JSONValue?
    )

    /// A reasoning artifact emitted as a file (v7 `reasoning-file`).
    case reasoningFile(url: String, mediaType: String, providerMetadata: JSONValue?)

    /// A provider-defined custom chunk (v7 `custom`); `kind` is the discriminator.
    case custom(kind: String, providerMetadata: JSONValue?)
}
