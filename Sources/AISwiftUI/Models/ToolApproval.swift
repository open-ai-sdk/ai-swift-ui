import Foundation

/// Structured tool-approval payload mirroring the v7 approval object.
///
/// A tool part in `.approvalRequested` / `.approvalResponded` state carries one of
/// these so the UI can match an approval response back to the originating request
/// and read whether it was approved/denied.
public struct ToolApproval: Codable, Sendable, Equatable {
    /// Server-issued approval identifier used to pair a response with its request.
    public var id: String
    /// `true`/`false` once the user has responded; `nil` while still pending.
    public var approved: Bool?
    /// Optional reason supplied with the response (deny rationale, etc.).
    public var reason: String?
    /// `true` when the approval was auto-resolved without explicit user action.
    public var isAutomatic: Bool?
    /// Optional cryptographic signature asserted by the provider.
    public var signature: String?

    public init(
        id: String,
        approved: Bool? = nil,
        reason: String? = nil,
        isAutomatic: Bool? = nil,
        signature: String? = nil
    ) {
        self.id = id
        self.approved = approved
        self.reason = reason
        self.isAutomatic = isAutomatic
        self.signature = signature
    }
}
