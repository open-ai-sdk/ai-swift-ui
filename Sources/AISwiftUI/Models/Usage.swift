import Foundation

/// Token usage for a model call (v7 nested shape).
///
/// All fields are optional: Swift `nil` ⇄ v7 "unknown". `raw` retains the
/// provider's original usage payload for fields Swift does not model yet.
public struct Usage: Codable, Sendable, Equatable {
    /// Total input (prompt) tokens.
    public var inputTokens: Int?
    /// Breakdown of input tokens (cache hits, etc.).
    public var inputTokenDetails: TokenUsageDetails?
    /// Total output (completion) tokens.
    public var outputTokens: Int?
    /// Breakdown of output tokens (incl. reasoning).
    public var outputTokenDetails: OutputTokenUsageDetails?
    /// Total tokens across input + output (may differ from the sum).
    public var totalTokens: Int?
    /// Original provider usage payload, for forward compatibility.
    public var raw: JSONValue?

    public init(
        inputTokens: Int? = nil,
        inputTokenDetails: TokenUsageDetails? = nil,
        outputTokens: Int? = nil,
        outputTokenDetails: OutputTokenUsageDetails? = nil,
        totalTokens: Int? = nil,
        raw: JSONValue? = nil
    ) {
        self.inputTokens = inputTokens
        self.inputTokenDetails = inputTokenDetails
        self.outputTokens = outputTokens
        self.outputTokenDetails = outputTokenDetails
        self.totalTokens = totalTokens
        self.raw = raw
    }
}

/// Input-side token breakdown.
public struct TokenUsageDetails: Codable, Sendable, Equatable {
    /// Cached input tokens read.
    public var cacheReadTokens: Int?
    /// Cached input tokens written.
    public var cacheWriteTokens: Int?
    /// Non-cached input tokens.
    public var noCacheTokens: Int?

    public init(
        cacheReadTokens: Int? = nil,
        cacheWriteTokens: Int? = nil,
        noCacheTokens: Int? = nil
    ) {
        self.cacheReadTokens = cacheReadTokens
        self.cacheWriteTokens = cacheWriteTokens
        self.noCacheTokens = noCacheTokens
    }
}

/// Output-side token breakdown (adds reasoning tokens to the input-side fields).
public struct OutputTokenUsageDetails: Codable, Sendable, Equatable {
    public var cacheReadTokens: Int?
    public var cacheWriteTokens: Int?
    public var noCacheTokens: Int?
    /// Reasoning/thinking tokens used.
    public var reasoningTokens: Int?

    public init(
        cacheReadTokens: Int? = nil,
        cacheWriteTokens: Int? = nil,
        noCacheTokens: Int? = nil,
        reasoningTokens: Int? = nil
    ) {
        self.cacheReadTokens = cacheReadTokens
        self.cacheWriteTokens = cacheWriteTokens
        self.noCacheTokens = noCacheTokens
        self.reasoningTokens = reasoningTokens
    }
}
