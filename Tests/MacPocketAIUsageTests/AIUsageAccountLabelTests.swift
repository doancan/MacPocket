import Foundation
import XCTest
@testable import MacPocketAIUsage

final class AIUsageAccountLabelTests: XCTestCase {
    private func claude(_ name: String) -> AIUsageAccount {
        AIUsageAccount(name: name, source: .claudeProfile(directory: "/tmp/labels/" + UUID().uuidString, service: nil))
    }

    private func codex(_ name: String) -> AIUsageAccount {
        AIUsageAccount(name: name, source: .codexFile(path: "/tmp/labels/" + UUID().uuidString + "/auth.json"))
    }

    /// Labels of `names`, all Claude accounts, in order.
    private func labels(_ names: [String], length: Int = AIUsageAccountLabel.maximumLength) -> [String?] {
        let accounts = names.map(claude)
        let labels = AIUsageAccountLabel.labels(for: accounts, defaultLabel: "Main", maximumLength: length)
        return accounts.map { labels[$0.id] }
    }

    func testDistinguishingPart() {
        let cases: [(name: String, provider: AIUsageProvider, expected: String?, line: UInt)] = [
            ("Claude", .claude, nil, #line),
            ("Claude (t)", .claude, "t", #line),
            ("Claude (t1)", .claude, "t1", #line),
            ("Claude (work)", .claude, "work", #line),
            ("claude - dev", .claude, "dev", #line),
            ("CLAUDE: Kişisel", .claude, "Kişisel", #line),
            ("Claudette", .claude, "Claudette", #line),
            ("Claude2", .claude, "Claude2", #line),
            ("Work", .claude, "Work", #line),
            ("İş hesabı", .claude, "İş hesabı", #line),
            ("Claude (Öğrenci)", .claude, "Öğrenci", #line),
            ("Claude 🚀", .claude, "🚀", #line),
            ("👩‍💻 Kod", .claude, "👩‍💻 Kod", #line),
            ("", .claude, nil, #line),
            ("   \n\t ", .claude, nil, #line),
            ("Claude ()", .claude, nil, #line),
            ("Claude\n(new\tline)", .claude, "new line", #line),
            ("Codex (team)", .codex, "team", #line),
            ("ChatGPT Plus", .codex, "Plus", #line),
            ("Codex", .codex, nil, #line),
            ("GLM (Z.ai)", .glm, "Z.ai", #line),
            ("Z.ai cn", .glm, "cn", #line),
            ("Claude (work)", .codex, "Claude (work)", #line),
        ]
        for entry in cases {
            XCTAssertEqual(AIUsageAccountLabel.distinguishingPart(of: entry.name, provider: entry.provider), entry.expected,
                           "name: \(entry.name)", line: entry.line)
        }
    }

    func testTruncationKeepsWholeGraphemesAndAddsAnEllipsis() {
        XCTAssertEqual(AIUsageAccountLabel.truncated("work", to: 8), "work")
        XCTAssertEqual(AIUsageAccountLabel.truncated("12345678", to: 8), "12345678")
        XCTAssertEqual(AIUsageAccountLabel.truncated("123456789", to: 8), "1234567…")
        XCTAssertEqual(AIUsageAccountLabel.truncated("Çağrı Şükrü", to: 8), "Çağrı Ş…")
        XCTAssertEqual(AIUsageAccountLabel.truncated("👩‍💻👩‍💻👩‍💻👩‍💻👩‍💻👩‍💻👩‍💻👩‍💻👩‍💻", to: 4), "👩‍💻👩‍💻👩‍💻…")
        XCTAssertEqual(AIUsageAccountLabel.truncated("İİİİİİİİİİ", to: 3), "İİ…")
        XCTAssertEqual(AIUsageAccountLabel.truncated("abc def", to: 5), "abc…", "no space before the ellipsis")
        XCTAssertEqual(AIUsageAccountLabel.middleTruncated("production-east", to: 8), "prod…ast")
    }

    func testLabelsAppearOnlyWhenAProviderHasSeveralAccounts() {
        let solo = claude("Claude (work)"), first = codex("Codex"), second = codex("Codex (team)")
        let labels = AIUsageAccountLabel.labels(for: [solo, first, second], defaultLabel: "Main")
        XCTAssertNil(labels[solo.id])
        XCTAssertEqual(labels[first.id], "Main")
        XCTAssertEqual(labels[second.id], "team")
        XCTAssertTrue(AIUsageAccountLabel.labels(for: [], defaultLabel: "Main").isEmpty)
    }

    func testDiscoveredProfilesNoLongerAllReadClaud() {
        XCTAssertEqual(labels(["Claude", "Claude (t)", "Claude (t1)", "Claude (t2)"]), ["Main", "t", "t1", "t2"])
    }

    func testLabelsStayUnique() {
        let cases: [(names: [String], expected: [String], line: UInt)] = [
            (["Claude", "Claude"], ["Main", "Main 2"], #line),
            (["", "  "], ["Main", "Main 2"], #line),
            (["Claude (work)", "Work", "WORK"], ["work", "Work 2", "WORK 3"], #line),
            (["Claude (Iş)", "Claude (is)"], ["Iş", "is 2"], #line),
            (["production-east", "production-west"], ["product…", "prod…est"], #line),
            (["production-east", "production-east-1", "production-east-2"], ["product…", "prod…t-1", "prod…t-2"], #line),
            (["aaaaaaaaaaaa", "aaaaaaaaaaab", "aaaaaaaaaaac", "aaaaaaaaaaad"], ["aaaaaaa…", "aaaa…aab", "aaaa…aac", "aaaa…aad"], #line),
            (["aaaaaaaaaaaa", "aaaaaaaaaaaa", "aaaaaaaaaaaa"], ["aaaaaaa…", "aaaa…aaa", "aaaaa… 2"], #line),
        ]
        for entry in cases {
            let result = labels(entry.names).map { $0 ?? "-" }
            XCTAssertEqual(result, entry.expected, line: entry.line)
            let keys = result.map { $0.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
            XCTAssertEqual(Set(keys).count, keys.count, "labels collide: \(result)", line: entry.line)
        }
    }

    func testVeryLongAndManyNamesStayShortAndUnique() {
        let names = (0..<40).map { _ in String(repeating: "Ş", count: 200) }
        let result = labels(names).compactMap { $0 }
        XCTAssertEqual(result.count, 40)
        XCTAssertEqual(Set(result).count, 40)
        XCTAssertTrue(result.allSatisfy { $0.count <= AIUsageAccountLabel.maximumLength }, "\(result)")
    }
}
