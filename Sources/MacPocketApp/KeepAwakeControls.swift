import MacPocketCore
import MacPocketUI
import SwiftUI

/// The keep-awake durations. The Power page and the menu bar panel offer exactly these, so a session started
/// on one surface reads the same on the other.
struct AwakeDurationChoice: Identifiable, Equatable, Sendable {
    /// Nil keeps the Mac awake until stopped.
    let seconds: Double?

    var id: String { seconds.map { String(Int($0)) } ?? "indefinite" }

    var title: LocalizedStringKey {
        switch seconds {
        case 900: "15 dk"
        case 1800: "30 dk"
        case 3600: "1 sa"
        case 7200: "2 sa"
        case 14400: "4 sa"
        case 28800: "8 sa"
        default: "Süresiz"
        }
    }

    static let all: [AwakeDurationChoice] = [900, 1800, 3600, 7200, 14400, 28800].map { AwakeDurationChoice(seconds: $0) }
        + [AwakeDurationChoice(seconds: nil)]
}

/// "+15 dk" and "+1 sa" for a running timed session: the end moves later without a stop and start. Nothing for a
/// session until stopped. The Power page, Overview and the menu bar panel offer the same two.
struct AwakeExtendButtons: View {
    var model: PocketModel
    /// Stretches each button to an equal share of the row (Overview's tile).
    var fill = false

    static let extensions: [(title: LocalizedStringKey, label: LocalizedStringKey, seconds: Double)] = [
        ("+15 dk", "15 dakika uzat", 900),
        ("+1 sa", "1 saat uzat", 3_600),
    ]

    var body: some View {
        if model.awakeSession?.active == true, model.awakeSession?.endsAt != nil {
            ForEach(Self.extensions, id: \.seconds) { item in
                Button { Task { await model.extendAwake(by: item.seconds) } } label: {
                    Text(item.title).monospacedDigit().frame(maxWidth: fill ? .infinity : nil)
                }
                .accessibilityLabel(Text(item.label))
                .help(Text(item.label))
            }
        }
    }
}

/// One pop-up of durations (and "until a time") with a Start button: the same choice on the Power page and in
/// the menu bar. The pop-up remembers the last choice.
struct AwakeDurationButtons: View {
    var model: PocketModel
    var controlSize: ControlSize = .regular
    /// true: the pop-up on the leading edge and Start on the trailing one (the menu bar panel); false: Start right
    /// after the pop-up, for a row that puts both on its trailing side (the Power page).
    var spread = true
    /// The chosen entry: an `AwakeDurationChoice.id`, or `untilID`.
    @AppStorage("MacPocket.power.awakeChoice") private var choiceID = "1800"
    /// Minutes after midnight for "until"; 18:00 until the user picks another time.
    @AppStorage("MacPocket.power.awakeUntilMinute") private var minuteOfDay = 18 * 60
    @State private var starting = false
    static let untilID = "until"

    private var time: Binding<Date> {
        Binding(get: {
            AwakeUntil.date(forMinuteOfDay: minuteOfDay, now: Date())
        }, set: { date in
            let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
            minuteOfDay = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        })
    }

    var body: some View {
        HStack(spacing: PocketSpacing.s) {
            Picker("Süre", selection: $choiceID) {
                ForEach(AwakeDurationChoice.all) { choice in Text(choice.title).tag(choice.id) }
                Divider()
                Text("Şu saate kadar…").tag(Self.untilID)
            }
            .labelsHidden().pocketMenuPicker().fixedSize()
            .accessibilityLabel("Süre")
            if choiceID == Self.untilID {
                DatePicker("Şu saate kadar", selection: time, displayedComponents: .hourAndMinute)
                    .labelsHidden().datePickerStyle(.field).fixedSize()
                    .environment(\.locale, AppLocale.twentyFourHour)
            }
            if spread { Spacer(minLength: PocketSpacing.xs) }
            Button("Başlat", action: start)
                .buttonStyle(.pocketPrimary)
                .disabled(starting)
                .accessibilityLabel("Uyanık tutmayı başlat")
        }
        .controlSize(controlSize)
    }

    /// The pop-up's seconds; nil until stopped.
    private var seconds: Double? {
        if choiceID == Self.untilID { return AwakeUntil.seconds(untilMinuteOfDay: minuteOfDay, now: Date()) }
        return (AwakeDurationChoice.all.first { $0.id == choiceID } ?? AwakeDurationChoice(seconds: 1800)).seconds
    }

    private func start() {
        guard !starting else { return }
        starting = true
        let seconds = seconds
        Task { await model.startAwake(duration: seconds); starting = false }
    }
}

