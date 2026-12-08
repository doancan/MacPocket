import MacPocketCore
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

/// One pop-up of durations (and "until a time") with a Start button: the same choice on the Power page and in
/// the menu bar. The pop-up remembers the last choice.
struct AwakeDurationButtons: View {
    var model: PocketModel
    var controlSize: ControlSize = .regular
    /// The chosen entry: an `AwakeDurationChoice.id`, or `untilID`.
    @AppStorage("MacPocket.power.awakeChoice") private var choiceID = "1800"
    /// Minutes after midnight for "until"; 18:00 until the user picks another time.
    @AppStorage("MacPocket.power.awakeUntilMinute") private var minuteOfDay = 18 * 60
    @State private var starting = false
    static let untilID = "until"

    private var time: Binding<Date> {
        Binding(get: {
            Calendar.current.date(byAdding: .minute, value: minuteOfDay, to: Calendar.current.startOfDay(for: Date())) ?? Date()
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
            }
            Spacer(minLength: PocketSpacing.xs)
            Button("Başlat", action: start)
                .buttonStyle(.borderedProminent)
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
    @AppStorage(AwakeBatteryGuard.key) private var floor = 0

    var body: some View {
        Picker("Pil koruması", selection: $floor) {
            Text("Kapalı").tag(0)
            ForEach(AwakeBatteryGuard.choices.filter { $0 > 0 }, id: \.self) { value in Text("%\(value) altında durdur").tag(value) }
        }
        .pocketMenuPicker()
        .help("Pille çalışırken şarj bu seviyeye inince uyanık tutma kendiliğinden biter.")
    }
}

/// Opt-in: start the manual session again at the next launch if it was running when MacPocket quit.
struct AwakeResumeToggle: View {
    @AppStorage(AwakeResume.enabledKey) private var enabled = false

    var body: some View {
        Toggle(isOn: $enabled) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Yeniden başlatınca son durumu sürdür")
                Text("Uyanık tutma açıkken MacPocket kapanır ya da Mac yeniden başlarsa, süre dolmadıysa aynı ayarlarla geri açılır.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .pocketSwitchRow()
    }
}

/// "Keep the display on too". It shows what the running session really holds and changes that session in
/// place; with no session it is the choice for the next one.
struct AwakeDisplayToggle: View {
    var model: PocketModel
    @AppStorage(PocketModel.awakeDisplayKey) private var preferred = PocketModel.awakeDisplayDefault

    var body: some View {
        let session = model.awakeSession?.active == true ? model.awakeSession : nil
        let isOn = Binding(get: { session?.keepDisplayAwake ?? preferred },
                           set: { value in Task { await model.setAwakeDisplay(value) } })
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Ekranı da açık tut")
                Text(session != nil ? "Çalışan oturuma hemen uygulanır." : "Kapalıyken yalnız sistem uyumaz; ekran kararabilir.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .pocketSwitchRow()
    }
}
