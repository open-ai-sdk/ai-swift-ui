/// A discriminated union of all possible content parts within a `UIMessage`.
public enum UIMessagePart: Sendable, Equatable {
    case text(TextPart)
    case reasoning(ReasoningPart)
    case toolInvocation(ToolInvocationPart)
    case sourceURL(SourceURLPart)
    case sourceDocument(SourceDocumentPart)
    case file(FilePart)
    /// Reasoning artifact emitted as a file (v7 `reasoning-file`).
    case reasoningFile(FilePart)
    /// Boundary marker between steps (v7 `step-start`); carries no payload.
    case stepStart
    /// Provider-defined custom content (v7 `custom`).
    case custom(CustomContentPart)
    case data(DataPart)
}

// MARK: - Codable

extension UIMessagePart: Codable {
    private enum PartType: String, Codable {
        case text
        case reasoning
        case toolInvocation = "tool-invocation"
        case sourceURL = "source-url"
        case sourceDocument = "source-document"
        case file
        // v7 collapses the legacy `image` case into `file`. The decoder remaps an
        // incoming `image` discriminator to `file` (see `init(rawValue:)`) so
        // persisted v6 conversations still decode.
        case reasoningFile = "reasoning-file"
        case stepStart = "step-start"
        case custom
        case data

        /// Tolerant init: a legacy `"image"` discriminator decodes as `.file`.
        init(from decoder: any Decoder) throws {
            let container = try decoder.singleValueContainer()
            let raw = try container.decode(String.self)
            switch raw {
            case "image":
                self = .file
            default:
                guard let value = PartType(rawValue: raw) else {
                    throw DecodingError.dataCorruptedError(
                        in: container,
                        debugDescription: "Unknown part type: \(raw)"
                    )
                }
                self = value
            }
        }
    }

    private enum CodingKeys: String, CodingKey {
        case type
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let type_ = try container.decode(PartType.self, forKey: .type)
        switch type_ {
        case .text:
            self = .text(try TextPart(from: decoder))
        case .reasoning:
            self = .reasoning(try ReasoningPart(from: decoder))
        case .toolInvocation:
            self = .toolInvocation(try ToolInvocationPart(from: decoder))
        case .sourceURL:
            self = .sourceURL(try SourceURLPart(from: decoder))
        case .sourceDocument:
            self = .sourceDocument(try SourceDocumentPart(from: decoder))
        case .file:
            self = .file(try FilePart(from: decoder))
        case .reasoningFile:
            self = .reasoningFile(try FilePart(from: decoder))
        case .stepStart:
            self = .stepStart
        case .custom:
            self = .custom(try CustomContentPart(from: decoder))
        case .data:
            self = .data(try DataPart(from: decoder))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        switch self {
        case .text(let p):
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(PartType.text, forKey: .type)
            try p.encode(to: encoder)
        case .reasoning(let p):
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(PartType.reasoning, forKey: .type)
            try p.encode(to: encoder)
        case .toolInvocation(let p):
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(PartType.toolInvocation, forKey: .type)
            try p.encode(to: encoder)
        case .sourceURL(let p):
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(PartType.sourceURL, forKey: .type)
            try p.encode(to: encoder)
        case .sourceDocument(let p):
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(PartType.sourceDocument, forKey: .type)
            try p.encode(to: encoder)
        case .file(let p):
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(PartType.file, forKey: .type)
            try p.encode(to: encoder)
        case .reasoningFile(let p):
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(PartType.reasoningFile, forKey: .type)
            try p.encode(to: encoder)
        case .stepStart:
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(PartType.stepStart, forKey: .type)
        case .custom(let p):
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(PartType.custom, forKey: .type)
            try p.encode(to: encoder)
        case .data(let p):
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(PartType.data, forKey: .type)
            try p.encode(to: encoder)
        }
    }
}
