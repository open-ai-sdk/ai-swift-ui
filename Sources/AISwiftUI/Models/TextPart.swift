/// A plain-text content part of a UI message.
public struct TextPart: Codable, Sendable, Equatable {
    public var text: String
    /// Streaming state (`.streaming`/`.done`); `nil` for already-complete parts.
    public var state: PartState?

    public init(text: String, state: PartState? = nil) {
        self.text = text
        self.state = state
    }
}
