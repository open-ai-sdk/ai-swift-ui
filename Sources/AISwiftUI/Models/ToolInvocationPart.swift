import Foundation

/// The lifecycle state of a tool invocation within an assistant message.
///
/// Raw values mirror the v7 wire convention (kebab-case) so persisted/serialized
/// tool parts are transport-faithful.
public enum ToolState: String, Codable, Sendable, Equatable {
    /// Tool input is currently streaming.
    case inputStreaming = "input-streaming"
    /// Tool input is complete but execution has not yet finished.
    case inputAvailable = "input-available"
    /// Tool execution is pending human approval.
    case approvalRequested = "approval-requested"
    /// The user has responded to the approval request (approve/deny).
    case approvalResponded = "approval-responded"
    /// Tool output is available (execution completed successfully).
    case outputAvailable = "output-available"
    /// Tool execution resulted in an error.
    case outputError = "output-error"
    /// Tool execution was denied by user or policy.
    case outputDenied = "output-denied"
}

/// A tool invocation content part of a UI message.
public struct ToolInvocationPart: Codable, Sendable, Equatable {
    /// Unique call identifier issued by the model.
    public var toolCallId: String
    /// Name of the tool being invoked.
    public var toolName: String
    /// Current state of the invocation.
    public var state: ToolState
    /// Tool input arguments as a JSON-serializable value.
    public var input: JSONValue
    /// Tool output, present when `state` is `.outputAvailable` or `.outputError`.
    public var output: JSONValue?
    /// Human-readable error description, present when `state` is `.outputError`.
    public var errorText: String?
    /// Structured approval payload, present for approval-requested/responded states.
    public var approval: ToolApproval?
    /// `true` when the provider executed the tool server-side (sticky once set).
    public var providerExecuted: Bool
    /// `true` when the output is a preliminary result that may be superseded.
    public var preliminary: Bool
    /// Optional human-readable title for the tool call.
    public var title: String?
    /// Provider-supplied tool metadata (e.g. description, schema hints).
    public var toolMetadata: JSONValue?
    /// Provider metadata captured at the tool-call (input) phase.
    public var callProviderMetadata: JSONValue?
    /// Provider metadata captured at the tool-result (output) phase.
    public var resultProviderMetadata: JSONValue?

    public init(
        toolCallId: String,
        toolName: String,
        state: ToolState,
        input: JSONValue,
        output: JSONValue? = nil,
        errorText: String? = nil,
        approval: ToolApproval? = nil,
        providerExecuted: Bool = false,
        preliminary: Bool = false,
        title: String? = nil,
        toolMetadata: JSONValue? = nil,
        callProviderMetadata: JSONValue? = nil,
        resultProviderMetadata: JSONValue? = nil
    ) {
        self.toolCallId = toolCallId
        self.toolName = toolName
        self.state = state
        self.input = input
        self.output = output
        self.errorText = errorText
        self.approval = approval
        self.providerExecuted = providerExecuted
        self.preliminary = preliminary
        self.title = title
        self.toolMetadata = toolMetadata
        self.callProviderMetadata = callProviderMetadata
        self.resultProviderMetadata = resultProviderMetadata
    }

    private enum CodingKeys: String, CodingKey {
        case toolCallId, toolName, state, input, output, errorText
        case approval, providerExecuted, preliminary, title
        case toolMetadata, callProviderMetadata, resultProviderMetadata
        /// Legacy v6 field — decode-only (lifted into `approval`); never re-encoded.
        case approvalId
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        toolCallId = try c.decode(String.self, forKey: .toolCallId)
        toolName = try c.decode(String.self, forKey: .toolName)
        state = try c.decode(ToolState.self, forKey: .state)
        input = try c.decode(JSONValue.self, forKey: .input)
        output = try c.decodeIfPresent(JSONValue.self, forKey: .output)
        errorText = try c.decodeIfPresent(String.self, forKey: .errorText)
        providerExecuted = try c.decodeIfPresent(Bool.self, forKey: .providerExecuted) ?? false
        preliminary = try c.decodeIfPresent(Bool.self, forKey: .preliminary) ?? false
        title = try c.decodeIfPresent(String.self, forKey: .title)
        toolMetadata = try c.decodeIfPresent(JSONValue.self, forKey: .toolMetadata)
        callProviderMetadata = try c.decodeIfPresent(JSONValue.self, forKey: .callProviderMetadata)
        resultProviderMetadata = try c.decodeIfPresent(JSONValue.self, forKey: .resultProviderMetadata)

        if let approval = try c.decodeIfPresent(ToolApproval.self, forKey: .approval) {
            self.approval = approval
        } else if let legacyId = try c.decodeIfPresent(String.self, forKey: .approvalId) {
            // Older persisted messages stored a bare approval id at the top level.
            // Lift it into the structured approval so an `.approvalRequested` part
            // still has a matchable id when reloaded from disk.
            self.approval = ToolApproval(id: legacyId)
        } else {
            self.approval = nil
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(toolCallId, forKey: .toolCallId)
        try c.encode(toolName, forKey: .toolName)
        try c.encode(state, forKey: .state)
        try c.encode(input, forKey: .input)
        try c.encodeIfPresent(output, forKey: .output)
        try c.encodeIfPresent(errorText, forKey: .errorText)
        try c.encodeIfPresent(approval, forKey: .approval)
        try c.encodeIfPresent(title, forKey: .title)
        try c.encodeIfPresent(toolMetadata, forKey: .toolMetadata)
        try c.encodeIfPresent(callProviderMetadata, forKey: .callProviderMetadata)
        try c.encodeIfPresent(resultProviderMetadata, forKey: .resultProviderMetadata)
        // Omit falsy flags to keep payloads compact; absent decodes as false.
        if providerExecuted { try c.encode(true, forKey: .providerExecuted) }
        if preliminary { try c.encode(true, forKey: .preliminary) }
    }
}
