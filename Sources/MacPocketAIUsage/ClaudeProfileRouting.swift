import Foundation

/// A Claude Code profile can send its requests to another provider's Anthropic-compatible endpoint by setting
/// `env.ANTHROPIC_BASE_URL` in its `settings.json`. Such a profile is a GLM (Z.ai) setup, not a Claude account: it is
/// neither added nor renewed as one. Only the base URL is decoded; no other value of the file is kept.
enum ClaudeProfileRouting {
    static func routesToOtherProvider(_ folder: URL) -> Bool {
        struct Settings: Decodable {
            struct Environment: Decodable {
                let baseURL: String?
                enum CodingKeys: String, CodingKey { case baseURL = "ANTHROPIC_BASE_URL" }
            }
            let env: Environment?
        }
        guard let data = try? AIUsageCredentials.readPrivateFile(folder.appending(path: "settings.json")),
              let base = (try? JSONDecoder().decode(Settings.self, from: data))?.env?.baseURL else { return false }
        return isOtherProvider(base)
    }

    static func isOtherProvider(_ baseURL: String) -> Bool {
        guard let host = URL(string: baseURL.trimmingCharacters(in: .whitespaces))?.host?.lowercased() else { return false }
        return ["z.ai", "bigmodel.cn"].contains { host == $0 || host.hasSuffix("." + $0) }
    }
}
