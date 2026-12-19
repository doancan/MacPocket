import AppKit
import MacPocketCore
import MacPocketUI
import SwiftUI

/// The Trackpad page's "Dene" card: the fingers on the trackpad live, the last gesture recognized and what it
/// does in the frontmost app, and a trial mode that runs nothing. Collapsed by default and remembered. The contact
/// stream is read only while the card is expanded on a visible page and gestures are not paused. Gestures are shown and trial mode lasts while
/// the card is expanded on an open page, also behind other windows, where the person tries gestures in other apps;
/// collapsing the card, leaving the page or closing the window ends it.
struct TrackpadPlaygroundView: View {
    static let expandedKey = "MacPocket.trackpad.playgroundExpanded"

    @ObservedObject private var service: TrackpadGestureService
    @StateObject private var contacts: TrackpadContactPreview
    @StateObject private var log: TrackpadGestureLog
    @AppStorage private var expanded: Bool
    @State private var appeared = false
    @State private var windowVisible = false
    @State private var windowOpen = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// `contacts` and `last` seed the drawing for page images; the app passes neither.
    init(service: TrackpadGestureService, stream: TrackpadContactStream = .shared, defaults: UserDefaults = .standard,
         contacts: [SwitcherGestureContact] = [], last: TrackpadRecognizedGesture? = nil) {
        self.service = service
        _contacts = StateObject(wrappedValue: TrackpadContactPreview(stream: stream, contacts: contacts))
        _log = StateObject(wrappedValue: TrackpadGestureLog(service: service, last: last))
        _expanded = AppStorage(wrappedValue: false, Self.expandedKey, store: defaults)
    }

    /// Expanded on an open page and not paused: gestures are shown and trial mode may stay on. A pause reads no
    /// contacts here either.
    private var engaged: Bool { expanded && appeared && windowOpen && service.pause == nil }
    /// Engaged and visible: the only state in which the contacts are read.
    private var live: Bool { engaged && windowVisible }

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            header
            if expanded {
                content.transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .pocketCard()
        .background { MainWindowVisibility(changed: { windowVisible = $0 }, opened: { windowOpen = $0 }) }
        .onAppear { appeared = true }
        .onDisappear {
            appeared = false
            contacts.setActive(false)
            engage(false)
        }
        .onChange(of: live) { _, now in contacts.setActive(now) }
        .onChange(of: engaged) { _, now in engage(now) }
    }

    private func engage(_ engaged: Bool) {
        log.setActive(engaged)
        if !engaged, service.trialMode { service.trialMode = false }
    }

    // MARK: - Header

    private var header: some View {
        Button {
            withAnimation(reduceMotion ? nil : .smooth(duration: 0.25)) { expanded.toggle() }
        } label: {
            HStack(spacing: PocketSpacing.m) {
                VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                    PocketSectionHeader("Dene", icon: "hand.point.up.left")
                    Text("Parmaklarını ve tanınan hareketi canlı gör; deneme modunda hareketlerin eylemleri çalışmaz.")
                        .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: PocketSpacing.m)
                Image(systemName: "chevron.right")
                    .font(.callout.weight(.semibold)).foregroundStyle(.secondary)
                    .rotationEffect(.degrees(expanded ? 90 : 0))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Dene"))
        .accessibilityValue(expanded ? Text("Açık") : Text("Kapalı"))
        .accessibilityHint(Text("Parmaklarını ve tanınan hareketi canlı gösterir."))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("trackpad.playground")
    }

    // MARK: - Content

    private var content: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: PocketSpacing.xl) {
                surface.frame(width: 280)
                details.frame(minWidth: 300, maxWidth: .infinity, alignment: .leading)
            }
            VStack(alignment: .leading, spacing: PocketSpacing.l) {
                surface.frame(maxWidth: 360)
                details
            }
        }
    }

    private var surface: some View {
        TrackpadContactSurface(preview: contacts, available: service.isAvailable)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            TrackpadLastGestureView(log: log, service: service)
            Divider()
            Toggle(isOn: $service.trialMode) {
                VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                    Text("Deneme modu")
                    Text("Hareketler yalnız burada gösterilir, eylemleri çalışmaz. Kartı daraltınca, sayfadan çıkınca veya pencereyi kapatınca kapanır.")
                        .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .pocketSwitchRow()
            .disabled(!service.settings.enabled || service.pause != nil)
            .accessibilityLabel(Text("Deneme modu"))
            .accessibilityHint(Text("Hareketler yalnız burada gösterilir, eylemleri çalışmaz. Kartı daraltınca, sayfadan çıkınca veya pencereyi kapatınca kapanır."))
            .accessibilityIdentifier("trackpad.trialMode")
        }
    }
}

// MARK: - Surface

