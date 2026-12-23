import MacPocketCore
import MacPocketUI
import SwiftUI

extension MenuBarControlSymbol {
    var title: LocalizedStringKey {
        switch self {
        case .eye: "Göz"
        case .ellipsis: "Üç nokta"
        case .chevron: "Ok"
        case .dot: "Nokta"
        }
    }
}

extension MenuBarRehideDelay {
    var title: LocalizedStringKey {
        switch self {
        case .never: "Hiçbir zaman"
        case .five: "5 sn"
        case .ten: "10 sn"
        case .thirty: "30 sn"
        case .minute: "1 dk"
        }
    }
}

/// The Ayarlar tab: the control status item, how hidden icons are shown again, and the limits.
struct MenuBarOrganizerSettingsForm: View {
    /// The rows Settings search finds; each row below takes its label from its item.
    static let searchItems = [showsControl, controlSymbol, hiddenCount, shortcut, rehide]
    private static let showsControl = SettingsSearchItem("menuBarOrganizer.control", section: "Gizli simgeler düğmesi",
                                                         title: "Menü çubuğunda düğmeyi göster", keywords: "button")
    private static let controlSymbol = SettingsSearchItem("menuBarOrganizer.symbol", section: "Gizli simgeler düğmesi", title: "Simge",
                                                          keywords: "icon")
    private static let hiddenCount = SettingsSearchItem("menuBarOrganizer.count", section: "Gizli simgeler düğmesi",
                                                        title: "Gizli simge sayısını göster", keywords: "badge rozet")
    private static let shortcut = SettingsSearchItem("menuBarOrganizer.shortcut", section: "Gösterme ve yeniden gizleme",
                                                     title: "Gizli simgeleri göster/gizle", keywords: "shortcut hotkey kısayol")
    private static let rehide = SettingsSearchItem("menuBarOrganizer.rehide", section: "Gösterme ve yeniden gizleme",
                                                   title: "Kendiliğinden yeniden gizle", keywords: "auto hide delay süre")

    @ObservedObject var service: MenuBarOrganizerService

    private func binding<Value>(_ keyPath: WritableKeyPath<MenuBarOrganizerSettings, Value>) -> Binding<Value> {
        Binding(get: { service.settings[keyPath: keyPath] }, set: { value in service.update { $0[keyPath: keyPath] = value } })
    }

    var body: some View {
        Form {
            Section {
                Toggle(Self.showsControl.title, isOn: binding(\.showsControl))
                    .settingsSearchAnchor(Self.showsControl)
                Picker(Self.controlSymbol.title, selection: binding(\.controlSymbol)) {
                    ForEach(MenuBarControlSymbol.allCases, id: \.self) { symbol in
                        Label {
                            Text(symbol.title)
                        } icon: {
                            Image(systemName: symbol.symbolName(collapsed: true))
                        }
                        .tag(symbol)
                    }
                }
                .pocketMenuPicker()
                .disabled(!service.settings.showsControl)
                .settingsSearchAnchor(Self.controlSymbol)
                Toggle(Self.hiddenCount.title, isOn: binding(\.showsHiddenCount))
                    .disabled(!service.settings.showsControl)
                    .settingsSearchAnchor(Self.hiddenCount)
            } header: {
                Text("Gizli simgeler düğmesi")
            } footer: {
                Text("Tıklayınca gizli simgeleri gösterir ya da gizler; sağ tıklayınca bütün simgeleri listeler. Yerini ⌘ ile sürükleyerek değiştirebilirsin.")
                    .foregroundStyle(.secondary)
            }

            Section {
                LabeledContent(Self.shortcut.title) {
                    KeyComboRecorder(combo: binding(\.shortcut), allowsClearing: true, recording: { service.recordingShortcut = $0 })
                }
                .settingsSearchAnchor(Self.shortcut)
                if service.shortcutFailed, let shortcut = service.settings.shortcut {
                    PocketMessage("\(KeyComboPresentation.displayName(shortcut)) kaydedilemedi; başka bir uygulama kullanıyor olabilir.", tone: .warning)
                }
                Picker(Self.rehide.title, selection: binding(\.rehideDelay)) {
                    ForEach(MenuBarRehideDelay.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pocketMenuPicker()
                .settingsSearchAnchor(Self.rehide)
                if !service.settings.showsControl, service.settings.shortcut == nil, service.settings.rehideDelay == .never {
                    PocketMessage("Gizli simgeleri göstermenin tek yolu bu sayfa olacak. Bir kısayol ata.", tone: .warning)
                }
            } header: {
                Text("Gösterme ve yeniden gizleme")
            } footer: {
                if !service.settings.showsControl {
                    Text("Düğme kapalıyken gizli simgeler kısayolla, MacPocket menüsündeki listeden ya da bu sayfadan geçici olarak gösterilir.")
                        .foregroundStyle(.secondary)
                }
            }

            Section {
            } header: {
                Text("Sınırlamalar")
            } footer: {
                Text("Gizleme uygulama bazındadır. Apple sistem simgeleri ve MacPocket gizlenemez. Düzenleyiciyi kapatmak bütün simgeleri yeniden gösterir.")
                    .foregroundStyle(.secondary)
            }
        }
        .pocketFormPage()
        .scrollContentBackground(.hidden)
    }
}
