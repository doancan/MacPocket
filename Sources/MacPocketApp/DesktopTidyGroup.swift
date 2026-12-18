import AppKit
import MacPocketCore
import MacPocketShared
import SwiftUI

/// Screenshot page → Masaüstü düzeni: the rule, what it would move now, and the last run with Undo.
struct DesktopTidyGroup: View {
    @ObservedObject var service: ScreenshotService
    @ObservedObject private var tidy = DesktopTidyService.shared
    @State private var confirming = false

    var body: some View {
        SettingsGroup(title: "Masaüstü düzeni") {
            SettingsRow(symbol: "sparkles.rectangle.stack.fill", color: .mint, title: "Eski çekimleri Masaüstü’nden kaldır") {
                Toggle("Eski çekimleri Masaüstü’nden kaldır", isOn: $service.settings.tidyDesktop).labelsHidden()
            }
            SettingsRow(symbol: "calendar", color: .orange, title: "Şundan eski olanlar") {
                Picker("Şundan eski olanlar", selection: $service.settings.tidyAgeDays) {
                    ForEach(DesktopTidy.ageChoices, id: \.self) { days in Text("\(days) gün").tag(days) }
                }
                .labelsHidden().fixedSize().pocketMenuPicker()
            }
            .disabled(!service.settings.tidyDesktop)
            SettingsRow(symbol: service.settings.tidyAction == .moveToTrash ? "trash.fill" : "folder.fill",
                        color: service.settings.tidyAction == .moveToTrash ? .gray : .blue, title: "Nereye",
                        detail: service.settings.tidyAction == .moveToFolder ? tidyFolderDetail : nil) {
                HStack(spacing: PocketSpacing.xs) {
                    Picker("Nereye", selection: $service.settings.tidyAction) {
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
            statusRow
        }
        .task(id: service.settings.tidyAgeDays) { await tidy.countDue() }
        .onChange(of: service.settings.tidyDesktop) { tidy.settingsChanged() }
        .onChange(of: service.settings.tidyAgeDays) { tidy.settingsChanged() }
        .onChange(of: service.settings.tidyAction) { tidy.settingsChanged() }
        .onChange(of: service.settings.tidyFolder) { tidy.settingsChanged() }
        .confirmationDialog(confirmationTitle, isPresented: $confirming) {
            Button("Şimdi Topla") { tidy.runNow() }
        } message: {
            Text("Yalnızca adı çekim tarihini taşıyan ya da macOS’un ekran görüntüsü olarak işaretlediği resim ve videolar taşınır. Geri Al hepsini yerine koyar.")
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
                    if let count = tidy.dueCount {
                        Text(count == 0 ? String(localized: "Masaüstünde taşınacak eski çekim yok.")
                                        : String(localized: "Masaüstünde \(count) eski çekim taşınmayı bekliyor."))
                    } else {
                        Text("Masaüstü okunuyor…")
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
