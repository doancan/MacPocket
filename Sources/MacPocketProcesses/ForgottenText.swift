import Foundation
import MacPocketCore
import MacPocketUI

/// The guard's wording, in one place for the notifications, the rows, the card and the panel.
enum ForgottenText {
    static func categoryTitle(_ category: ForgottenCategory) -> String {
        switch category {
        case .simulator: String(localized: "Simülatörler")
        case .headlessBrowser: String(localized: "Başsız tarayıcılar")
        case .devServer: String(localized: "Geliştirme sunucuları")
        case .buildTool: String(localized: "Derleme araçları")
        case .other: String(localized: "Diğer süreçler")
        }
    }

    static func symbol(_ category: ForgottenCategory) -> String {
        switch category {
        case .simulator: "iphone"
        case .headlessBrowser: "globe"
        case .devServer: "server.rack"
        case .buildTool: "hammer"
        case .other: "gearshape.2"
        }
    }

    static func policyTitle(_ policy: ForgottenPolicy) -> String {
        switch policy {
        case .off: String(localized: "Kapalı")
        case .notify: String(localized: "Bildir")
        case .auto: String(localized: "Otomatik durdur")
        }
    }

    /// "3 gün", "5 sa 12 dk", "40 dk": how long it has been running.
    static func duration(_ seconds: TimeInterval) -> String {
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .abbreviated
        formatter.maximumUnitCount = 2
        formatter.allowedUnits = seconds >= 86_400 ? [.day, .hour] : [.hour, .minute]
        return formatter.string(from: max(60, seconds)) ?? ""
    }

    /// What the row and the notification call the work: what is busy. Forty compilers under a build driver are
    /// "swift-frontend"; the stop confirmation names the whole tree.
    static func displayTitle(_ finding: ForgottenFinding) -> String { finding.busiestName ?? finding.title }

    /// The name people know a coding agent session by, from its executable's name; nil for anything else.
    static func agentTitle(_ name: String) -> String? {
        switch name {
        case "claude": "Claude Code"
        case "codex": "Codex"
        case "opencode": "OpenCode"
        case "cursor-agent": "Cursor Agent"
        case "crush": "Crush"
        case "goose": "Goose"
        default: nil
        }
    }

    /// "Sahipsiz", "Terminal içinde", "bir terminalde" or "Ghostty içindeki Claude Code oturumunda": who keeps it running.
    static func owner(_ finding: ForgottenFinding) -> String {
        guard let supervisor = finding.supervisor else {
            return finding.runsInTerminal ? String(localized: "bir terminalde") : String(localized: "Sahipsiz")
        }
        if let agent = agentTitle(supervisor) {
            return finding.supervisorHost.map { String(localized: "\($0) içindeki \(agent) oturumunda") }
                ?? String(localized: "\(agent) oturumunda")
        }
        return String(localized: "\(supervisor) içinde")
    }

    /// "son giriş 2 sa önce": how long nobody has typed in the work's terminal, when that could be read.
    static func lastInput(_ finding: ForgottenFinding) -> String? {
        finding.terminalIdleFor.map { String(localized: "son giriş \(duration($0)) önce") }
    }

    /// One line under the title: how long, how busy, whose, and when someone last typed in its terminal. A named
    /// leftover also says how much memory it holds, which is often why it matters (an idle Gradle daemon or a model).
    @MainActor
    static func summary(_ finding: ForgottenFinding) -> String {
        var parts = [String(localized: "\(duration(finding.runningFor)) çalışıyor"),
                     String(localized: "ortalama \(pocketPercent(finding.cpuPercent)) işlemci")]
        if let memory = presetMemory(finding) { parts.append(String(localized: "\(memory) bellek")) }
        parts.append(owner(finding))
        if let input = lastInput(finding) { parts.append(input) }
        return parts.joined(separator: " · ")
    }

    /// "1,2 GB" for a named leftover whose memory could be read; nil otherwise.
    @MainActor
    static func presetMemory(_ finding: ForgottenFinding) -> String? {
        guard finding.preset != nil, let bytes = finding.residentBytes else { return nil }
        return pocketBytes(bytes)
    }

    /// What Stop does, in the confirmation and the button's help: where the work runs, which processes end, and what
    /// may be lost.
    static func stopExplanation(_ finding: ForgottenFinding) -> String {
        if case .shutdownSimulator? = finding.stopAction {
            return String(localized: "Simülatör Xcode’un yaptığı gibi kapatılır; açık uygulamaları kapanır.")
        }
        return ([stopPlace(finding), stopScope(finding)].compactMap { $0 } + [stopLoss(finding)]).joined(separator: " ")
    }

    /// Where the work runs, said plainly when that is a place someone works in, and what stays open there.
    static func stopPlace(_ finding: ForgottenFinding) -> String? {
        guard finding.stopsWorkWhereAPersonWorks else { return nil }
        let place = finding.runsInTerminal ? String(localized: "Bu terminal sekmesinde çalışan iş durur.")
            : String(localized: "\(finding.supervisor ?? "") içinde çalışan bu iş durur.")
        guard let agent = finding.supervisor.flatMap(agentTitle) else { return place }
        return place + " " + String(localized: "\(agent) oturumu açık kalır; yalnızca başlattığı bu iş durur.")
    }

