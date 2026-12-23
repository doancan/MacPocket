import AppKit
import MacPocketCore
import MacPocketScreenshot
import MacPocketShared
import MacPocketUI
import SwiftUI

/// Screenshot page → Masaüstü düzeni: the rule, what it would move now, and the last run with Undo.
struct DesktopTidyGroup: View {
    /// The rows Settings search finds; each row below takes its label from its item.
    static let searchItems = [tidy, tidyAge, tidyPlace]
    private static let tidy = SettingsSearchItem("screenshot.tidy.enabled", section: "Masaüstü düzeni",
                                                 title: "Eski çekimleri Masaüstü’nden kaldır", keywords: "cleanup temizle tidy desktop")
    private static let tidyAge = SettingsSearchItem("screenshot.tidy.age", section: "Masaüstü düzeni", title: "Şundan eski olanlar",
                                                    keywords: "days gün")
    private static let tidyPlace = SettingsSearchItem("screenshot.tidy.place", section: "Masaüstü düzeni", title: "Nereye",
                                                      keywords: "trash folder çöp klasör")

    @ObservedObject var service: ScreenshotService
    @ObservedObject private var tidy = DesktopTidyService.shared
    @State private var confirming = false
    @State private var settingQuestion = DesktopTidySettingQuestion()

    var body: some View {
        SettingsGroup(title: "Masaüstü düzeni") {
            SettingsRow(symbol: "sparkles.rectangle.stack.fill", color: .mint, title: Self.tidy.titleKey) {
                Toggle(Self.tidy.title, isOn: $service.settings.tidyDesktop).labelsHidden()
            }
            .settingsSearchAnchor(Self.tidy)
            SettingsRow(symbol: "calendar", color: .orange, title: Self.tidyAge.titleKey) {
                Picker(Self.tidyAge.title, selection: $service.settings.tidyAgeDays) {
                    ForEach(DesktopTidy.ageChoices, id: \.self) { days in Text("\(days) gün").tag(days) }
                }
                .labelsHidden().fixedSize().pocketMenuPicker()
            }
            .disabled(!service.settings.tidyDesktop)
            .settingsSearchAnchor(Self.tidyAge)
            SettingsRow(symbol: service.settings.tidyAction == .moveToTrash ? "trash.fill" : "folder.fill",
                        color: service.settings.tidyAction == .moveToTrash ? .gray : .blue, title: Self.tidyPlace.titleKey,
                        detail: service.settings.tidyAction == .moveToFolder ? tidyFolderDetail : nil) {
                HStack(spacing: PocketSpacing.xs) {
                    Picker(Self.tidyPlace.title, selection: $service.settings.tidyAction) {
                        Text("Aylık klasörlere").tag(DesktopTidyAction.moveToFolder)
                        Text("Çöp Sepeti’ne").tag(DesktopTidyAction.moveToTrash)
                    }
                    .labelsHidden().fixedSize().pocketMenuPicker()
                    if service.settings.tidyAction == .moveToFolder {
                        Button("Değiştir…") { chooseFolder() }
                    }
                }
            }
            .disabled(!service.settings.tidyDesktop)
            .settingsSearchAnchor(Self.tidyPlace)
            statusRow
        }
        .task(id: service.settings.tidyAgeDays) { await tidy.countDue() }
        .onChange(of: service.settings.tidyDesktop) { old, new in
            tidy.settingsChanged()
            let age = service.settings.tidyAgeDays
            if DesktopTidy.changeCanMoveFiles(enabled: (old, new), ageDays: (age, age)) {
                askBeforeMoving { service.settings.tidyDesktop = false }
            }
        }
        .onChange(of: service.settings.tidyAgeDays) { old, new in
            tidy.settingsChanged()
            let enabled = service.settings.tidyDesktop
            if DesktopTidy.changeCanMoveFiles(enabled: (enabled, enabled), ageDays: (old, new)) {
                askBeforeMoving { service.settings.tidyAgeDays = old }
            }
        }
        .onChange(of: service.settings.tidyAction) { tidy.settingsChanged() }
        .onChange(of: service.settings.tidyFolder) { tidy.settingsChanged() }
        // Any way the dialog closes without "Şimdi Topla" (Vazgeç, esc, the window or panel closing) counts as Vazgeç.
        .onChange(of: confirming) { _, open in
            if !open { settingQuestion.dismiss() }
        }
        .onDisappear { settingQuestion.dismiss() }
        .confirmationDialog(confirmationTitle, isPresented: $confirming) {
            Button("Şimdi Topla") {
                settingQuestion.confirm()
                tidy.runNow()
            }
            Button("Vazgeç", role: .cancel) { settingQuestion.dismiss() }
        } message: {
            Text("Yalnızca adı çekim tarihini taşıyan ya da macOS’un ekran görüntüsü olarak işaretlediği resim ve videolar taşınır. Geri Al hepsini yerine koyar.")
        }
    }

