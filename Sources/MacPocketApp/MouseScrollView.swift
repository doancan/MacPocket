import AppKit
import MacPocketCore
import MacPocketUI
import SwiftUI

/// Tab content of Fare → Kaydırma: the app profiles, the scroll direction of each device, then the wheel's own
/// settings. While an app is selected every setting shows what acts there, and the app's own ones can go back to the
/// general setting. The page supplies the heading, the scroll view and the module, permission and device states.
struct MouseScrollView: View {
    /// The rows Settings search finds; each row below takes its label from its item.
    static let searchItems = [
        enabled, verticalSpeed, horizontalSpeed, reversesHorizontal, linear, lines, smooth, smoothDuration, optionKey, shiftKey
    ] + ScrollDirectionCard.searchItems
    private static let enabled = SettingsSearchItem("mouse.scroll.enabled", section: "", title: "Kaydırma ayarlarını kullan",
                                                    keywords: "scroll wheel tekerlek")
    private static let verticalSpeed = SettingsSearchItem("mouse.scroll.vertical", section: "Hız", title: "Dikey hız",
                                                          keywords: "scroll speed")
    private static let horizontalSpeed = SettingsSearchItem("mouse.scroll.horizontal", section: "Hız", title: "Yatay hız",
                                                            keywords: "scroll speed")
    private static let reversesHorizontal = SettingsSearchItem("mouse.scroll.reverseHorizontal", section: "Hız",
                                                               title: "Yatay kaydırmayı ters çevir", keywords: "reverse horizontal")
    private static let linear = SettingsSearchItem("mouse.scroll.linear", section: "Hız",
                                                   title: "Doğrusal kaydırma (hızlı çevirince hızlanmasın)", keywords: "acceleration ivme")
    private static let lines = SettingsSearchItem("mouse.scroll.lines", section: "Hız", title: "Çentik başına satır",
                                                  keywords: "lines per notch")
    private static let smooth = SettingsSearchItem("mouse.scroll.smooth", section: "Hız", title: "Yumuşak kaydırma",
                                                   keywords: "smooth scrolling")
    private static let smoothDuration = SettingsSearchItem("mouse.scroll.smoothDuration", section: "Hız", title: "Kayma süresi",
                                                           keywords: "smooth duration")
    private static let optionKey = SettingsSearchItem("mouse.scroll.option", section: "Değiştirici tuşlar", title: "⌥ basılıyken",
                                                      keywords: "option alt fast scroll hızlı")
    private static let shiftKey = SettingsSearchItem("mouse.scroll.shift", section: "Değiştirici tuşlar",
                                                     title: "⇧ basılıyken yatay kaydır", keywords: "shift horizontal")

    @ObservedObject private var service: MouseScrollService
    /// Both tabs' settings: an app may leave the list through the other tab's part, such as by an import.
    @ObservedObject private var profiles: MouseAppProfiles
    @Binding private var application: String?
    @Environment(\.undoManager) private var undoManager
    private static let labelWidth: CGFloat = 110

