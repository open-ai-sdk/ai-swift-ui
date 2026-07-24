import Foundation

/// A validator for a `data-{name}` chunk payload. Returns `nil` when valid, or a
/// `DataPartValidationError` describing the failure. Plain closure (no combinator
/// engine) to keep validation shallow and free of unbounded-depth DoS surface.
public typealias DataPartValidator = @Sendable (JSONValue) -> DataPartValidationError?

/// Built-in validators for well-known `data-*` chunk types, keyed by full chunk type.
public enum DataPartValidators {

    /// Validates a v7 nested `data-usage` payload: an object with `inputTokens` or
    /// `outputTokens`, whose token fields (when present) are integers.
    public static let usage: DataPartValidator = { payload in
        guard case .object(let obj) = payload else {
            return DataPartValidationError(type: "data-usage", reason: "expected an object")
        }
        guard obj["inputTokens"] != nil || obj["outputTokens"] != nil else {
            return DataPartValidationError(
                type: "data-usage", reason: "missing inputTokens/outputTokens"
            )
        }
        for key in ["inputTokens", "outputTokens", "totalTokens"] {
            if let v = obj[key], case .int = v { continue }
            else if obj[key] != nil {
                return DataPartValidationError(type: "data-usage", reason: "\(key) must be an integer")
            }
        }
        return nil
    }

    /// Validates a `data-suggested-questions` payload: `{ questions: [string, ...] }`.
    public static let suggestedQuestions: DataPartValidator = { payload in
        guard case .object(let obj) = payload,
              case .array(let arr) = obj["questions"] else {
            return DataPartValidationError(
                type: "data-suggested-questions", reason: "expected { questions: [...] }"
            )
        }
        let allStrings = arr.allSatisfy {
            if case .string = $0 { return true }
            return false
        }
        return allStrings
            ? nil
            : DataPartValidationError(type: "data-suggested-questions", reason: "questions must be strings")
    }
}
