import Testing
import Foundation
@testable import AISwiftUI

// MARK: - Tool approval public API (phase 06)

@MainActor
struct ToolApprovalAPITests {

    private func makeApprovalChunks(msgId: String = "msg-ap") -> [UIMessageChunk] {
        [
            .start(messageId: msgId),
            .startStep,
            .toolApprovalRequest(approvalId: "ap1", toolCallId: "tc1", toolName: "delete", input: .null),
            .finishStep,
            .finish(),
        ]
    }

    @Test func approveTransitionsPartToResponded() async throws {
        let transport = MockChatTransport(chunks: makeApprovalChunks())
        let session = ChatSession(id: "s1", transport: transport)
        await session.send(.user(text: "delete x"))

        await session.addToolApprovalResponse(approvalId: "ap1", approved: true, reason: "ok")

        let tools = session.messages.flatMap { $0.toolInvocations }
        #expect(tools.first?.state == .approvalResponded)
        #expect(tools.first?.approval?.approved == true)
        #expect(tools.first?.approval?.reason == "ok")
    }

    @Test func denyDoesNotResubmit() async throws {
        let transport = MockChatTransport(chunks: makeApprovalChunks())
        let session = ChatSession(id: "s2", transport: transport)
        session.sendAutomaticallyWhen = ChatSession.lastAssistantMessageIsCompleteWithApprovalResponses

        await session.send(.user(text: "delete x"))
        let messagesBeforeDeny = session.messages.count
        await session.addToolApprovalResponse(approvalId: "ap1", approved: false, reason: "no")

        let tools = session.messages.flatMap { $0.toolInvocations }
        #expect(tools.first?.state == .approvalResponded)
        #expect(tools.first?.approval?.approved == false)
        // Denial must not spawn a new assistant placeholder.
        #expect(session.messages.count == messagesBeforeDeny)
        #expect(session.status == .ready)
    }

    @Test func approveResubmitsWhenConditionTrue() async throws {
        let first = makeApprovalChunks()
        let second: [UIMessageChunk] = [
            .start(messageId: "msg-ap-2"), .startStep,
            .textStart(id: "t1"), .textDelta(id: "t1", delta: "Done"), .textEnd(id: "t1"),
            .finishStep, .finish(),
        ]
        let transport = SequentialTransport(chunkSets: [first, second])
        let session = ChatSession(id: "s3", transport: transport)
        session.sendAutomaticallyWhen = ChatSession.lastAssistantMessageIsCompleteWithApprovalResponses

        await session.send(.user(text: "delete x"))
        await session.addToolApprovalResponse(approvalId: "ap1", approved: true)

        // Approve triggers a resubmit → a second assistant message appears.
        #expect(session.messages.filter { $0.role == .assistant }.count >= 2)
    }

    @Test func approveWithUnknownApprovalIdFiresOnError() async throws {
        let transport = MockChatTransport(chunks: makeApprovalChunks())
        let session = ChatSession(id: "s4", transport: transport)
        await session.send(.user(text: "delete x"))

        var capturedError: (any Error)?
        session.onError = { capturedError = $0 }
        await session.addToolApprovalResponse(approvalId: "missing", approved: true)

        #expect(capturedError != nil)
    }

    @Test func providerExecutedToolDoesNotInvokeOnToolCall() async throws {
        let chunks: [UIMessageChunk] = [
            .start(messageId: "msg-pe"), .startStep,
            .toolInputStart(
                toolCallId: "tc1", toolName: "builtin",
                extras: ToolChunkExtras(providerExecuted: true)
            ),
            .toolInputAvailable(
                toolCallId: "tc1", toolName: "builtin", input: .null,
                extras: ToolChunkExtras(providerExecuted: true)
            ),
            .finishStep, .finish(),
        ]
        let transport = MockChatTransport(chunks: chunks)
        let session = ChatSession(id: "s5", transport: transport)

        var invoked = false
        session.onToolCall = { _ in invoked = true; return nil }
        await session.send(.user(text: "run"))
        try await Task.sleep(nanoseconds: 50_000_000)

        #expect(!invoked, "provider-executed tools must not fire onToolCall")
    }

