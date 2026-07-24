import Testing
import Foundation
@testable import AISwiftUI

// MARK: - v7 protocol parity replay (phase 09)
//
// Each fixture is a hand-crafted v7 chunk stream (one `data: {...}` per line),
// sourced from the inline TS chunk-arrays in the AI SDK v7 process-ui-message-stream
// tests (the v7 repo ships no .jsonl). Each test loads → decodes → reduces → asserts
// the final message state.

private struct FixtureError: Error { let name: String }

private func loadFixture(_ name: String) throws -> [UIMessageChunk] {
    guard let url = Bundle.module.url(forResource: "Fixtures/\(name)", withExtension: nil) else {
        throw FixtureError(name: name)
    }
    let content = try String(contentsOf: url, encoding: .utf8)
    let decoder = UIMessageChunkDecoder()
    return try content
        .components(separatedBy: "\n")
        .compactMap { line in
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            return try decoder.decode(trimmed)
        }
}

private func reduceFixture(_ name: String) throws -> UIMessageStreamReducer {
    var reducer = UIMessageStreamReducer(messageId: "replay")
    reducer.applyAll(try loadFixture(name))
    return reducer
}

struct V7ProtocolParityReplayTests {

    @Test func toolApprovalFlow() throws {
        let reducer = try reduceFixture("tool-approval-flow.jsonl")
        let tool = reducer.message.toolInvocations[0]
        #expect(tool.state == .approvalResponded)
        #expect(tool.approval?.id == "ap1")
        #expect(tool.approval?.approved == true)
        #expect(tool.approval?.reason == "user confirmed")
    }

    @Test func customPart() throws {
        let reducer = try reduceFixture("custom-part.jsonl")
        guard case .custom(let c) = reducer.message.parts[1] else {
            Issue.record("Expected custom part after step-start"); return
        }
        #expect(c.kind == "google.grounding")
        #expect(c.providerMetadata != nil)
    }

    @Test func reasoningFilePart() throws {
        let reducer = try reduceFixture("reasoning-file.jsonl")
        guard case .reasoningFile(let fp) = reducer.message.parts[1] else {
            Issue.record("Expected reasoning-file part"); return
        }
        #expect(fp.url == "https://files.example.com/thought.bin")
        #expect(fp.mediaType == "application/octet-stream")
    }

    @Test func imageCollapsesToFileWithThoughtSignature() throws {
        let reducer = try reduceFixture("image-as-file.jsonl")
        guard case .file(let fp) = reducer.message.parts[1] else {
            Issue.record("Expected image to materialize as .file"); return
        }
        #expect(fp.isImage)
        #expect(fp.thoughtSignature == "sig-abc")
    }

    @Test func nestedUsageFromFinishMetadata() throws {
        let reducer = try reduceFixture("nested-usage.jsonl")
        let usage = reducer.message.usage
        #expect(usage?.inputTokens == 100)
        #expect(usage?.outputTokens == 50)
        #expect(usage?.totalTokens == 150)
        #expect(usage?.outputTokenDetails?.reasoningTokens == 20)
    }

    @Test func streamingToolInputConverges() throws {
        let reducer = try reduceFixture("streaming-tool-input.jsonl")
        let tool = reducer.message.toolInvocations[0]
        // After tool-input-available, the authoritative full input wins.
        #expect(tool.state == .inputAvailable)
        #expect(tool.input == .object(["q": .string("hello")]))
    }

    @Test func multiStepStreamKeepsStepBoundaries() throws {
        let reducer = try reduceFixture("multi-step-stream.jsonl")
        // Two step-starts, two text parts (step 2 text does not append into step 1).
        #expect(reducer.message.parts.count == 4)
        #expect(reducer.message.primaryText == "Step 1. Step 2.")
    }

    // MARK: - Schema-validation failure path (requires ChatSession)

    @MainActor
    @Test func malformedDataUsageHaltsViaSchemaValidation() async throws {
        let chunks = try loadFixture("malformed-data-usage.jsonl")
        let transport = MockChatTransport(chunks: chunks)
        let session = ChatSession(id: "sess-malformed", transport: transport)
        session.dataPartSchemas = ["data-usage": DataPartValidators.usage]
        await session.send(.user(text: "go"))
        #expect(session.status == .error, "malformed data-usage must halt the stream")
    }
}
