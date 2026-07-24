import Testing
import Foundation
@testable import AISwiftUI

// MARK: - Helpers

private func roundTrip<T: Codable & Equatable>(_ value: T) throws -> T {
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    let data = try encoder.encode(value)
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    return try decoder.decode(T.self, from: data)
}

// MARK: - UIMessagePart round-trip tests

struct ModelCodableTests {

    @Test func textPartRoundTrip() throws {
        let part = UIMessagePart.text(TextPart(text: "Hello world"))
        let decoded = try roundTrip(part)
        #expect(decoded == part)
    }

    @Test func reasoningPartRoundTrip() throws {
        let part = UIMessagePart.reasoning(ReasoningPart(reasoning: "thinking...", signature: "sig-abc"))
        let decoded = try roundTrip(part)
        #expect(decoded == part)
    }

    @Test func reasoningPartNoSignatureRoundTrip() throws {
        let part = UIMessagePart.reasoning(ReasoningPart(reasoning: "plain reasoning"))
        let decoded = try roundTrip(part)
        #expect(decoded == part)
    }

    @Test func toolInvocationPartInputStreamingRoundTrip() throws {
        let part = UIMessagePart.toolInvocation(ToolInvocationPart(
            toolCallId: "tc1",
            toolName: "search",
            state: .inputStreaming,
            input: .object(["q": .string("go")])
        ))
        let decoded = try roundTrip(part)
        #expect(decoded == part)
    }

    @Test func toolInvocationPartOutputAvailableRoundTrip() throws {
        let part = UIMessagePart.toolInvocation(ToolInvocationPart(
            toolCallId: "tc2",
            toolName: "calculator",
            state: .outputAvailable,
            input: .object(["expr": .string("2+2")]),
            output: .int(4)
        ))
        let decoded = try roundTrip(part)
        #expect(decoded == part)
    }

    @Test func toolInvocationPartOutputErrorRoundTrip() throws {
        let part = UIMessagePart.toolInvocation(ToolInvocationPart(
            toolCallId: "tc3",
            toolName: "fetch",
            state: .outputError,
            input: .object(["url": .string("https://example.com")]),
            output: .object(["error": .string("timeout")])
        ))
        let decoded = try roundTrip(part)
        #expect(decoded == part)
    }

    // MARK: - v7 tool state machine + fields (phase 02)

    @Test(
        "Tool part round-trips in every v7 state",
        arguments: [
            ToolState.inputStreaming,
            .inputAvailable,
            .approvalRequested,
            .approvalResponded,
            .outputAvailable,
            .outputError,
            .outputDenied,
        ]
    )
    func toolInvocationPartRoundTripsAllStates(_ state: ToolState) throws {
        let part = ToolInvocationPart(
            toolCallId: "tc-state", toolName: "tool", state: state, input: .object(["q": .int(1)])
        )
        let decoded = try roundTrip(part)
        #expect(decoded.state == state)
        #expect(decoded.toolCallId == "tc-state")
    }

    @Test func toolPartRoundTripsApprovalObjectAndMetadata() throws {
        let part = ToolInvocationPart(
            toolCallId: "tc-full", toolName: "search", state: .approvalResponded,
            input: .object(["q": .string("x")]),
            approval: ToolApproval(
                id: "ap-1", approved: true, reason: "ok", isAutomatic: false, signature: "sig"
            ),
            providerExecuted: true,
            preliminary: true,
            title: "Search the web",
            toolMetadata: .object(["desc": .string("lookup")]),
            callProviderMetadata: .object(["p": .string("call")]),
            resultProviderMetadata: .object(["p": .string("result")])
        )
        let decoded = try roundTrip(part)
        #expect(decoded == part)
        #expect(decoded.approval?.id == "ap-1")
        #expect(decoded.approval?.approved == true)
        #expect(decoded.providerExecuted == true)
        #expect(decoded.preliminary == true)
        #expect(decoded.title == "Search the web")
    }

    @Test func legacyTopLevelApprovalIdIsLiftedIntoApproval() throws {
        // v6 persisted payload: state + bare top-level approvalId, no nested `approval`.
        let json = """
        {"toolCallId":"tc-leg","toolName":"delete","state":"approval-requested","input":{"id":"x"},"approvalId":"ap-leg"}
        """.data(using: .utf8)!
        let part = try JSONDecoder().decode(ToolInvocationPart.self, from: json)
        #expect(part.state == .approvalRequested)
        #expect(part.approval?.id == "ap-leg")
        // Legacy field must not be re-encoded; only the structured approval persists.
        let reencoded = try JSONEncoder().encode(part)
        let parsed = try JSONSerialization.jsonObject(with: reencoded) as? [String: Any]
        #expect(parsed?["approvalId"] == nil, "legacy approvalId must not be re-encoded")
    }

