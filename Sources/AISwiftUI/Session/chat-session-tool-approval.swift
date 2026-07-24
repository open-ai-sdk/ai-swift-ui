import Foundation

// MARK: - Tool approval response (v7)

extension ChatSession {

    /// Respond to a pending tool approval.
    ///
    /// Updates the matching tool part (scoped to the last assistant message) to
    /// `.approvalResponded`, then auto-resubmits ONLY when approved. A denial
    /// terminates the loop — otherwise the model re-requests approval up to the
    /// iteration budget.
    ///
    /// - Parameters:
    ///   - approvalId: The approval id returned in the `tool-approval-request`.
    ///   - approved: `true` to allow execution, `false` to deny.
    ///   - reason: Optional rationale (e.g. deny reason).
    ///   - options: Per-request options forwarded to the re-submit.
    public func addToolApprovalResponse(
        approvalId: String,
        approved: Bool,
        reason: String? = nil,
        options: ChatRequestOptions? = nil
    ) async {
        let found = updateToolPart(approvalId: approvalId) { part in
            part.state = .approvalResponded
            part.approval?.approved = approved
            part.approval?.reason = reason
        }

        guard found else {
            onError?(ToolApprovalNotFoundError(approvalId: approvalId))
            return
        }

        // Denial terminates: do not resubmit when the user denied.
        guard approved else { return }
        await autoResubmitIfNeeded(options: options)
    }
}

/// Raised when `addToolApprovalResponse` targets an approval id with no matching
/// pending tool part in the last assistant message.
public struct ToolApprovalNotFoundError: Error, Sendable, CustomStringConvertible {
    public let approvalId: String
    public var description: String { "No pending tool approval with id \(approvalId)" }
}
