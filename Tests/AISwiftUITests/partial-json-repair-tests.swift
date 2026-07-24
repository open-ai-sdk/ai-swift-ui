import Testing
import Foundation
@testable import AISwiftUI

// MARK: - PartialJSON repair corpus (ported from ai-sdk v7 fix-json.test.ts)

struct PartialJSONRepairTests {

    // MARK: - repair() string output (matches fixJson behavior)

    @Test(arguments: [
        ("", ""),
        ("nul", "null"),
        ("t", "true"),
        ("fals", "false"),
        ("12.", "12"),
        ("12.2", "12.2"),
        ("-12", "-12"),
        ("-", ""),
        ("2.5e", "2.5"),
        ("2.5e-", "2.5"),
        ("2.5e3", "2.5e3"),
        ("-2.5e3", "-2.5e3"),
        ("12.e", "12"),
        ("12.34e", "12.34"),
        ("5e", "5"),
    ])
    func repairLiteralsAndNumbers(_ input: String, _ expected: String) {
        #expect(PartialJSON.repair(input) == expected)
    }

    @Test func repairIncompleteString() {
        #expect(PartialJSON.repair("\"abc") == "\"abc\"")
    }

    @Test func repairEscapeSequence() {
        // A well-formed string with escapes round-trips intact.
        let input = "\"a\\\"b\\\\c\""
        let repaired = PartialJSON.repair(input)
        #expect(repaired == input)
    }

    @Test func repairIncompleteEscape() {
        // Trailing backslash with no escape char: the open string is closed.
        let repaired = PartialJSON.repair("\"value with \\")
        #expect(repaired == "\"value with \"")
    }

    @Test(arguments: [
        "\"\\u", "\"\\u12", "\"text \\u00", "{\"a\":\"\\u12",
    ])
    func repairIncompleteUnicodeEscape(_ input: String) {
        // Must produce parseable JSON (matches fix-json.test.ts assertion).
        let repaired = PartialJSON.repair(input)
        let parsed: Any? = try? JSONSerialization.jsonObject(
            with: repaired.data(using: .utf8)!, options: [.fragmentsAllowed]
        )
        #expect(parsed != nil)
    }

    @Test func repairArrays() {
        #expect(PartialJSON.repair("[1,") == "[1]")
        #expect(PartialJSON.repair("[1") == "[1]")
        #expect(PartialJSON.repair("[") == "[]")
        #expect(PartialJSON.repair("[\"a") == "[\"a\"]")
    }

    @Test func repairObjects() {
        #expect(PartialJSON.repair("{\"a\":") == "{}")
        #expect(PartialJSON.repair("{\"a\":1") == "{\"a\":1}")
        #expect(PartialJSON.repair("{\"a\":1,") == "{\"a\":1}")
        #expect(PartialJSON.repair("{\"a\"") == "{}")
        #expect(PartialJSON.repair("{\"a\":{},") == "{\"a\":{}}")
    }

    @Test func repairNested() {
        #expect(PartialJSON.repair("[[1,") == "[[1]]")
        #expect(PartialJSON.repair("{\"a\":{\"b\":") == "{\"a\":{}}")
        #expect(PartialJSON.repair("{\"a\": {\"b\": {}") == "{\"a\": {\"b\": {}}}")
    }

    // MARK: - decode() -> JSONValue (the reducer-facing path)

    @Test func decodeBuildsPartialObjectProgressively() {
        // Streaming tool-input deltas: each fragment decodes to the best partial so far.
        let step1 = PartialJSON.decode("{\"q\":\"go")
        #expect(step1 == .object(["q": .string("go")]))

        let step2 = PartialJSON.decode("{\"q\":\"go\",\"n\":3")
        #expect(step2 == .object(["q": .string("go"), "n": .int(3)]))
    }

    @Test func decodeReturnsNilOnTotalFailure() {
        // Bytes beyond the cap are rejected.
        let huge = String(repeating: "[", count: PartialJSON.maxStackDepth + 5)
        #expect(PartialJSON.decode(huge) == nil, "deep nesting overflow -> nil")
    }

    @Test func decodeTruncatedSurrogateMidString() {
        // An unterminated string mid-content must still yield the partial prefix.
        let decoded = PartialJSON.decode("\"hello wor")
        #expect(decoded == .string("hello wor"))
    }
}
