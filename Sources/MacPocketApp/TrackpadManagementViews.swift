import AppKit
import MacPocketCore
import MacPocketUI
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Pause

/// Shown while every gesture is paused: what is paused, until when, and the way back. Hidden while the main switch
/// is off: nothing runs then anyway, and "Sürdür" would not bring anything back.
struct TrackpadPauseBanner: View {
    @ObservedObject var service: TrackpadGestureService

    var body: some View {
        if let pause = service.pause, service.settings.enabled {
            HStack(alignment: .center, spacing: PocketSpacing.m) {
                Image(systemName: "pause.circle.fill").font(.title3).foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                    Text("Trackpad hareketleri duraklatıldı").font(.headline)
                    detail(pause).font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer(minLength: PocketSpacing.s)
                Button("Sürdür") { service.resume() }
                    .accessibilityIdentifier("trackpad.resume")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .pocketCard()
            .accessibilityElement(children: .contain)
        }
    }

    /// The remaining minutes change once a minute; the end time is fixed, so nothing redraws every second. The
    /// schedule's first date is the start of the current minute, already past, so the count reads the clock itself.
    @ViewBuilder private func detail(_ pause: TrackpadGesturePause) -> some View {
        if let end = pause.end {
            TimelineView(.everyMinute) { context in
                let remaining = TrackpadGesturePause.remainingText(until: end, now: max(context.date, .now))
                Text("Kalan süre: \(remaining) · Bitiş: \(end.dayAndTime(date: .omitted, time: .shortened))")
            }
        } else {
            Text("Sen sürdürene dek hiçbir hareket çalışmaz.")
        }
    }
}

// MARK: - General

/// Options that concern every gesture, and the tool as a whole: haptics, pausing, the recommended set, reset,
/// import and export. Lives outside the part the main switch dims: the recommended set turns the switch on, and
/// a reset or an import does not need it.
struct TrackpadGeneralCard: View {
    /// The rows Settings search finds; each row below takes its label from its item.
    static let searchItems = [haptic]
    private static let haptic = SettingsSearchItem("trackpad.haptic", section: "Genel", title: "Dokunsal geri bildirim",
                                                   keywords: "haptic feedback")

    @ObservedObject var service: TrackpadGestureService
    @Environment(\.undoManager) private var undoManager
    @State private var confirmingReset = false
    @State private var importError: TrackpadGestureImportError?
    @State private var exportError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            PocketSectionHeader("Genel", icon: "slider.horizontal.3")
            Toggle(isOn: $service.settings.hapticFeedback) {
                VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                    Text(Self.haptic.title).foregroundStyle(service.settings.enabled ? .primary : .secondary)
                    Text("Döndürme, kıstırma ve kaydırma eylemini çalıştırınca trackpad hafifçe tıklar.")
                        .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .pocketSwitchRow()
            .disabled(!service.settings.enabled)
            .accessibilityLabel(Text(Self.haptic.title))
            .accessibilityHint(Text("Döndürme, kıstırma ve kaydırma eylemini çalıştırınca trackpad hafifçe tıklar."))
            .settingsSearchAnchor(Self.haptic)
            Divider()
            ViewThatFits(in: .horizontal) {
                HStack(spacing: PocketSpacing.s) {
                    pauseMenu
                    recommendedButton
                    Spacer(minLength: PocketSpacing.s)
                    moreMenu
                }
                VStack(alignment: .leading, spacing: PocketSpacing.s) {
                    HStack(spacing: PocketSpacing.s) { pauseMenu; recommendedButton }
                    moreMenu
                }
            }
            Text("Önerilen ayarlar: üç parmakla dokunma orta tıklar, döndürme sekme değiştirir, parmakları birleştirmek sekmeyi kapatır, ayırmak kapatılanı geri açar ya da yeni sekme açar, dört parmak kenar çubuklarını açar.")
                .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .pocketCard()
        .alert(Text("Trackpad ayarları varsayılanlara dönsün mü?"), isPresented: $confirmingReset) {
            Button("Varsayılanlara Dön", role: .destructive) { reset() }
            Button("Vazgeç", role: .cancel) {}
        } message: {
            // The defaults have the main switch off, so a reset turns gestures off too; said only when they are on.
            if service.settings.enabled {
                Text("Tüm hareket atamaları, uygulama profilleri ve kapalı uygulamalar silinir; Trackpad hareketleri de kapanır. Düzen › Geri Al ile geri alabilirsin.")
            } else {
                Text("Tüm hareket atamaları, uygulama profilleri ve kapalı uygulamalar silinir. Düzen › Geri Al ile geri alabilirsin.")
            }
        }
        .alert(Text("Ayarlar içe aktarılamadı"), isPresented: Binding(get: { importError != nil }, set: { if !$0 { importError = nil } })) {
            Button("Tamam") {}.keyboardShortcut(.defaultAction)
        } message: {
            Text(verbatim: importError?.localizedMessage ?? "")
        }
        .alert(Text("Ayarlar dışa aktarılamadı"), isPresented: Binding(get: { exportError != nil }, set: { if !$0 { exportError = nil } })) {
            Button("Tamam") {}.keyboardShortcut(.defaultAction)
        } message: {
            Text(verbatim: exportError ?? "")
        }
    }