    @Test func stopMidToolCallDoesNotResubmit() async throws {
        // Reproduces the post-stop resubmit regression: a SLOW onToolCall that completes
        // after stop(), with sendAutomaticallyWhen set, must NOT spawn new assistant
        // messages. (Cancellation is cooperative; isAborted is the hard gate.)
        let chunks: [UIMessageChunk] = [
            .start(messageId: "msg-stop"), .startStep,
            .toolInputStart(toolCallId: "tc1", toolName: "slow", extras: .empty),
            .toolInputAvailable(toolCallId: "tc1", toolName: "slow", input: .null, extras: .empty),
            .finishStep, .finish(),
        ]
        let transport = MockChatTransport(chunks: chunks)
        let session = ChatSession(id: "s6", transport: transport)
        session.sendAutomaticallyWhen = { _ in true }
        session.onToolCall = { _ in
            try? await Task.sleep(nanoseconds: 80_000_000)
            return .string("late-output")
        }

        await session.send(.user(text: "go"))
        session.stop()
        try await Task.sleep(nanoseconds: 200_000_000)

        #expect(session.messages.filter { $0.role == .assistant }.count == 1,
               "stop() must prevent a resubmitted assistant message even with a slow tool + sendAutomaticallyWhen")
        #expect(session.isAborted, "stop() sets isAborted to gate resubmit")
    }

    @Test func sendAfterStopClearsAbortAndAllowsResubmit() async throws {
        // A new send() after stop() must clear isAborted so tool loops work again.
        let first: [UIMessageChunk] = [
            .start(messageId: "m1"), .startStep,
            .toolInputStart(toolCallId: "tc1", toolName: "t", extras: .empty),
            .toolInputAvailable(toolCallId: "tc1", toolName: "t", input: .null, extras: .empty),
            .finishStep, .finish(),
        ]
        let second: [UIMessageChunk] = [
            .start(messageId: "m2"), .startStep,
            .textStart(id: "t1"), .textDelta(id: "t1", delta: "ok"), .textEnd(id: "t1"),
            .finishStep, .finish(),
        ]
        let transport = SequentialTransport(chunkSets: [first, second])
        let session = ChatSession(id: "s7", transport: transport)
        session.onToolCall = { _ in .string("out") }

        await session.send(.user(text: "go"))
        session.stop()
        try await Task.sleep(nanoseconds: 50_000_000)
        #expect(session.isAborted)

        await session.send(.user(text: "again"))
        #expect(!session.isAborted, "send() must reset isAborted for the new stream")
    }
}

// MARK: - completion-checks helpers (phase 06)

struct CompletionChecksTests {

    @Test func completeWithToolCallsDetectsAllOutputs() async {
        let msg = UIMessage(id: "m", role: .assistant, parts: [
            .stepStart,
            .toolInvocation(ToolInvocationPart(
                toolCallId: "tc1", toolName: "t", state: .outputAvailable, input: .null
            )),
        ])
        let complete = await ChatSession.lastAssistantMessageIsCompleteWithToolCalls([msg])
        #expect(complete)
    }

    @Test func completeWithToolCallsFalseWhenInputStreaming() async {
        let msg = UIMessage(id: "m", role: .assistant, parts: [
            .stepStart,
            .toolInvocation(ToolInvocationPart(
                toolCallId: "tc1", toolName: "t", state: .inputStreaming, input: .null
            )),
        ])
        let complete = await ChatSession.lastAssistantMessageIsCompleteWithToolCalls([msg])
        #expect(!complete)
    }

    @Test func completeWithApprovalResponsesDetectsAllResponded() async {
        let msg = UIMessage(id: "m", role: .assistant, parts: [
            .stepStart,
            .toolInvocation(ToolInvocationPart(
                toolCallId: "tc1", toolName: "t", state: .approvalResponded, input: .null,
                approval: ToolApproval(id: "ap1", approved: true)
            )),
        ])
        let complete = await ChatSession.lastAssistantMessageIsCompleteWithApprovalResponses([msg])
        #expect(complete)
    }

    @Test func completeWithApprovalResponsesFalseWhenPending() async {
        let msg = UIMessage(id: "m", role: .assistant, parts: [
            .stepStart,
            .toolInvocation(ToolInvocationPart(
                toolCallId: "tc1", toolName: "t", state: .approvalRequested, input: .null,
                approval: ToolApproval(id: "ap1")
            )),
        ])
        let complete = await ChatSession.lastAssistantMessageIsCompleteWithApprovalResponses([msg])
        #expect(!complete)
    }
}

// MARK: - Sequential transport (replays successive chunk sets)

private final class SequentialTransport: ChatTransport, @unchecked Sendable {
    private var chunkSets: [[UIMessageChunk]]
    private var index = 0
    init(chunkSets: [[UIMessageChunk]]) { self.chunkSets = chunkSets }

    func send(_ request: TransportSendRequest) -> AsyncThrowingStream<UIMessageChunk, any Error> {
        let chunks = index < chunkSets.count ? chunkSets[index] : []
        index += 1
        return AsyncThrowingStream { continuation in
            for chunk in chunks { continuation.yield(chunk) }
            continuation.finish()
        }
    }
}
