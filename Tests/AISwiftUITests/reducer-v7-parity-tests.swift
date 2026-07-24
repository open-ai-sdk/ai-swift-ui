import Testing
import Foundation
@testable import AISwiftUI

// MARK: - Reducer v7 parity (phase 05)

struct ReducerV7ParityTests {

    // MARK: - Step boundaries + state

    @Test func startStepAppendsStepStartBoundary() {
        var reducer = UIMessageStreamReducer(messageId: "m")
        reducer.applyAll([.startStep, .finishStep])
        #expect(reducer.message.parts.count == 1)
        if case .stepStart = reducer.message.parts[0] {} else {
            Issue.record("Expected step-start boundary part")
        }
    }

    @Test func textReportsStreamingThenDone() {
        var reducer = UIMessageStreamReducer(messageId: "m")
        reducer.apply(.textStart(id: "t1"))
        if case .text(let p) = reducer.message.parts[0] {
            #expect(p.state == .streaming)
        } else { Issue.record("Expected text part") }
        reducer.apply(.textEnd(id: "t1"))
        if case .text(let p) = reducer.message.parts[0] {
            #expect(p.state == .done)
        }
    }

    @Test func finishStepForceCompletesStreamingText() {
        // Missing text-end: finish-step must still force the part to .done.
        var reducer = UIMessageStreamReducer(messageId: "m")
        reducer.applyAll([.startStep, .textStart(id: "t1"), .textDelta(id: "t1", delta: "hi"), .finishStep])
        if case .text(let p) = reducer.message.parts[1] {
            #expect(p.state == .done)
            #expect(p.text == "hi")
        } else { Issue.record("Expected text part") }
    }

