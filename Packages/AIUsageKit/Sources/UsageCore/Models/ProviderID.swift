public enum ProviderID: String, Codable, Sendable, CaseIterable {
    case claude
    case xai
    case openai
    case antigravity
    case zai

    public static let displayOrder: [ProviderID] = [.claude, .openai, .xai]

    public var isEnabledByDefault: Bool { self != .xai && self != .zai }

    public var displayName: String {
        switch self {
        case .claude: return "Claude"
        case .openai: return "OpenAI"
        case .xai: return "xAI"
        case .antigravity: return "Antigravity"
        case .zai: return "Z.ai"
        }
    }

    public var glyph: String {
        switch self {
        case .claude: return "◐"
        case .openai: return "⬡"
        case .xai: return "✕"
        case .antigravity: return "▲"
        case .zai: return "Z"
        }
    }

    public var signInHint: String {
        switch self {
        case .claude: return "Run /login in Claude Code"
        case .openai: return "Run codex login in Terminal"
        case .xai: return "Run grok login in Terminal"
        case .antigravity: return "Run agy login in Terminal"
        case .zai: return "Enter a Z.ai API key"
        }
    }

    public var clientName: String {
        switch self {
        case .claude: return "Claude Code"
        case .openai: return "Codex CLI"
        case .xai: return "Grok CLI"
        case .antigravity: return "Antigravity"
        case .zai: return "Z.ai API key"
        }
    }
}
