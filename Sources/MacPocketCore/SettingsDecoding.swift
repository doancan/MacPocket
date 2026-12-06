import Foundation

/// Settings a tool stores as JSON and that start from known defaults.
public protocol DefaultedSettings: Codable {
    init()
}

public extension DefaultedSettings {
    /// Decodes settings saved by this or an earlier version.
    ///
    /// A synthesized decoder rejects the whole value when one key is missing or unreadable, so every new option
    /// would reset all of a person's settings on update. Here only the key the decoder names is repaired: a
    /// missing key takes its default, and a stored value that no longer decodes (a renamed case, a changed type)
    /// takes its default, or is dropped when the default is nil. Everything else keeps its stored value.
    ///
    /// Keys the decoder accepts are never filled in from the defaults: an optional the person cleared is stored
    /// as an absent key, and filling it would bring back, say, a shortcut they removed. Repairs replace a whole
    /// top-level value, never merge into it, because a nested dictionary is a person's own map (apps, shortcuts).
    /// That also means a list of synthesized elements (rules, bindings) falls back as a whole when its element
    /// type gains a required field: such an element type needs its own tolerant `init(from:)` in that change.
    static func decodeKeepingStoredValues(from data: Data) -> Self? {
        guard var object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let encodedDefaults = try? JSONEncoder().encode(Self()),
              let defaults = (try? JSONSerialization.jsonObject(with: encodedDefaults)) as? [String: Any] else { return nil }
        let decoder = JSONDecoder()
        var repaired = Set<String>()
        // Each pass repairs one more key, so the loop ends after at most one pass per key.
        while true {
            guard let current = try? JSONSerialization.data(withJSONObject: object) else { return nil }
            do {
                return try decoder.decode(Self.self, from: current)
            } catch let error as DecodingError {
                guard let key = error.topLevelKey, repaired.insert(key).inserted else { return nil }
                object[key] = defaults[key]
            } catch {
                return nil
            }
        }
    }

    /// The settings stored under `key`, or the defaults when nothing readable is stored.
    static func stored(in defaults: UserDefaults, key: String) -> Self {
        defaults.data(forKey: key).flatMap(decodeKeepingStoredValues(from:)) ?? Self()
    }
}

private extension DecodingError {
    /// The top-level key of the value that failed, or nil when the whole document is unreadable.
    var topLevelKey: String? {
        switch self {
        case .keyNotFound(let key, let context):
            (context.codingPath.first ?? key).stringValue
        case .typeMismatch(_, let context), .valueNotFound(_, let context), .dataCorrupted(let context):
            context.codingPath.first?.stringValue
        @unknown default:
            nil
        }
    }
}
