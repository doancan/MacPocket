import MacPocketCore
import SwiftUI

/// What MacPocket is in the middle of right now. The quit guard (`applicationShouldTerminate`) and the update
/// cue both ask this one place, so they never disagree about whether it is safe to quit. Sparkle's own Install
/// and Relaunch goes through the quit guard too: when it refuses, Sparkle closes its window and keeps the update.
@MainActor
enum PocketActivity {
    /// Reads `@Observable` state only, so a SwiftUI body that calls it redraws when an operation starts or ends.
    /// Services report into `PocketOperationState` rather than being read here, so asking never creates the
    /// service of a module that is switched off.
    static var running: Set<BusyActivity> {
        var running = PocketOperationState.shared.running
        // A switched-off Performans module has no model to ask, and asking would create one.
        if PocketModuleRuntime.shared.available.contains(.benchmark), BenchmarkModel.shared.isBusy { running.insert(.benchmark) }
        return running
    }

    static var blocker: BusyActivity? { TerminationBlockers.first(of: running) }
}

extension BusyActivity {
    /// Under the update cue while the restart has to wait.
    var restartHint: String {
        switch self {
        case .benchmark: String(localized: "Performans testi bitince yeniden başlatabilirsin")
        case .homebrew: String(localized: "Homebrew işlemi bitince yeniden başlatabilirsin")
        case .uninstall: String(localized: "Kaldırma bitince yeniden başlatabilirsin")
        case .diskCleanup: String(localized: "Silme bitince yeniden başlatabilirsin")
        case .developerStorageMove: String(localized: "Taşıma bitince yeniden başlatabilirsin")
        case .screenRecording: String(localized: "Ekran kaydı bitince yeniden başlatabilirsin")
        }
    }

    /// Title and message of the alert that keeps MacPocket open. The benchmark has its own alert, which can stop
    /// the test and quit.
    var quitAlert: (title: String, message: String) {
        switch self {
        case .benchmark:
            (String(localized: "Performans testi sürüyor"),
             String(localized: "Çıkarsan test durdurulur ve sonucu kaydedilmez. Disk testi geçici dosyasını silerek kapanır."))
        case .homebrew:
            (String(localized: "Uygulama işlemi sürüyor"),
             String(localized: "Homebrew işleminin tamamlanmasını beklemelisin. Sonucunu Uygulamalar’da ya da Geliştirici › Homebrew’da görebilirsin."))
        case .uninstall:
            (String(localized: "Uygulama kaldırılıyor"),
             String(localized: "Kaldırma bitene kadar beklemelisin. Sonucu Uygulamalar bölümünde görebilirsin."))
        case .diskCleanup:
            (String(localized: "Dosyalar siliniyor"),
             String(localized: "Silme bitene kadar beklemelisin. Sonucu Disk Yöneticisi’nde görebilirsin."))
        case .developerStorageMove:
            (String(localized: "Geliştirici verileri taşınıyor"),
             String(localized: "Taşıma bitene kadar beklemelisin. Sonucu Geliştirici › Depolama Yeri’nde görebilirsin."))
        case .screenRecording:
            (String(localized: "Ekran kaydı sürüyor"),
             String(localized: "Şimdi çıkarsan kayıt kaybolabilir. Önce kaydı durdurup dosyanın kaydedilmesini bekle."))
        }
    }
}

extension Notification.Name {
    /// Posted whenever MacPocket refuses to quit, so an update restart that was waiting on the quit can be offered again.
    static let pocketTerminationCancelled = Notification.Name("MacPocket.terminationCancelled")
}
