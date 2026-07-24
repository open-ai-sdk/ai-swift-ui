import Foundation

// MARK: - sendAutomaticallyWhen helpers (v7)

extension ChatSession {

    /// Parts belonging to the current (last) step of a message: everything after the
    /// last `.stepStart`, or all parts when no step boundary exists.
    static func currentStepParts(of message: UIMessage) -> [UIMessagePart] {
        if let lastStep = message.parts.lastIndex(where: {
            if case .stepStart = $0 { return true }
            return false
        }) {
            return Array(message.parts[(lastStep + 1)...])
        }
        return message.parts
    }

    /// `true` when the last assistant message's current step has at least one tool call
    /// and every tool call has produced output (available or error) — i.e. the model
    /// should be re-prompted with the tool results.
    ///
    /// Usable directly as a `sendAutomaticallyWhen` value.
    public static func lastAssistantMessageIsCompleteWithToolCalls(
        _ messages: [UIMessage]
    ) async -> Bool {
        guard let last = messages.last(where: { $0.role == .assistant }) else { return false }
        let tools = currentStepParts(of: last).compactMap { part -> ToolInvocationPart? in
            if case .toolInvocation(let t) = part { return t }
            return nil
        }
        guard !tools.isEmpty else { return false }
        return tools.allSatisfy { $0.state == .outputAvailable || $0.state == .outputError }
    }

    /// `true` when the last assistant message's current step has at least one approval-
    /// requested tool call and every one has been responded to (approved or denied).
    ///
    /// Usable directly as a `sendAutomaticallyWhen` value.
    public static func lastAssistantMessageIsCompleteWithApprovalResponses(
        _ messages: [UIMessage]
    ) async -> Bool {
        guard let last = messages.last(where: { $0.role == .assistant }) else { return false }
        let tools = currentStepParts(of: last).compactMap { part -> ToolInvocationPart? in
            if case .toolInvocation(let t) = part { return t }
            return nil
        }
        guard !tools.isEmpty else { return false }
        return tools.allSatisfy { $0.state == .approvalResponded }
    }
}