    @Test func multiStepTextDoesNotAppendAcrossBoundary() {
        // Text in step 2 must NOT append into step 1's text part (the active-text map
        // resets on finish-step, so step 2 starts a fresh part).
        var reducer = UIMessageStreamReducer(messageId: "m")
        reducer.applyAll([
            .startStep,
            .textStart(id: "t1"), .textDelta(id: "t1", delta: "first"), .textEnd(id: "t1"),
            .finishStep,
            .startStep,
            .textStart(id: "t2"), .textDelta(id: "t2", delta: "second"), .textEnd(id: "t2"),
            .finishStep,
        ])
        // 2 step-starts + 2 text parts
        #expect(reducer.message.parts.count == 4)
        #expect(reducer.message.primaryText == "firstsecond")
        if case .text(let p) = reducer.message.parts[1] { #expect(p.text == "first") }
        else { Issue.record("Expected step-1 text") }
        if case .text(let p) = reducer.message.parts[3] { #expect(p.text == "second") }
        else { Issue.record("Expected step-2 text") }
    }

    @Test func finishStepDoesNotClearToolIndicesForLateChunks() {
        // A tool-output arriving in a later step for a previous-step tool must still land.
        var reducer = UIMessageStreamReducer(messageId: "m")
        reducer.applyAll([
            .startStep,
            .toolInputStart(toolCallId: "tc1", toolName: "search", extras: .empty),
            .toolInputAvailable(toolCallId: "tc1", toolName: "search", input: .object(["q": .string("x")]), extras: .empty),
            .finishStep,
            .startStep,
            .toolOutputAvailable(toolCallId: "tc1", output: .object(["r": .int(1)]), extras: .empty),
            .finishStep,
        ])
        let tools = reducer.message.toolInvocations
        #expect(tools.count == 1)
        #expect(tools[0].toolCallId == "tc1")
        #expect(tools[0].state == .outputAvailable)
        #expect(tools[0].output == .object(["r": .int(1)]))
    }

    // MARK: - Streaming tool input (partial JSON)

    @Test func toolInputDeltaBuildsPartialInputProgressively() {
        var reducer = UIMessageStreamReducer(messageId: "m")
        reducer.applyAll([
            .toolInputStart(toolCallId: "tc1", toolName: "search", extras: .empty),
            .toolInputDelta(toolCallId: "tc1", inputTextDelta: "{\"q\":\"go"),
        ])
        let tool = reducer.message.toolInvocations[0]
        #expect(tool.state == .inputStreaming)
        #expect(tool.input == .object(["q": .string("go")]))
    }

    @Test func toolInputAvailableOverwritesPartialWithFullInput() {
        var reducer = UIMessageStreamReducer(messageId: "m")
        reducer.applyAll([
            .toolInputStart(toolCallId: "tc1", toolName: "search", extras: .empty),
            .toolInputDelta(toolCallId: "tc1", inputTextDelta: "{\"q\":\"par"),
            .toolInputAvailable(
                toolCallId: "tc1", toolName: "search",
                input: .object(["q": .string("full"), "limit": .int(5)]), extras: .empty
            ),
        ])
        let tool = reducer.message.toolInvocations[0]
        #expect(tool.state == .inputAvailable)
        #expect(tool.input == .object(["q": .string("full"), "limit": .int(5)]))
    }

    // MARK: - providerExecuted sticky

    @Test func providerExecutedIsStickyAcrossChunks() {
        let pm: JSONValue = .object(["x": .int(1)])
        var reducer = UIMessageStreamReducer(messageId: "m")
        reducer.apply(.toolInputStart(
            toolCallId: "tc1", toolName: "t",
            extras: ToolChunkExtras(providerExecuted: true, providerMetadata: pm, title: "T")
        ))
        reducer.apply(.toolOutputAvailable(
            toolCallId: "tc1", output: .null,
            extras: ToolChunkExtras() // no providerExecuted here; must remain true
        ))
        let tool = reducer.message.toolInvocations[0]
        #expect(tool.providerExecuted == true, "providerExecuted must stay true once set")
        #expect(tool.callProviderMetadata == pm)
        #expect(tool.title == "T")
    }

    // MARK: - Approval response

    @Test func toolApprovalResponseTransitionsToResponded() {
        var reducer = UIMessageStreamReducer(messageId: "m")
        reducer.applyAll([
            .toolApprovalRequest(approvalId: "ap1", toolCallId: "tc1", toolName: "delete", input: .null),
            .toolApprovalResponse(approvalId: "ap1", approved: true, reason: "ok",
                                   providerExecuted: nil, providerMetadata: nil),
        ])
        let tool = reducer.message.toolInvocations[0]
        #expect(tool.state == .approvalResponded)
        #expect(tool.approval?.id == "ap1")
        #expect(tool.approval?.approved == true)
        #expect(tool.approval?.reason == "ok")
    }

    @Test func approvalResponseKeepsProviderExecutedSticky() {
        // A server (or hostile transport) asserting providerExecuted:false on the
        // approval response must NOT un-set a previously-sticky true bit (trust boundary).
        var reducer = UIMessageStreamReducer(messageId: "m")
        reducer.apply(.toolInputStart(
            toolCallId: "tc1", toolName: "t",
            extras: ToolChunkExtras(providerExecuted: true)
        ))
        reducer.apply(.toolApprovalRequest(approvalId: "ap1", toolCallId: "tc1", toolName: "t", input: .null))
        reducer.apply(.toolApprovalResponse(
            approvalId: "ap1", approved: true, reason: nil,
            providerExecuted: false, providerMetadata: nil
        ))
        let tool = reducer.message.toolInvocations[0]
        #expect(tool.providerExecuted == true, "sticky providerExecuted must not flip off")
    }

    // MARK: - custom / reasoningFile / image-as-file

    @Test func customChunkAppendsCustomPart() {
        var reducer = UIMessageStreamReducer(messageId: "m")
        reducer.apply(.custom(kind: "google.grounding", providerMetadata: .object(["a": .int(1)])))
        guard case .custom(let c) = reducer.message.parts[0] else {
            Issue.record("Expected custom part"); return
        }
        #expect(c.kind == "google.grounding")
    }

    @Test func reasoningFileChunkAppendsReasoningFilePart() {
        var reducer = UIMessageStreamReducer(messageId: "m")
        reducer.apply(.reasoningFile(url: "https://x/t.bin", mediaType: "application/octet-stream", providerMetadata: nil))
        guard case .reasoningFile(let fp) = reducer.message.parts[0] else {
            Issue.record("Expected reasoning-file part"); return
        }
        #expect(fp.url == "https://x/t.bin")
    }
}
