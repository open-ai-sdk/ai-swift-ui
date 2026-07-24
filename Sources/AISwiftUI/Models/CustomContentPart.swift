import Foundation

/// A provider-defined custom content part (v7 `custom` UI part).
///
/// `kind` is the `"{provider}.{type}"` discriminator; `providerMetadata` carries
/// any provider-specific extensions. Swift does not model custom shapes statically,
/// so consumers read `kind`/`providerMetadata` directly.
public struct CustomContentPart: Codable, Sendable, Equatable {
    public var kind: String
    public var providerMetadata: JSONValue?

    public init(kind: String, providerMetadata: JSONValue? = nil) {
        self.kind = kind
        self.providerMetadata = providerMetadata
    }
}