    init(profiles: MouseAppProfiles = .shared, application: Binding<String?> = .constant(nil)) {
        self.profiles = profiles
        service = profiles.scrolling
        _application = application
    }

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.l) {
            // Its switches hold back the scroll direction too, so it stays editable with the wheel settings off.
            AppProfilesCard(owner: profiles, settings: \.forScrolling, undo: SettingsUndo.mouseScrolling, text: .mouseScrolling,
                            application: $application)
            ScrollDirectionCard(application: application)
            // One switch for all apps: beside an app's settings it is shown only when they need it.
            if application == nil || !service.settings.enabled {
                PocketFeatureSwitchCard(title: Self.enabled.titleKey,
                                        detail: "Farenin tekerleğini trackpad’den bağımsız ayarla. Trackpad ve Magic Mouse etkilenmez.",
                                        isOn: $service.settings.enabled)
                    .settingsSearchAnchor(Self.enabled)
            }
            Group {
                speed
                modifiers
            }
            .disabled(!service.settings.enabled)
        }
        .onChange(of: service.settings) { SettingsUndo.mouseScrolling.settingsChanged(profiles, undoManager: undoManager) }
        .onChange(of: profiles.forScrolling.listedApplications) { _, listed in
            // An undo or an import may remove the app being edited; its rows would otherwise bring the profile back.
            if let application, !listed.contains(application) { self.application = nil }
        }
        .onDisappear { SettingsUndo.mouseScrolling.pageLeft(profiles, undoManager: undoManager) }
    }

    /// What acts in the selected app, for what depends on another setting.
    private var shown: MouseScrollSettings { service.settings.effective(in: application) }

    private func setting<Value, Content: View>(_ name: LocalizedStringKey, _ general: WritableKeyPath<MouseScrollSettings, Value>,
                                               _ own: WritableKeyPath<MouseScrollOverrides, Value?>, describe: @escaping (Value) -> String,
                                               @ViewBuilder content: @escaping (Binding<Value>) -> Content) -> some View {
        ScrollSettingRow(service: service, application: application, general: general, own: own, name: name, describe: describe, content: content)
    }

    private func toggle(_ name: LocalizedStringKey, _ general: WritableKeyPath<MouseScrollSettings, Bool>,
                        _ own: WritableKeyPath<MouseScrollOverrides, Bool?>) -> some View {
        setting(name, general, own, describe: { $0 ? String(localized: "Açık") : String(localized: "Kapalı") }) { Toggle(name, isOn: $0) }
    }

    private func header(_ title: LocalizedStringKey, icon: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: PocketSpacing.s) {
            PocketSectionHeader(title, icon: icon)
            Spacer(minLength: PocketSpacing.s)
            EditedProfileLabel(application: application)
        }
    }

    private var speed: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            header("Hız", icon: "speedometer")
            speedRow(Self.verticalSpeed.titleKey, \.verticalSpeed, \.verticalSpeed)
                .settingsSearchAnchor(Self.verticalSpeed)
            speedRow(Self.horizontalSpeed.titleKey, \.horizontalSpeed, \.horizontalSpeed)
                .settingsSearchAnchor(Self.horizontalSpeed)
            toggle(Self.reversesHorizontal.titleKey, \.reverseHorizontal, \.reverseHorizontal)
                .settingsSearchAnchor(Self.reversesHorizontal)
            Divider()
            toggle(Self.linear.titleKey, \.linear, \.linear)
                .settingsSearchAnchor(Self.linear)
            setting(Self.lines.titleKey, \.linesPerNotch, \.linesPerNotch, describe: { $0.formatted(.number.locale(pocketLocale)) }) { lines in
                Stepper(value: lines, in: MouseScrollSettings.linesRange) {
                    Text("Çentik başına \(lines.wrappedValue) satır")
                }
                .disabled(!shown.linear)
            }
            .settingsSearchAnchor(Self.lines)
            Divider()
            toggle(Self.smooth.titleKey, \.smooth, \.smooth)
                .settingsSearchAnchor(Self.smooth)
            setting(Self.smoothDuration.titleKey, \.smoothDurationMilliseconds, \.smoothDurationMilliseconds, describe: { String(localized: "\($0) ms") }) { duration in
                HStack {
                    Text(Self.smoothDuration.title).frame(width: Self.labelWidth, alignment: .leading)
                    Slider(value: Binding(get: { Double(duration.wrappedValue) }, set: { duration.wrappedValue = Int($0) }),
                           in: Double(MouseScrollSettings.durationRange.lowerBound)...Double(MouseScrollSettings.durationRange.upperBound), step: 20) {
                        Text(Self.smoothDuration.title)
                    }
                    .labelsHidden().frame(maxWidth: 240)
                    .accessibilityValue(Text("\(duration.wrappedValue) ms"))
                    Text("\(duration.wrappedValue) ms").monospacedDigit().foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
                .disabled(!shown.smooth)
            }
            .settingsSearchAnchor(Self.smoothDuration)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .pocketCard()
    }

    private static func factor(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...2)).locale(pocketLocale))
    }

    private func speedRow(_ title: LocalizedStringKey, _ general: WritableKeyPath<MouseScrollSettings, Double>,
                          _ own: WritableKeyPath<MouseScrollOverrides, Double?>) -> some View {
        setting(title, general, own, describe: { "×" + Self.factor($0) }) { value in
            HStack {
                Text(title).frame(width: Self.labelWidth, alignment: .leading)
                Slider(value: value, in: MouseScrollSettings.speedRange, step: 0.25) { Text(title) }
                    .labelsHidden().frame(maxWidth: 240)
                    .accessibilityValue(Text("\(Self.factor(value.wrappedValue)) kat"))
                Text(verbatim: "×" + Self.factor(value.wrappedValue)).monospacedDigit().foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
        }
    }

    private static func title(ofMultiplier multiplier: Int) -> String {
        multiplier == 1 ? String(localized: "Değiştirme") : String(localized: "Hızlı kaydır ×\(multiplier)")
    }

    private var modifiers: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            header("Değiştirici tuşlar", icon: "option")
            setting(Self.optionKey.titleKey, \.optionMultiplier, \.optionMultiplier, describe: Self.title(ofMultiplier:)) { selection in
                HStack {
                    Text(Self.optionKey.title)
                    Spacer(minLength: PocketSpacing.m)
                    Picker(Self.optionKey.title, selection: selection) {
                        ForEach(MouseScrollSettings.optionMultipliers, id: \.self) { Text(verbatim: Self.title(ofMultiplier: $0)) }
                    }
                    .labelsHidden().fixedSize()
                    .pocketMenuPicker()
                }
            }
            .settingsSearchAnchor(Self.optionKey)
            toggle(Self.shiftKey.titleKey, \.shiftScrollsHorizontally, \.shiftScrollsHorizontally)
                .settingsSearchAnchor(Self.shiftKey)
            Text("⇧ ile yatay kaydırma, bunu kendi yapan uygulamalarda iki kez uygulanmaz.")
                .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .pocketCard()
    }
}