    @Test func toolPartMissingNewFieldsDecodesAsDefaults() throws {
        let json = """
        {"toolCallId":"tc-min","toolName":"t","state":"input-available","input":{}}
        """.data(using: .utf8)!
        let part = try JSONDecoder().decode(ToolInvocationPart.self, from: json)
        #expect(part.approval == nil)
        #expect(part.providerExecuted == false)
        #expect(part.preliminary == false)
        #expect(part.title == nil)
        #expect(part.toolMetadata == nil)
    }

    @Test func sourceURLPartRoundTrip() throws {
        let part = UIMessagePart.sourceURL(SourceURLPart(id: "src-1", url: "https://example.com", title: "Example"))
        let decoded = try roundTrip(part)
        #expect(decoded == part)
    }

    @Test func sourceDocumentPartRoundTrip() throws {
        let part = UIMessagePart.sourceDocument(SourceDocumentPart(
            id: "doc-1",
            title: "AI Report",
            mediaType: "application/pdf",
            url: "https://storage.example.com/report.pdf",
            content: "AI trends in 2025..."
        ))
        let decoded = try roundTrip(part)
        #expect(decoded == part)
    }

    @Test func filePartRoundTrip() throws {
        let part = UIMessagePart.file(FilePart(url: "https://storage.example.com/image.png", mediaType: "image/png", filename: "image.png"))
        let decoded = try roundTrip(part)
        #expect(decoded == part)
    }

    @Test func dataPartRoundTrip() throws {
        let part = UIMessagePart.data(DataPart(
            name: "plan",
            data: .object(["content": .string("Research AI trends")])
        ))
        let decoded = try roundTrip(part)
        #expect(decoded == part)
    }

    // MARK: - v7 new part cases (phase 03)

    @Test func customPartRoundTrip() throws {
        let part = UIMessagePart.custom(CustomContentPart(
            kind: "google.grounding", providerMetadata: .object(["x": .int(1)])
        ))
        let decoded = try roundTrip(part)
        #expect(decoded == part)
    }

    @Test func stepStartPartRoundTrip() throws {
        let decoded = try roundTrip(UIMessagePart.stepStart)
        #expect(decoded == .stepStart)
    }

    @Test func reasoningFilePartRoundTrip() throws {
        let part = UIMessagePart.reasoningFile(FilePart(
            url: "https://example.com/thought.bin", mediaType: "application/octet-stream"
        ))
        let decoded = try roundTrip(part)
        #expect(decoded == part)
    }