    /// A change that makes captures due now (turning the rule on, a shorter age) asks before they move; the
    /// automatic run would otherwise move them unannounced. Cancelling puts the setting back.
    private func askBeforeMoving(undo: @escaping () -> Void) {
        Task {
            await tidy.countDue()
            guard (tidy.dueCount ?? 0) > 0 else { return }
            settingQuestion.ask(revert: undo)
            confirming = true
        }
    }

    private var tidyFolderDetail: String {
        DesktopTidyService.shared.folder.path.replacingOccurrences(of: NSHomeDirectory(), with: "~") + "/" + String(localized: "YYYY-AA")
    }

    private var confirmationTitle: String {
        let count = tidy.dueCount ?? 0
        return service.settings.tidyAction == .moveToTrash
            ? String(localized: "\(count) eski çekim Çöp Sepeti’ne taşınsın mı?")
            : String(localized: "\(count) eski çekim aylık klasörlere taşınsın mı?")
    }

    private var statusRow: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            if let message = tidy.message {
                HStack(alignment: .top) {
                    PocketMessage(message, tone: .warning)
                    Button { tidy.dismissMessage() } label: { Image(systemName: "xmark") }.buttonStyle(.borderless)
                        .accessibilityLabel("Mesajı kapat")
                }
            }
            HStack(spacing: PocketSpacing.s) {
                Group {
                    switch tidy.due {
                    case .off:
                        Text("Açınca Masaüstü’ndeki eski çekimler sayılır.")
                    case .counting:
                        Text("Masaüstü okunuyor…")
                    case .counted(let count):
                        Text(count == 0 ? String(localized: "Masaüstünde taşınacak eski çekim yok.")
                                        : String(localized: "Masaüstünde \(count) eski çekim taşınmayı bekliyor."))
                    case .unreadable(let reason):
                        Label(String(localized: "Masaüstü okunamadı: \(reason)"), systemImage: "exclamationmark.triangle")
                            .foregroundStyle(PocketTone.warning.readableTextColor)
                    }
                }
                .font(.callout).foregroundStyle(.secondary)
                Spacer(minLength: PocketSpacing.s)
                if tidy.running { ProgressView().controlSize(.small) }
                Button("Şimdi Topla…") { confirming = true }
                    .disabled(tidy.running || (tidy.dueCount ?? 0) == 0)
            }
            if let lastRun = tidy.lastRun {
                HStack(spacing: PocketSpacing.s) {
                    Text(String(localized: "Son toplama: \(lastRun.date.formatted(.relative(presentation: .named).locale(pocketLocale)))")
                         + " · " + String(localized: "\(lastRun.moves.count) dosya"))
                        .font(.callout).foregroundStyle(.secondary)
                    Spacer(minLength: PocketSpacing.s)
                    Button(String(localized: "Toast.undo", defaultValue: "Geri Al")) { tidy.undo() }.disabled(tidy.running)
                }
            }
        }
        .padding(.horizontal, PocketSpacing.m)
        .padding(.vertical, PocketSpacing.s)
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = DesktopTidyService.shared.folder
        guard panel.runModal() == .OK, let url = panel.url else { return }
        service.settings.tidyFolder = url.path
    }
}

/// A settings change that would move files right away waits for an answer. Only "Şimdi Topla" keeps the change;
/// every other way the question ends puts the setting back, so the hourly run never moves files nobody agreed to.
@MainActor struct DesktopTidySettingQuestion {
    private var revert: (() -> Void)?

    var isAsking: Bool { revert != nil }

    mutating func ask(revert: @escaping () -> Void) { self.revert = revert }

    mutating func confirm() { revert = nil }

    mutating func dismiss() {
        let pending = revert
        revert = nil
        pending?()
    }
}