/// Battery protection: the charge at which a running session ends on battery power.
struct AwakeBatteryGuardPicker: View {
    /// The rows Settings search finds; each row below takes its label from its item.
    static let searchItems = [item]
    static let item = SettingsSearchItem("power.awake.battery", section: "Uyanık tut", title: "Pil koruması",
                                                 keywords: "battery protection şarj")

    @AppStorage(AwakeBatteryGuard.key) private var floor = 0

    var body: some View {
        Picker(Self.item.title, selection: $floor) {
            Text("Kapalı").tag(0)
            ForEach(AwakeBatteryGuard.choices.filter { $0 > 0 }, id: \.self) { value in Text("%\(value) altında durdur").tag(value) }
        }
        .pocketMenuPicker()
        .help("Pille çalışırken şarj bu seviyeye inince uyanık tutma kendiliğinden biter.")
        .settingsSearchAnchor(Self.item)
    }
}

/// Opt-in: start the manual session again at the next launch if it was running when MacPocket quit.
struct AwakeResumeToggle: View {
    /// The rows Settings search finds; each row below takes its label from its item.
    static let searchItems = [item]
    private static let item = SettingsSearchItem("power.awake.resume", section: "Uyanık tut", title: "Yeniden başlatınca son durumu sürdür",
                                                 keywords: "restart resume keep awake")

    @AppStorage(AwakeResume.enabledKey) private var enabled = false

    var body: some View {
        Toggle(isOn: $enabled) {
            VStack(alignment: .leading, spacing: 1) {
                Text(Self.item.title)
                Text("Uyanık tutma açıkken MacPocket kapanır ya da Mac yeniden başlarsa, süre dolmadıysa aynı ayarlarla geri açılır.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .pocketSwitchRow()
        .settingsSearchAnchor(Self.item)
    }
}

/// What the display does while the Mac is kept awake: stays on, turns off after some idle minutes, or follows
/// macOS. It shows what the running session really does and changes that session in place; with no session it is
/// the choice for the next one. The Power page and the menu bar panel share it.
struct AwakeDisplayPicker: View {
    /// The rows Settings search finds; each row below takes its label from its item.
    static let searchItems = [item]
    private static let item = SettingsSearchItem("power.awake.display", section: "Uyanık tut", title: "Uyanıkken ekran",
                                                 keywords: "display sleep keep awake ekran kapansın")

    var model: PocketModel
    /// The Power page explains the choice under the row; the menu bar panel has no room for it.
    var explained = true
    @AppStorage(PocketModel.awakeDisplayKey) private var preferred = PocketModel.awakeDisplayDefault
    @AppStorage(IdleDisplayOffSettings.key) private var storedIdleOff = Data()

    private var idleOff: IdleDisplayOffSettings {
        IdleDisplayOffSettings.decodeKeepingStoredValues(from: storedIdleOff) ?? IdleDisplayOffSettings()
    }

    var body: some View {
        let session = model.awakeSession?.active == true ? model.awakeSession : nil
        let choice = AwakeDisplayChoice(keepsDisplayOn: session?.keepDisplayAwake ?? preferred, idleOff: idleOff)
        VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
            // The panel is narrow: a short label that never wraps and a small pop-up, like its other controls.
            StudioRow(title: explained ? Self.item.titleKey : "Ekran") {
                Picker(Self.item.title, selection: Binding(get: { choice }, set: choose)) {
                    ForEach(AwakeDisplayChoice.all, id: \.self) { Text($0.title).tag($0) }
                }
                .labelsHidden().pocketMenuPicker().fixedSize()
                .controlSize(explained ? .regular : .small)
            }
            if explained {
                Text(choice.explanation)
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .settingsSearchAnchor(Self.item)
    }

    private func choose(_ choice: AwakeDisplayChoice) {
        choice.idleOff(updating: idleOff).save(to: .standard)
        Task { await model.setAwakeDisplay(choice.keepsDisplayOn) }
    }
}

extension AwakeDisplayChoice {
    var title: LocalizedStringKey {
        switch self {
        case .staysOn: "Açık kalsın"
        case .turnsOffWhenIdle(let minutes): "\(minutes) dk boşta kalınca kapansın"
        case .followsSystem: "macOS ayarına uysun"
        }
    }

    var explanation: LocalizedStringKey {
        switch self {
        case .staysOn: "Ekran kararmaz. Çalışan oturuma hemen uygulanır."
        case .turnsOffWhenIdle: "Klavye ve fare boşta kalınca yalnızca ekran kapanır; Mac uyanık kalır, dokununca ekran açılır."
        case .followsSystem: "Ekran macOS’un enerji ayarına göre kararır; Mac uyanık kalır."
        }
    }
}
