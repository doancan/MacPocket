public enum ProviderID: String, Codable, Sendable, CaseIterable {
    case claude
    case xai
    case openai
    case antigravity

    public static let displayOrder: [ProviderID] = [.claude, .openai, .xai]

    public var isEnabledByDefault: Bool { self != .xai }

    public var displayName: String {
        switch self {
        case .claude: return "Claude"
        case .openai: return "OpenAI"
        case .xai: return "xAI"
        case .antigravity: return "Antigravity"
        }
    }

    public var glyph: String {
        switch self {
        case .claude: return "◐"
        case .openai: return "⬡"
        case .xai: return "✕"
        case .antigravity: return "▲"
        }
    }

    public var signInHint: String {
        switch self {
        case .claude: return "Run /login in Claude Code"
        case .openai: return "Run codex login in Terminal"
        case .xai: return "Run grok login in Terminal"
        case .antigravity: return "Run agy login in Terminal"
        }
    }

    public var clientName: String {
        switch self {
        case .claude: return "Claude Code"
        case .openai: return "Codex CLI"
        case .xai: return "Grok CLI"
        case .antigravity: return "Antigravity"
        }
    }
}
