import Foundation

/// A file attachment part of a UI message.
///
/// In v7 a single `file` shape carries all file-like content (documents AND images);
/// the former `.image` case is collapsed into `.file` (an image is a file whose
/// `mediaType` starts with `image/`). Gemini's `thoughtSignature` is preserved via
/// `providerMetadata` rather than a dedicated field.
///
/// Content modes (priority order): fileId > data > url.
public struct FilePart: Codable, Sendable, Equatable {
    /// The URL or data URI of the file (empty string when fileId/data mode is used).
    public var url: String
    /// MIME type (e.g. "application/pdf", "image/png").
    public var mediaType: String
    /// Original filename, if available.
    public var filename: String?
    /// Provider-side file identifier (e.g. OpenAI file ID).
    public var fileId: String?
    /// Inline binary content. Encoded as base64 in JSON.
    public var data: Data?
    /// Provider-specific file metadata (e.g. Gemini `thoughtSignature`).
    public var providerMetadata: JSONValue?
    /// Provider-assigned reference id for a stored file.
    public var providerReference: JSONValue?

    /// URL mode initializer (backwards compatible).
    public init(url: String, mediaType: String, filename: String? = nil) {
        self.url = url
        self.mediaType = mediaType
        self.filename = filename
    }

    /// Creates a FilePart using a provider file ID.
    public static func withFileId(_ fileId: String, mediaType: String, filename: String? = nil) -> FilePart {
        var fp = FilePart(url: "", mediaType: mediaType, filename: filename)
        fp.fileId = fileId
        return fp
    }

    /// Creates a FilePart using inline binary data.
    public static func withData(_ data: Data, mediaType: String, filename: String? = nil) -> FilePart {
        var fp = FilePart(url: "", mediaType: mediaType, filename: filename)
        fp.data = data
        return fp
    }
}

// MARK: - Typed accessors

public extension FilePart {
    /// Whether this file part represents an image (based on media type).
    var isImage: Bool {
        mediaType.hasPrefix("image/")
    }

    /// Extracts image binary data from inline `data` field or from a `data:` URL.
    var imageData: Data? {
        if let data { return data }
        guard url.hasPrefix("data:"),
              let base64Range = url.range(of: ";base64,") else { return nil }
        let base64String = String(url[base64Range.upperBound...])
        return Data(base64Encoded: base64String)
    }

    /// Gemini multi-turn image-editing thought signature.
    ///
    /// Stored under `providerMetadata["gemini"]["thoughtSignature"]`. Defensive: returns
    /// `nil` (never crashes) when the keypath is absent or holds a non-string value, so
    /// provider drift or hostile metadata cannot crash a decode.
    var thoughtSignature: String? {
        guard let meta = providerMetadata,
              case .object(let topLevel) = meta,
              case .object(let gemini) = topLevel["gemini"] ?? .null,
              case .string(let signature) = gemini["thoughtSignature"] ?? .null else {
            return nil
        }
        return signature
    }
}
