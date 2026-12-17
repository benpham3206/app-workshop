#if MODULE_SYNC_CLOUDKIT
import Foundation

/// The limits both cores share. The site's JavaScript core holds the same numbers, and
/// `core/cases/sync.json` holds a case for each.
nonisolated enum SyncLimits {
    /// The largest counter. A JavaScript number holds every integer up to this one exactly, and none above.
    static let maxCounter: Int64 = 9_007_199_254_740_991
    /// The most records one batch holds. CKSyncEngine's limit, read 2026-12-15 (see `modules/sync/README.md`).
    static let batchRecords = 250
    /// The longest id, in characters.
    static let longestID = 64
}

/// A writer, an item, or a revision.
///
/// An id is 1 to 64 characters from `0-9`, `a-z`, and `-`. Two ids compare byte by byte. For this
/// alphabet that is the same order as JavaScript's `<` on strings, with no locale, no case folding,
/// and no Unicode normalization to change it. Comparing by locale puts `w10` before `w9`, and byte
/// by byte puts it after. A UUID in lowercase is an id.
nonisolated struct SyncID: Hashable, Comparable, Codable, Sendable, CustomStringConvertible {
    let text: String

    init?(_ text: String) {
        guard !text.isEmpty, text.utf8.count <= SyncLimits.longestID,
            text.utf8.allSatisfy({ ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x61 && $0 <= 0x7A) || $0 == 0x2D })
        else { return nil }
        self.text = text
    }

    init(from decoder: any Decoder) throws {
        let text = try decoder.singleValueContainer().decode(String.self)
        guard let id = SyncID(text) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Not an id: \(text)"))
        }
        self = id
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(text)
    }

    static func < (left: SyncID, right: SyncID) -> Bool {
        left.text.utf8.lexicographicallyPrecedes(right.text.utf8)
    }

    var description: String { text }
}

/// One JSON value, so a revision's content and a field this build does not know both survive a round trip.
nonisolated enum JSONValue: Hashable, Sendable, Codable {
    case null
    case bool(Bool)
    case integer(Int64)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Int64.self) {
            self = .integer(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([JSONValue].self) {
            self = .array(value)
        } else {
            self = .object(try container.decode([String: JSONValue].self))
        }
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let value): try container.encode(value)
        case .integer(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .string(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        }
    }
}
#endif
