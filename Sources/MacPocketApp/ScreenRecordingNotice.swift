import AppKit
import MacPocketCore
import MacPocketScreenshot
import MacPocketUI
import SwiftUI

/// One short message about a recording, shown over whatever app the person is in.
struct RecordingNotice: Equatable {
    let text: String
    let symbol: String
    /// What the notice's button shows in Finder; without a file there is no button.
    let file: URL?

    static func failure(_ text: String, file: URL? = nil) -> RecordingNotice {
        RecordingNotice(text: text, symbol: "exclamationmark.triangle", file: file)
    }
}

/// What the person is told when a recording ends: `message` stays on the recorder page, `notice` is shown over
/// other apps. A problem the open page already shows is not repeated in a notice.
struct RecordingEndReport: Equatable {
    let message: String?
    let notice: RecordingNotice?

    /// `file` is what the person got, if anything; `notes` say what is unusual about it.
    init(outcome: RecordingOutcome, file: URL?, notes: [String], pageInFront: Bool) {
        let note = notes.isEmpty ? nil : notes.joined(separator: " ")
        switch outcome {
        case .failed(let reason):
            let text = ([String(localized: "Kayıt tamamlanamadı: \(reason)")] + notes).joined(separator: " ")
            message = text
            notice = pageInFront ? nil : .failure(text, file: file)
        case .saved:
            message = note
            notice = file.map { file in
                let saved = file.pathExtension == ScreenRecordingSettings.Output.gif.fileExtension
                    ? String(localized: "GIF kaydedildi: \(file.lastPathComponent)")
                    : String(localized: "Kayıt kaydedildi: \(file.lastPathComponent)")
                return RecordingNotice(text: pageInFront ? saved : note ?? saved, symbol: "record.circle", file: file)
            }
        case .missing:
            let text = String(localized: "Kayıt dosyası bulunamadı. Kayıt klasörünü kontrol et.")
            message = text
            notice = pageInFront ? nil : .failure(text)
        }
    }
}

/// The notice's button keeps it on screen longer; a screenshot taken meanwhile leaves it out.
extension PocketToast.Panel: ScreenshotChrome {}

/// Shows recording notices, and takes back the one still on screen.
@MainActor
struct RecordingNotifier {
    let show: (RecordingNotice) -> Void
    let dismiss: () -> Void

    static let toast: RecordingNotifier = {
        var shown: PocketToast.ID?
        return RecordingNotifier(
            show: { notice in
                shown = PocketToast.show(notice.text, symbol: notice.symbol, duration: noticeDuration, action: notice.file.map { file in
                    PocketToast.Action(title: String(localized: "Finder’da Göster")) { NSWorkspace.shared.activateFileViewerSelecting([file]) }
                })
                AccessibilityNotification.Announcement(notice.text).post()
            },
            dismiss: {
                if let toast = shown { PocketToast.dismiss(toast) }
                shown = nil
            })
    }()

    /// The reasons are full sentences: longer than the toast's usual time.
    private static let noticeDuration: Duration = .seconds(4)
}

/// The parts of macOS a recording's start and end touch; tests pass their own.
@MainActor
struct ScreenRecorderEdges {
    var notifier: RecordingNotifier
    /// Whether the screen may be recorded; asks for the permission when it isn't.
    var captureAccess: () -> Bool
    var pickTarget: (ScreenRecordingSettings.Scope) async throws -> RecordingTarget?
    var appIsActive: () -> Bool

    static let system = ScreenRecorderEdges(
        notifier: .toast,
        captureAccess: { CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() },
        pickTarget: { try await ScreenRecorderService.chooseTarget(for: $0) },
        appIsActive: { NSApp.isActive })
}