    @Test func textPartCarriesState() throws {
        let part = TextPart(text: "streaming", state: .streaming)
        let decoded = try roundTrip(part)
        #expect(decoded.state == .streaming)
        // Absent state decodes as nil.
        let plain = try JSONDecoder().decode(TextPart.self, from: #"{"text":"done"}"#.data(using: .utf8)!)
        #expect(plain.state == nil)
    }

    // MARK: - UIMessage round-trip

    @Test func uiMessageRoundTrip() throws {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let msg = UIMessage(
            id: "msg-001",
            role: .assistant,
            parts: [
                .text(TextPart(text: "Hello")),
                .reasoning(ReasoningPart(reasoning: "I thought...")),
            ],
            createdAt: date
        )
        let decoded = try roundTrip(msg)
        #expect(decoded == msg)
    }

    // MARK: - Computed properties

    @Test func primaryTextConcatenation() {
        let msg = UIMessage(id: "x", role: .assistant, parts: [
            .text(TextPart(text: "Hello ")),
            .reasoning(ReasoningPart(reasoning: "thought")),
            .text(TextPart(text: "world")),
        ])
        #expect(msg.primaryText == "Hello world")
    }

    @Test func toolInvocationsFilter() {
        let tool = ToolInvocationPart(toolCallId: "tc1", toolName: "search", state: .outputAvailable, input: .null)
        let msg = UIMessage(id: "x", role: .assistant, parts: [
            .text(TextPart(text: "answer")),
            .toolInvocation(tool),
        ])
        #expect(msg.toolInvocations.count == 1)
        #expect(msg.toolInvocations[0].toolCallId == "tc1")
    }

    @Test func sourcesFilter() {
        let msg = UIMessage(id: "x", role: .assistant, parts: [
            .text(TextPart(text: "answer")),
            .sourceURL(SourceURLPart(url: "https://a.com")),
            .sourceDocument(SourceDocumentPart(title: "Doc")),
        ])
        #expect(msg.sources.count == 2)
    }

    // MARK: - JSONValue tests

    @Test func jsonValueRoundTrip() throws {
        let value = JSONValue.object([
            "name": .string("test"),
            "count": .int(42),
            "ratio": .double(3.14),
            "active": .bool(true),
            "tags": .array([.string("a"), .string("b")]),
            "nested": .object(["x": .null]),
        ])
        let data = try JSONEncoder().encode(value)
        let decoded = try JSONDecoder().decode(JSONValue.self, from: data)
        #expect(decoded == value)
    }

    @Test func jsonValueInitAnySupportsScalarTopLevelValues() throws {
        #expect(try JSONValue(any: "plain") == .string("plain"))
        #expect(try JSONValue(any: 42) == .int(42))
        #expect(try JSONValue(any: true) == .bool(true))
        #expect(try JSONValue(any: nil) == .null)
    }

    // MARK: - NewUIMessage

    @Test func newUIMessageMakesMessage() {
        let newMsg = NewUIMessage.user(text: "Hi there")
        let msg = newMsg.makeMessage(id: "msg-001")
        #expect(msg.role == .user)
        #expect(msg.primaryText == "Hi there")
        #expect(msg.parts.count == 1)
    }

    @Test func newUIMessageWithFiles() {
        let file = FilePart(url: "data:image/png;base64,abc", mediaType: "image/png", filename: "photo.png")
        let newMsg = NewUIMessage.user(text: "See this image", files: [file])
        let msg = newMsg.makeMessage(id: "msg-002")
        #expect(msg.parts.count == 2)
        if case .file(let fp) = msg.parts[1] {
            #expect(fp.filename == "photo.png")
        } else {
            Issue.record("Expected file part")
        }
    }

    // MARK: - FilePart new modes

    @Test func filePartWithFileIdRoundTrip() throws {
        let fp = FilePart.withFileId("file-abc123", mediaType: "application/pdf", filename: "report.pdf")
        let part = UIMessagePart.file(fp)
        let decoded = try roundTrip(part)
        #expect(decoded == part)
        if case .file(let decodedFp) = decoded {
            #expect(decodedFp.fileId == "file-abc123")
            #expect(decodedFp.mediaType == "application/pdf")
            #expect(decodedFp.filename == "report.pdf")
        } else {
            Issue.record("Expected file part")
        }
    }

    @Test func filePartWithDataRoundTrip() throws {
        let rawData = Data([0x25, 0x50, 0x44, 0x46]) // %PDF
        let fp = FilePart.withData(rawData, mediaType: "application/pdf", filename: "inline.pdf")
        let part = UIMessagePart.file(fp)
        let decoded = try roundTrip(part)
        #expect(decoded == part)
        if case .file(let decodedFp) = decoded {
            #expect(decodedFp.data == rawData)
            #expect(decodedFp.mediaType == "application/pdf")
        } else {
            Issue.record("Expected file part")
        }
    }

    @Test func imagePartRoundTripsAsFile() throws {
        // v7: an image is a file part with an image media type.
        let fp = FilePart(url: "https://example.com/photo.png", mediaType: "image/png", filename: "photo.png")
        let part = UIMessagePart.file(fp)
        let decoded = try roundTrip(part)
        #expect(decoded == part)
        if case .file(let decodedFp) = decoded {
            #expect(decodedFp.url == "https://example.com/photo.png")
            #expect(decodedFp.mediaType == "image/png")
            #expect(decodedFp.isImage)
        } else {
            Issue.record("Expected file part")
        }
    }

    @Test func legacyImageDiscriminatorDecodesAsFile() throws {
        // Persisted v6 conversations encode images as {"type":"image",...}; v7 must
        // remap the discriminator to .file rather than throw on decode.
        let json = #"{"type":"image","url":"https://example.com/img.png","mediaType":"image/png"}"#
        let decoded = try JSONDecoder().decode(UIMessagePart.self, from: json.data(using: .utf8)!)
        if case .file(let fp) = decoded {
            #expect(fp.url == "https://example.com/img.png")
            #expect(fp.mediaType == "image/png")
        } else {
            Issue.record("Legacy image discriminator must decode as .file")
        }
    }

    @Test func newUIMessageWithImages() {
        let img = FilePart(url: "https://example.com/img.png", mediaType: "image/png")
        let newMsg = NewUIMessage.user(text: "Look at this", images: [img])
        let msg = newMsg.makeMessage(id: "msg-img-001")
        #expect(msg.parts.count == 2)
        if case .file(let fp) = msg.parts[1] {
            #expect(fp.url == "https://example.com/img.png")
            #expect(fp.isImage)
        } else {
            Issue.record("Expected file part (image)")
        }
    }

    @Test func newUIMessageWithFilesAndImages() {
        let file = FilePart(url: "data:application/pdf;base64,abc", mediaType: "application/pdf")
        let img = FilePart(url: "https://example.com/img.png", mediaType: "image/png")
        let newMsg = NewUIMessage.user(text: "Mixed", files: [file], images: [img])
        let msg = newMsg.makeMessage(id: "msg-mixed")
        // text + file + file (images emit .file too)
        #expect(msg.parts.count == 3)
        guard case .file = msg.parts[1] else { Issue.record("Expected file at index 1"); return }
        guard case .file = msg.parts[2] else { Issue.record("Expected file (image) at index 2"); return }
    }
}
