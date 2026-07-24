import Foundation

/// Streaming state of a text or reasoning part (v7 `state` field).
///
/// `.streaming` while deltas are arriving; `.done` once the block completes.
/// Absent (`nil`) for parts that arrived already-complete.
public enum PartState: String, Codable, Sendable, Equatable {
    case streaming
    case done
}
