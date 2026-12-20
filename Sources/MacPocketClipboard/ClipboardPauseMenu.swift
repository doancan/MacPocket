import MacPocketCore
import MacPocketShared
import MacPocketUI
import SwiftUI

/// Pauses clipboard history (before copying something sensitive from an app the exclusions don't cover) or
/// resumes it. Used by the history page, the menu bar list and the panel.
package struct ClipboardPauseMenu: View {
    @ObservedObject var service: ClipboardService

    package init(service: ClipboardService) { self.service = service }

    package var body: some View {
        if service.pause != nil {
            Button { service.resumeHistory() } label: {
                Label("Sürdür", systemImage: "play.circle")
            }
            .help(Self.status(of: service.pause))
        } else {
            Menu {
                ForEach(ClipboardPauseChoice.allCases, id: \.self) { choice in
                    Button(choice.menuTitle) { service.pauseHistory(choice.pause(from: Date())) }
                }
            } label: {
                Label("Duraklat", systemImage: "pause.circle")
            }
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Pano geçmişini duraklat")
            .disabled(!service.settings.enabled)
        }
    }

    /// "Paused until 14:30" style line for the history's status.
    package static func status(of pause: ClipboardPause?) -> String {
        switch pause {
        case nil: ""
        case .untilNextCopy: String(localized: "Pano geçmişi duraklatıldı: sonraki kopya kaydedilmez.")
        case .until(let end): String(localized: "Pano geçmişi duraklatıldı; bitiş saati \(pocketClockTime(end)).")
        }
    }
}

/// The pauses offered in the menus and in Shortcuts.
package enum ClipboardPauseChoice: String, CaseIterable {
    case fifteenMinutes, oneHour, nextCopy

    var menuTitle: String {
        switch self {
        case .fifteenMinutes: String(localized: "15 dakika duraklat")
        case .oneHour: String(localized: "1 saat duraklat")
        case .nextCopy: String(localized: "Sonraki kopyayı kaydetme")
        }
    }

    package func pause(from now: Date) -> ClipboardPause {
        switch self {
        case .fifteenMinutes: .lasting(.seconds(15 * 60), from: now)
        case .oneHour: .lasting(.seconds(60 * 60), from: now)
        case .nextCopy: .untilNextCopy
        }
    }
}
