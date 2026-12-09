import Foundation
import MacPocketCore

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

    /// "Sahipsiz" or "Terminal içinde": who keeps it running.
    static func owner(_ finding: ForgottenFinding) -> String {
        finding.supervisor.map { String(localized: "\($0) içinde") } ?? String(localized: "Sahipsiz")
    }

    /// One line under the title: how long, how busy, whose. A named leftover also says how much memory it holds,
    /// which is often why it matters (an idle Gradle daemon or a loaded model).
    @MainActor
    static func summary(_ finding: ForgottenFinding) -> String {
        if let memory = presetMemory(finding) {
            return String(localized: "\(duration(finding.runningFor)) çalışıyor · ortalama \(pocketPercent(finding.cpuPercent)) işlemci · \(memory) bellek · \(owner(finding))")
        }
        return String(localized: "\(duration(finding.runningFor)) çalışıyor · ortalama \(pocketPercent(finding.cpuPercent)) işlemci · \(owner(finding))")
    }

    /// "1,2 GB" for a named leftover whose memory could be read; nil otherwise.
    @MainActor
    static func presetMemory(_ finding: ForgottenFinding) -> String? {
        guard finding.preset != nil, let bytes = finding.residentBytes else { return nil }
        return pocketBytes(bytes)
    }

    /// What Stop does, in the confirmation and the button's help.
    static func stopExplanation(_ finding: ForgottenFinding) -> String {
        if case .shutdownSimulator? = finding.stopAction {
            return String(localized: "Simülatör Xcode’un yaptığı gibi kapatılır; açık uygulamaları kapanır.")
        }
        if finding.containsVirtualMachine {
            return String(localized: "Sanal makine kapanır ve içindeki tüm konteynerler durur; diske yazılmamış veriler kaybolabilir. MacPocket bunu hiçbir zaman kendiliğinden durdurmaz.")
        }
        // A kernel under a Jupyter server is named by what it loses, not by the tree's title.
        switch finding.heldWork ?? finding.preset {
        case .ollama?, .lmStudio?:
            return String(localized: "Yüklü model bellekten çıkar; yarım kalan yanıtlar kaybolur. MacPocket bunu hiçbir zaman kendiliğinden durdurmaz.")
        case .jupyterKernel?:
            return String(localized: "Jupyter çekirdeği de durur ve kaydedilmemiş notebook durumu kaybolur: değişkenler ve yüklenen veriler yeniden hesaplanmalı. MacPocket bunu hiçbir zaman kendiliğinden durdurmaz.")
        default: break
        }
        return String(localized: "Süreç ve başlattıkları önce kibarca, yanıt vermezlerse zorla durdurulur. Kaydedilmemiş işler kaybolabilir.")
    }

    static func notificationTitle(_ finding: ForgottenFinding, kind: ForgottenNotificationContent.Kind, graceSeconds: Int) -> String {
        switch kind {
        case .finding: String(localized: "Unutulmuş olabilir: \(finding.title)")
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
            return finding.restartsItself ? base + " " + restartsSentence : base
        case .grace:
            return String(localized: "Sahipsiz çalışıyor ve otomatik durdurma açık. Sürsün istiyorsan Çalışmaya devam etsin’i seç.")
        case .stopped:
            return String(localized: "Geçmişi Ayarlar › İzleme’de görebilirsin.")
        }
    }

    static let restartsSentence = String(localized: "Her durdurulduğunda yeniden başlıyor; Başlangıç Öğeleri’ne bakabilirsin.")

    private static func ownerSentence(_ finding: ForgottenFinding) -> String {
        finding.supervisor.map { String(localized: "\($0) içinde çalışıyor.") } ?? String(localized: "Onu başlatan bir pencere ya da terminal açık değil.")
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
