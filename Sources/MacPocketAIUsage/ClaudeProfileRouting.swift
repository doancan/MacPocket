import Foundation
import UsageCore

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

    /// The status of a tracked Claude account whose profile was routed to Z.ai after it was added.
    static let message = "Claude Code is routed to Z.ai"

    /// Stands in for such an account: it sends nothing, so the profile's old Claude token never leaves the Mac.
    struct Provider: UsageProvider {
        let id: ProviderID = .claude
        func fetch() async throws -> FetchOutcome {
            FetchOutcome(snapshot: UsageSnapshot(provider: .claude, fetchedAt: .now, limits: [], status: .error(message: message)),
                         requestSent: false)
        }
    }

    static func isOtherProvider(_ baseURL: String) -> Bool {
        guard let host = URL(string: baseURL.trimmingCharacters(in: .whitespaces))?.host?.lowercased() else { return false }
        return ["z.ai", "bigmodel.cn"].contains { host == $0 || host.hasSuffix("." + $0) }
    }
}
