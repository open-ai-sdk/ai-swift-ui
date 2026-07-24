import Foundation

/// Tolerant incremental-JSON repair, ported verbatim from the AI SDK v7
/// `fix-json.ts` (single-pass iterative state machine, no recursion).
///
/// Streaming tool-input deltas arrive as partial JSON fragments. This repairs a
/// fragment into parseable JSON so the reducer can surface a progressively-built
/// `input` object before the authoritative `tool-input-available` arrives. Bounded
/// by a max nesting depth and a max byte size to prevent pathological input.
public enum PartialJSON {

    /// Max accumulated bytes per tool call; overflow is treated as a tool error.
    public static let maxBytes = 1_000_000

    /// Max stack frames before the repair bails out. Each JSON nesting level pushes up
    /// to 2 frames (the "after-value" state + the value's own state), so 130 ≈ the
    /// plan's 64-level nesting cap. Bounded → no unbounded-depth DoS surface.
    public static let maxStackDepth = 130

    /// Repairs a partial JSON fragment into a `JSONValue`, or `nil` on total
    /// failure / overflow. A later authoritative value always overwrites this.
    public static func decode(_ input: String) -> JSONValue? {
        guard input.utf8.count <= maxBytes else { return nil }
        var machine = Machine(input: input)
        let repaired = machine.run()
        guard !machine.overflow else { return nil }
        guard let data = repaired.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(JSONValue.self, from: data)
    }

    /// Repairs a partial JSON fragment into a parseable JSON string (the `fixJson`
    /// algorithm). Faithful port of `packages/ai/src/util/fix-json.ts`.
    static func repair(_ input: String) -> String {
        var machine = Machine(input: input)
        return machine.run()
    }

    // MARK: - Scanner state (mirrors fix-json.ts State union)

    private enum State {
        case root, finish
        case insideString, insideStringEscape, insideStringUnicodeEscape
        case insideLiteral, insideNumber
        case insideObjectStart, insideObjectKey, insideObjectAfterKey
        case insideObjectBeforeValue, insideObjectAfterValue, insideObjectAfterComma
        case insideArrayStart, insideArrayAfterValue, insideArrayAfterComma
    }

    // MARK: - Machine

    private struct Machine {
        let chars: [Character]
        var stack: [State] = [.root]
        var lastValidIndex: Int = -1
        var literalStart: Int? = nil
        var unicodeEscapeDigits: Int = 0
        var overflow: Bool = false

        init(input: String) { chars = Array(input) }

        mutating func run() -> String {
            for i in chars.indices {
                step(at: i)
                if overflow { break }
            }
            return buildResult()
        }

        private mutating func step(at i: Int) {
            let char = chars[i]
            switch stack[stack.count - 1] {
            case .root:
                processValueStart(char, at: i, swap: .finish)
            case .insideObjectStart:
                switch char {
                case "\"":
                    replaceTop(with: .insideObjectKey)
                case "}":
                    lastValidIndex = i
                    stack.removeLast()
                default: break
                }
            case .insideObjectAfterComma:
                if char == "\"" { replaceTop(with: .insideObjectKey) }
            case .insideObjectKey:
                if char == "\"" { replaceTop(with: .insideObjectAfterKey) }
            case .insideObjectAfterKey:
                if char == ":" { replaceTop(with: .insideObjectBeforeValue) }
            case .insideObjectBeforeValue:
                processValueStart(char, at: i, swap: .insideObjectAfterValue)
            case .insideObjectAfterValue:
                processAfterObjectValue(char, at: i)
            case .insideString:
                switch char {
                case "\"":
                    stack.removeLast()
                    lastValidIndex = i
                case "\\":
                    pushChecked(.insideStringEscape)
                default:
                    lastValidIndex = i
                }
            case .insideArrayStart:
                switch char {
                case "]":
                    lastValidIndex = i
                    stack.removeLast()
                default:
                    lastValidIndex = i
                    processValueStart(char, at: i, swap: .insideArrayAfterValue)
                }
            case .insideArrayAfterValue:
                switch char {
                case ",":
                    replaceTop(with: .insideArrayAfterComma)
                case "]":
                    lastValidIndex = i
                    stack.removeLast()
                default:
                    lastValidIndex = i
                }
            case .insideArrayAfterComma:
                processValueStart(char, at: i, swap: .insideArrayAfterValue)
            case .insideStringEscape:
                stack.removeLast()
                if char == "u" {
                    unicodeEscapeDigits = 0
                    pushChecked(.insideStringUnicodeEscape)
                } else {
                    lastValidIndex = i
                }
            case .insideStringUnicodeEscape:
                if isHexDigit(char) {
                    unicodeEscapeDigits += 1
                    if unicodeEscapeDigits == 4 {
                        stack.removeLast()
                        lastValidIndex = i
                    }
                }
            case .insideNumber:
                processNumberChar(char, at: i)
            case .insideLiteral:
                processLiteralChar(char, at: i)
            case .finish:
                break
            }
        }