/// The trackpad at its aspect ratio with a dot per finger. Only this view follows the ~30 Hz contact updates.
private struct TrackpadContactSurface: View {
    @ObservedObject var preview: TrackpadContactPreview
    let available: Bool
    @Environment(\.pocketTint) private var tint
    @Environment(\.colorScheme) private var colorScheme
    private static let fingerDiameter: CGFloat = 22

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: PocketRadius.medium + 2, style: .continuous)
        let fingers = preview.contacts
        ZStack {
            shape.fill(Color.primary.opacity(colorScheme == .dark ? 0.07 : 0.045))
            shape.strokeBorder(Color.primary.opacity(0.16), lineWidth: 1)
            if fingers.isEmpty {
                Text(available ? "Parmaklarını trackpad’e koy" : "Dokunuşlar okunamıyor")
                    .font(.subheadline).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center).padding(PocketSpacing.m)
            } else {
                // Lifted in dark mode: the brand tint alone is under 3:1 against the dark surface.
                let fill = colorScheme == .dark ? tint.mix(with: .white, by: 0.3) : tint
                Canvas { context, size in
                    let radius = Self.fingerDiameter / 2
                    for finger in fingers {
                        // The stream's y grows upwards.
                        let point = CGPoint(x: min(max(finger.x, 0), 1) * size.width, y: (1 - min(max(finger.y, 0), 1)) * size.height)
                        let rect = CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2)
                        context.fill(Path(ellipseIn: rect), with: .color(fill))
                        context.stroke(Path(ellipseIn: rect.insetBy(dx: 0.5, dy: 0.5)), with: .color(.white.opacity(0.5)), lineWidth: 1)
                    }
                }
                .clipShape(shape)
            }
        }
        .overlay(alignment: .topTrailing) {
            if !fingers.isEmpty {
                Text("\(fingers.count) parmak")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    .padding(PocketSpacing.s)
            }
        }
        .aspectRatio(TrackpadGestureArbiter.Configuration.defaultAspect, contentMode: .fit)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Trackpad önizlemesi"))
        .accessibilityValue(Text("\(fingers.count) parmak"))
    }
}

// MARK: - Last gesture

/// The last gesture and what it does in the app that was frontmost, or why nothing is recognized.
private struct TrackpadLastGestureView: View {
    @ObservedObject var log: TrackpadGestureLog
    @ObservedObject var service: TrackpadGestureService

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            Text("Son hareket").font(.subheadline).foregroundStyle(.secondary)
            if let entry = log.last {
                gesture(entry.recognized.preview)
                outcome(entry)
            } else {
                Text("Henüz hareket yok").font(.title3.weight(.semibold)).foregroundStyle(.secondary)
            }
            if let reason = idleReason {
                Text(reason).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
        .onChange(of: log.last?.sequence) { _, _ in
            // One announcement per gesture: further steps of a turn only update the count on screen.
            if log.last?.continuesTurn == false { announce() }
        }
    }

    /// Why no gesture can be recognized now; nil while the recognizer runs.
    private var idleReason: LocalizedStringKey? {
        if !service.settings.enabled { return "Tanınması için Trackpad hareketlerini kullan’ı aç." }
        if service.pause != nil { return "Hareketler duraklatıldı; sürdürünce burada görünür." }
        if service.settings.arbiterConfiguration() == nil { return "Yalnız eylem atadığın hareketler tanınır; aşağıdan bir harekete eylem seç." }
        return nil
    }

    private func gesture(_ preview: TrackpadGesturePreview) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: PocketSpacing.s) {
            Text(verbatim: preview.localizedTitle)
            if case .rotation = preview.event {
                Text(verbatim: "·").foregroundStyle(.secondary)
                Text("\(preview.repeats) adım").monospacedDigit()
            }
        }
        .font(.title3.weight(.semibold))
    }

    private func outcome(_ entry: TrackpadGestureLog.Entry) -> some View {
        HStack(alignment: .center, spacing: PocketSpacing.s) {
            if let name = entry.applicationName {
                PocketAppIcon(url: entry.applicationURL, size: 18).accessibilityHidden(true)
                Text(verbatim: name).fontWeight(.medium)
                Text(verbatim: "·").foregroundStyle(.secondary)
            }
            Text(verbatim: outcomeText(entry.recognized)).foregroundStyle(entry.recognized.run == .ran ? .primary : .secondary)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    /// What happened to the gesture when it was recognized; later changes (trial mode, permissions) do not alter it.
    private func outcomeText(_ recognized: TrackpadRecognizedGesture) -> String {
        switch recognized.preview.outcome {
        case .runs(let binding):
            let title = binding.action == .shortcut ? binding.shortcut.map(KeyComboPresentation.displayName) ?? binding.action.localizedTitle
                : binding.action.localizedTitle
            switch recognized.run {
            case .ran, .nothing: return title
            case .heldForTrial: return String(localized: "\(title) (deneme modunda çalışmadı)")
            case .actionOff: return String(localized: "\(title) (eylem şu anda kapalı)")
            case .notPermitted: return String(localized: "\(title) (izin olmadığı için çalışmadı)")
            }
        case .nothing: return String(localized: "Bir şey yapmaz")
        case .excludedApp: return String(localized: "Hariç tutulan uygulama; bir şey yapmaz")
        case .switchedOff: return String(localized: "Trackpad hareketleri kapalı")
        }
    }

    private func announce() {
        guard let entry = log.last else { return }
        var spoken = entry.recognized.preview.localizedTitle
        if let name = entry.applicationName { spoken += ", \(name)" }
        spoken += ": " + outcomeText(entry.recognized)
        AccessibilityNotification.Announcement(spoken).post()
    }
}

extension TrackpadGesturePreview {
    /// The motion as a noun, named by the direction the fingers went.
    var localizedTitle: String {
        switch event {
        case .tap(.threeFingerTap, _): String(localized: "Üç parmakla dokunma")
        case .tap(.fourFingerTap, _):
            switch gesture {
            case .fourFingerTapLeftHalf: String(localized: "Sol yarıya dokunma")
            case .fourFingerTapRightHalf: String(localized: "Sağ yarıya dokunma")
            default: String(localized: "Dört parmakla dokunma")
            }
        case .rotation(let clockwise, _): clockwise ? String(localized: "Saat yönünde döndürme") : String(localized: "Saatin tersine döndürme")
        case .pinch(.close, _): String(localized: "Parmakları birleştirme")
        case .pinch(.open, _): String(localized: "Parmakları ayırma")
        case .swipe(.left): String(localized: "Sola kaydırma")
        case .swipe(.right): String(localized: "Sağa kaydırma")
        }
    }
}