    /// "44 süreç durur: swift-frontend ×40, swift-build, zsh…": the processes of the last sample, most numerous first.
    /// The stopper reads the tree again when it acts, so what the work started since then stops too.
    static func stopScope(_ finding: ForgottenFinding) -> String? {
        guard finding.stopAction == .stop, !finding.members.isEmpty else { return nil }
        var counts: [String: Int] = [:]
        var order: [String] = []
        for member in finding.members {
            let name = member.executablePath.split(separator: "/").last.map(String.init) ?? member.executablePath
            if counts[name] == nil { order.append(name) }
            counts[name, default: 0] += 1
        }
        let ranked = order.enumerated().map { (name: $0.element, count: counts[$0.element, default: 0], position: $0.offset) }
            .sorted { ($0.count, -$0.position) > ($1.count, -$1.position) }
        let shown = ranked.prefix(3).map { $0.count > 1 ? "\($0.name) ×\($0.count)" : $0.name }.joined(separator: ", ")
        let count = finding.members.count
        guard count > 1 else { return String(localized: "\(count) süreç durur: \(shown).") }
        let list = ranked.count > 3 ? shown + "…" : shown + "."
        return String(localized: "\(count) süreç durur: \(list)") + " " + String(localized: "Bu arada başlattıkları da durur.")
    }

    /// What may be lost.
    private static func stopLoss(_ finding: ForgottenFinding) -> String {
        if finding.containsVirtualMachine {
            return String(localized: "Sanal makine kapanır ve içindeki tüm konteynerler durur; diske yazılmamış veriler kaybolabilir. MacPocket bunu hiçbir zaman kendiliğinden durdurmaz.")
        }
        // A kernel under a Jupyter server is named by what it loses, not by the tree's title.
        switch finding.heldWork ?? finding.preset {
        case .ollama?, .lmStudio?:
            return String(localized: "Yüklü model bellekten çıkar; yarım kalan yanıtlar kaybolur. MacPocket bunu hiçbir zaman kendiliğinden durdurmaz.")
        case .jupyterKernel?:
            return String(localized: "Jupyter çekirdeği durur ve kaydedilmemiş notebook durumu kaybolur: değişkenler ve yüklenen veriler yeniden hesaplanmalı. MacPocket bunu hiçbir zaman kendiliğinden durdurmaz.")
        default:
            return String(localized: "Önce kibarca, yanıt vermeyenler zorla durdurulur. Kaydedilmemiş işler kaybolabilir.")
        }
    }

    static func notificationTitle(_ finding: ForgottenFinding, kind: ForgottenNotificationContent.Kind, graceSeconds: Int) -> String {
        switch kind {
        case .finding: String(localized: "Unutulmuş olabilir: \(displayTitle(finding))")
        case .grace: String(localized: "\(finding.title) \(graceSeconds) sn sonra durdurulacak")
        case .stopped: String(localized: "\(finding.title) durduruldu")
        }
    }

    @MainActor
    static func notificationBody(_ finding: ForgottenFinding, kind: ForgottenNotificationContent.Kind) -> String {
        switch kind {
        case .finding:
            let base = presetMemory(finding).map {
                String(localized: "\(duration(finding.runningFor)) çalışıyor, ortalama \(pocketPercent(finding.cpuPercent)) işlemci ve \($0) bellek kullanıyor. \(ownerSentence(finding))")
            } ?? String(localized: "\(duration(finding.runningFor)) çalışıyor ve ortalama \(pocketPercent(finding.cpuPercent)) işlemci kullanıyor. \(ownerSentence(finding))")
            let idle = finding.terminalIdleFor.map { " " + String(localized: "Terminalinde son giriş \(duration($0)) önce.") } ?? ""
            return base + idle + (finding.restartsItself ? " " + restartsSentence : "")
        case .grace:
            return String(localized: "Sahipsiz çalışıyor ve otomatik durdurma açık. Sürsün istiyorsan Çalışmaya devam etsin’i seç.")
        case .stopped:
            return String(localized: "Geçmişi Ayarlar › İzleme’de görebilirsin.")
        }
    }

    static let restartsSentence = String(localized: "Her durdurulduğunda yeniden başlıyor; Başlangıç Öğeleri’ne bakabilirsin.")

    private static func ownerSentence(_ finding: ForgottenFinding) -> String {
        guard finding.runsWherePersonWorks else { return String(localized: "Onu başlatan bir pencere ya da terminal açık değil.") }
        guard finding.supervisor != nil else { return String(localized: "Bir terminalde çalışıyor.") }
        return String(localized: "\(owner(finding)) çalışıyor.")
    }

    static func historyTitle(_ entry: ForgottenHistoryEntry) -> String {
        switch entry.kind {
        case .stoppedAutomatically: String(localized: "Otomatik durduruldu")
        case .stopped: String(localized: "Durduruldu")
        case .exempted: String(localized: "Hep yok sayılıyor")
        }
    }

    static func historyOutcome(_ outcome: ForgottenHistoryEntry.Outcome) -> String? {
        switch outcome {
        case .stopped, .none: nil
        case .alreadyGone: String(localized: "zaten çalışmıyordu")
        case .partial: String(localized: "kısmen")
        case .failed: String(localized: "başarısız")
        }
    }
}