/// One scroll setting for all apps, or for one: there it shows what acts, a change makes it the app's own, and an own
/// value says so beside the button that returns it to the general setting.
struct ScrollSettingRow<Value, Content: View>: View {
    @ObservedObject var service: MouseScrollService
    let application: String?
    let general: WritableKeyPath<MouseScrollSettings, Value>
    let own: WritableKeyPath<MouseScrollOverrides, Value?>
    let name: LocalizedStringKey
    let describe: (Value) -> String
    @ViewBuilder let content: (Binding<Value>) -> Content

    private var ownValue: Value? { application.flatMap { service.settings.profiles[$0]?[keyPath: own] } }

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.xs) {
            content(Binding(get: { ownValue ?? service.settings[keyPath: general] }, set: { value in
                if let application {
                    if !service.settings.setOwn(value, for: own, in: application) {
                        PocketToast.show(AppProfilesCardText<MouseProfileSettings>.profileLimit, symbol: "exclamationmark.triangle", over: NSApp.keyWindow)
                    }
                } else {
                    service.settings[keyPath: general] = value
                }
            }))
            if let application, ownValue != nil {
                HStack(spacing: PocketSpacing.s) {
                    Label("Bu uygulamaya özel · genel ayar: \(describe(service.settings[keyPath: general]))", systemImage: "pencil")
                        .font(.caption).foregroundStyle(.secondary)
                    Button("Genel Ayara Dön") { service.settings.profiles[application]?[keyPath: own] = nil }
                        .buttonStyle(.link).font(.caption)
                        .accessibilityLabel(Text("\(Text(name)): Genel Ayara Dön"))
                }
            }
        }
    }
}
