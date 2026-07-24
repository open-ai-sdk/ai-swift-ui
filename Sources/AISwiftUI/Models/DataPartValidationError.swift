import Foundation

/// A validation failure for a `data-{name}` chunk payload (v7 `TypeValidationError`).
///
/// Raised by the schema-validation gate in `ChatSession.applyChunk` when a registered
/// `dataPartSchemas` validator rejects a payload. The error halts the stream (v7 parity).
public struct DataPartValidationError: Error, Sendable, CustomStringConvertible {
    /// Full chunk type that failed (e.g. `"data-usage"`).
    public let type: String
    /// Human-readable reason.
    public let reason: String

    public init(type: String, reason: String) {
        self.type = type
        self.reason = reason
    }

    public var description: String { "Invalid \(type) payload: \(reason)" }
}