    private var pauseMenu: some View {
        Menu {
            ForEach(TrackpadGesturePauseDuration.allCases) { duration in
                Button(duration.localizedTitle) { service.pause(for: duration) }
            }
        } label: {
            Label("Duraklat", systemImage: "pause")
        }
        .fixedSize()
        .disabled(!service.settings.enabled || service.pause != nil)
        .help(Text("Tüm trackpad hareketlerini bir süre kapatır."))
        .accessibilityIdentifier("trackpad.pause")
    }

    private var recommendedButton: some View {
        Button("Önerilen Ayarlar") {
            var settings = service.settings
            settings.applyRecommended(systemSpacesSwipe: service.systemSpacesSwipeIsOn)
            let changed = SettingsUndo.trackpad.replace(service, with: settings, actionName: String(localized: "Önerilen Ayarlar"), undoManager: undoManager)
            showUndoable(String(localized: "Önerilen ayarlar uygulandı."), symbol: "checkmark.circle", actionName: String(localized: "Önerilen Ayarlar"),
                         changed: changed, over: NSApp.keyWindow)
        }
        .fixedSize()
        .accessibilityIdentifier("trackpad.recommended")
    }

    private var moreMenu: some View {
        Menu {
            Button("Dışa Aktar…") { exportSettings() }
            Button("İçe Aktar…") { importSettings() }
            Divider()
            Button("Varsayılanlara Dön…", role: .destructive) { confirmingReset = true }
        } label: {
            Label("Diğer", systemImage: "ellipsis.circle")
        }
        .fixedSize()
        .accessibilityIdentifier("trackpad.manage")
    }

    /// Over the settings window, with an Undo that takes back only this step; none when the step changed nothing
    /// and added no step. After any other change the history has ended or holds something else, and the button
    /// does nothing.
    private func showUndoable(_ text: String, symbol: String, actionName: String, changed: Bool, over window: NSWindow?) {
        guard changed else {
            PocketToast.show(text, symbol: symbol, over: window)
            return
        }
        let undoManager = undoManager
        let undo = PocketToast.Action(title: String(localized: "Toast.undo", defaultValue: "Geri Al")) {
            guard let undoManager, undoManager.canUndo, undoManager.undoActionName == actionName else { return }
            undoManager.undo()
        }
        PocketToast.show(text, symbol: symbol, over: window, action: undo)
    }

    private func reset() {
        SettingsUndo.trackpad.replace(service, with: TrackpadGestureSettings(), actionName: String(localized: "Varsayılanlara Dön"), undoManager: undoManager)
    }

    private func exportSettings() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = String(localized: "MacPocket Trackpad Ayarları") + "." + TrackpadGestureSettingsDocument.fileExtension
        let window = NSApp.keyWindow
        Task {
            guard await panel.present(attachedTo: window) == .OK, let url = panel.url else { return }
            do {
                try TrackpadGestureSettingsDocument.encode(service.settings).write(to: url, options: .atomic)
            } catch {
                exportError = error.localizedDescription
            }
        }
    }

    private func importSettings() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        let window = NSApp.keyWindow
        Task {
            guard await panel.present(attachedTo: window) == .OK, let url = panel.url else { return }
            importFile(at: url, window: window)
        }
    }

    /// `window` is the one the panel was attached to: once the sheet closes, the key window may still be the panel.
    private func importFile(at url: URL, window: NSWindow?) {
        do {
            let settings = try TrackpadSettingsFile.read(url)
            let changed = SettingsUndo.trackpad.replace(service, with: settings, actionName: String(localized: "İçe Aktar"), undoManager: undoManager)
            showUndoable(String(localized: "Trackpad ayarları içe aktarıldı."), symbol: "square.and.arrow.down", actionName: String(localized: "İçe Aktar"),
                         changed: changed, over: window)
        } catch {
            importError = error
        }
    }
}

/// Reads an exported file without loading more than the limit allows.
enum TrackpadSettingsFile {
    static func read(_ url: URL) throws(TrackpadGestureImportError) -> TrackpadGestureSettings {
        let data: Data
        do {
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            // One byte past the limit is enough to know the file is too large.
            data = try handle.read(upToCount: TrackpadGestureSettingsDocument.maximumBytes + 1) ?? Data()
        } catch {
            throw .unreadable
        }
        return try TrackpadGestureSettingsDocument.decode(data)
    }
}
