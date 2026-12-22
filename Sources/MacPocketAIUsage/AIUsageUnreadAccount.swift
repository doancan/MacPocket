import Foundation

/// A stored account this build cannot read, such as one with a source kind added by a newer version. It is written
/// back unchanged, so a downgrade or an import from a newer build does not lose it, and that build reads it again.
struct AIUsageUnreadAccount: Codable, Equatable, Sendable {
    let value: StoredJSON
    /// The account's own id when it has one, which keeps its limit placements.
    var id: UUID? {
        guard case .object(let fields) = value, case .string(let text)? = fields["id"] else { return nil }
        return UUID(uuidString: text)
    }

    init(from decoder: Decoder) throws { value = try StoredJSON(from: decoder) }
    func encode(to encoder: Encoder) throws { try value.encode(to: encoder) }
}

/// Any JSON value, kept as it was read.
enum StoredJSON: Codable, Equatable, Sendable {
    case null
    case bool(Bool)
    case integer(Int64)
    case number(Double)
    case string(String)
    case array([StoredJSON])
    case object([String: StoredJSON])

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let value = try? c.decode(Bool.self) { self = .bool(value) }
        else if let value = try? c.decode(Int64.self) { self = .integer(value) }
        else if let value = try? c.decode(Double.self) { self = .number(value) }
        else if let value = try? c.decode(String.self) { self = .string(value) }
        else if let value = try? c.decode([StoredJSON].self) { self = .array(value) }
        else { self = .object(try c.decode([String: StoredJSON].self)) }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let value): try c.encode(value)
        case .integer(let value): try c.encode(value)
        case .number(let value): try c.encode(value)
        case .string(let value): try c.encode(value)
        case .array(let value): try c.encode(value)
        case .object(let value): try c.encode(value)
        }
    }
}
