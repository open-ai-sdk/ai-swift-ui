import Testing
import Foundation
@testable import AISwiftUI

// MARK: - Data-part schema validation (phase 08)

@MainActor
struct DataPartSchemaValidationTests {

    @Test func validNestedUsagePassesAndFiresOnData() async throws {
        let transport = MockChatTransport(chunks: [
            .start(messageId: "m1"), .startStep,
            .data(name: "usage", payload: .object([
                "inputTokens": .int(10), "outputTokens": .int(5), "totalTokens": .int(15),
            ])),
            .finishStep, .finish(),
        ])
        let session = ChatSession(id: "s1", transport: transport)
        session.dataPartSchemas = ["data-usage": DataPartValidators.usage]

        var fired = false
        session.onData = { name, _ in if name == "usage" { fired = true } }
        await session.send(.user(text: "go"))

        #expect(session.status == .ready)
        #expect(fired, "onData must fire for a valid payload")
    }

    @Test func invalidUsageHaltsStreamAndSuppressesOnData() async throws {
        // Flat (prompt/completion) payload is invalid against the v7 usage schema.
        // The loop must halt: a later data chunk must NOT reach onData.
        let transport = MockChatTransport(chunks: [
            .start(messageId: "m1"), .startStep,
            .data(name: "usage", payload: .object(["promptTokens": .int(10)])),
            .data(name: "later", payload: .string("must-not-appear")),
            .finishStep, .finish(),
        ])
        let session = ChatSession(id: "s2", transport: transport)
        session.dataPartSchemas = ["data-usage": DataPartValidators.usage]

        var onDataNames: [String] = []
        var capturedError: (any Error)?
        session.onData = { name, _ in onDataNames.append(name) }
        session.onError = { capturedError = $0 }
        await session.send(.user(text: "go"))

        #expect(session.status == .error)
        #expect(capturedError is DataPartValidationError)
        #expect(!onDataNames.contains("usage"), "onData must not fire for the invalid chunk")
        #expect(!onDataNames.contains("later"), "the stream must halt before later chunks")
    }

    @Test func noSchemaKeepsPermissiveBehavior() async throws {
        // Same flat payload, but no registered schema ⇒ permissive (no error, onData fires).
        let transport = MockChatTransport(chunks: [
            .start(messageId: "m1"), .startStep,
            .data(name: "usage", payload: .object(["promptTokens": .int(10)])),
            .finishStep, .finish(),
        ])
        let session = ChatSession(id: "s3", transport: transport)

        var fired = false
        var errorFired = false
        session.onData = { name, _ in if name == "usage" { fired = true } }
        session.onError = { _ in errorFired = true }
        await session.send(.user(text: "go"))

        #expect(session.status == .ready)
        #expect(fired)
        #expect(!errorFired)
    }

    @Test func emptyAssistantPlaceholderRemovedOnValidationError() async throws {
        // The malformed data chunk is the first content chunk; the placeholder has no
        // text/tools, so it must be removed (assistant message gone).
        let transport = MockChatTransport(chunks: [
            .start(messageId: "m1"),
            .data(name: "usage", payload: .object(["promptTokens": .int(10)])),
        ])
        let session = ChatSession(id: "s4", transport: transport)
        session.dataPartSchemas = ["data-usage": DataPartValidators.usage]
        await session.send(.user(text: "go"))

        #expect(session.status == .error)
        #expect(session.messages.last?.role == .user, "empty assistant placeholder removed")
    }
}

// MARK: - Built-in validators (phase 08)

struct DataPartValidatorsTests {

    @Test func usageValidatorAcceptsNestedShape() {
        let payload: JSONValue = .object([
            "inputTokens": .int(1), "outputTokens": .int(2), "totalTokens": .int(3),
        ])
        #expect(DataPartValidators.usage(payload) == nil)
    }

    @Test func usageValidatorRejectsFlatPayload() {
        let payload: JSONValue = .object(["promptTokens": .int(1), "completionTokens": .int(2)])
        #expect(DataPartValidators.usage(payload) != nil)
    }

    @Test func usageValidatorRejectsNonIntegerTokenField() {
        let payload: JSONValue = .object(["inputTokens": .string("oops")])
        #expect(DataPartValidators.usage(payload) != nil)
    }

    @Test func suggestedQuestionsValidatorAcceptsStringArray() {
        let payload: JSONValue = .object(["questions": .array([.string("Q1"), .string("Q2")])])
        #expect(DataPartValidators.suggestedQuestions(payload) == nil)
    }

    @Test func suggestedQuestionsValidatorRejectsNonStringEntries() {
        let payload: JSONValue = .object(["questions": .array([.string("Q1"), .int(2)])])
        #expect(DataPartValidators.suggestedQuestions(payload) != nil)
    }

    @Test func suggestedQuestionsValidatorRejectsMissingKey() {
        let payload: JSONValue = .object(["other": .int(1)])
        #expect(DataPartValidators.suggestedQuestions(payload) != nil)
    }
}