        private mutating func processValueStart(_ char: Character, at i: Int, swap: State) {
            switch char {
            case "\"":
                lastValidIndex = i
                replaceTopAndPush(swap, .insideString)
            case "f", "t", "n":
                lastValidIndex = i
                literalStart = i
                replaceTopAndPush(swap, .insideLiteral)
            case "-":
                replaceTopAndPush(swap, .insideNumber)
            case "0", "1", "2", "3", "4", "5", "6", "7", "8", "9":
                lastValidIndex = i
                replaceTopAndPush(swap, .insideNumber)
            case "{":
                lastValidIndex = i
                replaceTopAndPush(swap, .insideObjectStart)
            case "[":
                lastValidIndex = i
                replaceTopAndPush(swap, .insideArrayStart)
            default:
                break
            }
        }

        private mutating func processAfterObjectValue(_ char: Character, at i: Int) {
            switch char {
            case ",":
                replaceTop(with: .insideObjectAfterComma)
            case "}":
                lastValidIndex = i
                stack.removeLast()
            default:
                break
            }
        }

        private mutating func processAfterArrayValue(_ char: Character, at i: Int) {
            switch char {
            case ",":
                replaceTop(with: .insideArrayAfterComma)
            case "]":
                lastValidIndex = i
                stack.removeLast()
            default:
                break
            }
        }

        private mutating func processNumberChar(_ char: Character, at i: Int) {
            switch char {
            case "0", "1", "2", "3", "4", "5", "6", "7", "8", "9":
                lastValidIndex = i
            case "e", "E", "-", ".":
                break
            case ",":
                stack.removeLast()
                if stack.last == .insideArrayAfterValue { processAfterArrayValue(char, at: i) }
                if stack.last == .insideObjectAfterValue { processAfterObjectValue(char, at: i) }
            case "}":
                stack.removeLast()
                if stack.last == .insideObjectAfterValue { processAfterObjectValue(char, at: i) }
            case "]":
                stack.removeLast()
                if stack.last == .insideArrayAfterValue { processAfterArrayValue(char, at: i) }
            default:
                stack.removeLast()
            }
        }

        private mutating func processLiteralChar(_ char: Character, at i: Int) {
            guard let start = literalStart else { return }
            let partial = String(chars[start...i])
            if !"false".hasPrefix(partial) && !"true".hasPrefix(partial) && !"null".hasPrefix(partial) {
                stack.removeLast()
                if stack.last == .insideObjectAfterValue {
                    processAfterObjectValue(char, at: i)
                } else if stack.last == .insideArrayAfterValue {
                    processAfterArrayValue(char, at: i)
                }
            } else {
                lastValidIndex = i
            }
        }

        // MARK: Stack helpers

        private mutating func replaceTop(with state: State) {
            stack[stack.count - 1] = state
        }

        private mutating func pushChecked(_ state: State) {
            stack.append(state)
            if stack.count > PartialJSON.maxStackDepth { overflow = true }
        }

        private mutating func replaceTopAndPush(_ swap: State, _ new: State) {
            stack[stack.count - 1] = swap
            pushChecked(new)
        }

        private func isHexDigit(_ char: Character) -> Bool {
            ("0"..."9").contains(char) || ("A"..."F").contains(char) || ("a"..."f").contains(char)
        }

        // MARK: Result fix-up

        private mutating func buildResult() -> String {
            var result = lastValidIndex >= 0 ? String(chars[0...lastValidIndex]) : ""
            var idx = stack.count - 1
            while idx >= 0 {
                switch stack[idx] {
                case .insideString:
                    result += "\""
                case .insideObjectKey, .insideObjectAfterKey, .insideObjectAfterComma,
                     .insideObjectStart, .insideObjectBeforeValue, .insideObjectAfterValue:
                    result += "}"
                case .insideArrayStart, .insideArrayAfterComma, .insideArrayAfterValue:
                    result += "]"
                case .insideLiteral:
                    if let start = literalStart {
                        let partial = String(chars[start..<chars.count])
                        if "true".hasPrefix(partial) {
                            result += String("true".dropFirst(partial.count))
                        } else if "false".hasPrefix(partial) {
                            result += String("false".dropFirst(partial.count))
                        } else if "null".hasPrefix(partial) {
                            result += String("null".dropFirst(partial.count))
                        }
                    }
                default:
                    break
                }
                idx -= 1
            }
            return result
        }
    }
}
