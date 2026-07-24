import Foundation

/// A value type used to create new outgoing user messages before appending to a session.
public struct NewUIMessage: Sendable {
    public var role: ChatRole
    public var text: String
    public var files: [FilePart]
    public var images: [FilePart]

    public init(role: ChatRole = .user, text: String, files: [FilePart] = [], images: [FilePart] = []) {
        self.role = role
        self.text = text
        self.files = files
        self.images = images
    }

    /// Convenience factory for a plain user text message.
    public static func user(text: String, files: [FilePart] = [], images: [FilePart] = []) -> NewUIMessage {
        NewUIMessage(role: .user, text: text, files: files, images: images)
    }

    /// Converts this value into a full `UIMessage` with a new UUID.
    public func makeMessage(id: String = UUID().uuidString, createdAt: Date = Date()) -> UIMessage {
        var parts: [UIMessagePart] = [.text(TextPart(text: text))]
        // v7 collapses images into the single `.file` shape (an image is a file whose
        // mediaType is image/*), so both arrays emit `.file` parts.
        parts += files.map { .file($0) }
        parts += images.map { .file($0) }
        return UIMessage(id: id, role: role, parts: parts, createdAt: createdAt)
    }
}
