import AppKit
import MacPocketCore
import MacPocketUI
import SwiftUI

/// Trackpad gestures' state outside the Trackpad page, derived from what the service, the module runtime and the
/// device monitor already publish: nothing here polls. A timed pause's minutes redraw once a minute.
extension TrackpadGestureStatus {
    @MainActor static func current(service: TrackpadGestureService, runtime: PocketModuleRuntime, trackpadConnected: Bool,
                                   now: Date = .now) -> Self {
        resolve(moduleAvailable: runtime.available.contains(.trackpad), enabled: service.settings.enabled, pause: service.pause,
                now: now, trusted: service.trusted, trackpadConnected: trackpadConnected)
    }

    /// Short, for the Tools hub tile; nil while off.
    func shortText(now: Date) -> String? {
        switch self {
        case .off: nil
        case .active: String(localized: "Etkin")
        case .paused(let end?): String(localized: "Duraklatıldı · \(TrackpadGesturePause.remainingText(until: end, now: now)) kaldı")
        case .paused(nil): String(localized: "Duraklatıldı")
        case .waitingForAccessibility: String(localized: "Erişilebilirlik izni bekleniyor")
        case .noTrackpad: String(localized: "Trackpad bulunamadı")
        }
    }

    var tone: PocketTone {
        switch self {
        case .off, .noTrackpad: .neutral
        case .active: .success
        case .paused, .waitingForAccessibility: .warning
        }
    }

    /// The pause's end, when the text must follow the clock.
    var pauseEnd: Date? {
        if case .paused(let end) = self { return end }
        return nil
    }
}

/// The Trackpad tile's status line in the Tools hub. The tile itself opens the Trackpad page, where the permission
/// card and the pause banner say what to do next. Holds the device monitor only while shown, so "bulunamadı" is
/// never said from a list nobody keeps current.
struct TrackpadHubStatusLine: View {
    @ObservedObject private var service = TrackpadGestureService.shared
    @ObservedObject private var runtime = PocketModuleRuntime.shared
    @ObservedObject private var devices = PointerDeviceMonitor.shared
    @State private var interest = PointerDeviceInterest()

    var body: some View {
        TrackpadStatusLabel(status: .current(service: service, runtime: runtime, trackpadConnected: !devices.trackpads.isEmpty))
            .onAppear {
                interest.begin()
                service.refreshTrust()
            }
            .onDisappear { interest.end() }
    }
}

/// The same state as `TrackpadHubStatusLine`, as the accessibility value of the control that contains it.
struct TrackpadStatusAccessibilityValue: ViewModifier {
    @ObservedObject private var service = TrackpadGestureService.shared
    @ObservedObject private var runtime = PocketModuleRuntime.shared
    @ObservedObject private var devices = PointerDeviceMonitor.shared

    func body(content: Content) -> some View {
        let status = TrackpadGestureStatus.current(service: service, runtime: runtime, trackpadConnected: !devices.trackpads.isEmpty)
        content.accessibilityValue(Text(verbatim: status.shortText(now: .now) ?? ""))
    }
}

/// A dot and a few words; nothing while gestures are off. A timed pause redraws once a minute.
struct TrackpadStatusLabel: View {
    let status: TrackpadGestureStatus

    var body: some View {
        TrackpadPauseClock(end: status.pauseEnd) { now in
            if let text = status.shortText(now: now) {
                HStack(spacing: PocketSpacing.xs) {
                    Circle().fill(status.tone.color).frame(width: 7, height: 7).accessibilityHidden(true)
                    Text(verbatim: text).foregroundStyle(status.tone == .neutral ? .secondary : status.tone.readableTextColor)
                        .lineLimit(1).truncationMode(.tail)
                }
                .font(.subheadline.weight(.medium))
                .accessibilityElement(children: .combine)
                .accessibilityLabel(Text("Trackpad hareketleri: \(text)"))
            }
        }
    }
}

/// Redraws its content once a minute while a timed pause runs, and never otherwise. The schedule's first date is
/// the start of the current minute, already past, so the content reads the clock itself.
private struct TrackpadPauseClock<Content: View>: View {
    let end: Date?
    @ViewBuilder let content: (Date) -> Content

    var body: some View {
        if end != nil {
            TimelineView(.everyMinute) { context in content(max(context.date, .now)) }
        } else {
            content(.now)
        }
    }
}

/// The menu bar panel's row while trackpad gestures need a look: paused, or waiting for Accessibility. Nothing
/// otherwise, as the forgotten-work row. Presence is not shown here (`needsAttention`), so the device monitor is
/// not held for it. The panel reads Accessibility once when it opens (`PocketMenuBarView`), since opening it does
/// not make MacPocket active.
struct TrackpadPanelStatusRow: View {
    @ObservedObject private var service = TrackpadGestureService.shared
    @ObservedObject private var runtime = PocketModuleRuntime.shared
    /// Around the row when it shows; nothing takes space while it does not.
    var insets = EdgeInsets()
    let openPage: () -> Void

    var body: some View {
        let status = TrackpadGestureStatus.current(service: service, runtime: runtime, trackpadConnected: true)
        if status.needsAttention {
            TrackpadPanelStatusContent(status: status, openPage: openPage).padding(insets)
        }
    }
}

/// The row itself. Its button opens the Trackpad page, or the Accessibility pane of System Settings when the
/// permission is what is missing.
struct TrackpadPanelStatusContent: View {
    let status: TrackpadGestureStatus
    let openPage: () -> Void

    var body: some View {
        HStack(spacing: PocketSpacing.s) {
            Image(systemName: status == .waitingForAccessibility ? "lock.fill" : "pause.circle.fill")
                .font(.title3).foregroundStyle(.orange)
                .frame(width: 22)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                Text(status == .waitingForAccessibility ? "Trackpad hareketleri izin bekliyor" : "Trackpad hareketleri duraklatıldı")
                    .font(.callout.weight(.semibold))
                TrackpadPauseClock(end: status.pauseEnd) { now in
                    Text(verbatim: detail(now: now)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: PocketSpacing.s)
            if status == .waitingForAccessibility {
                Button("İzin Ver") {
                    if let url = URL(string: PocketPermissionCard.accessibilitySettingsURL) { NSWorkspace.shared.open(url) }
                }
                .buttonStyle(.pocketSecondary).controlSize(.small)
                .help(Text("Sistem Ayarları’nda Erişilebilirlik bölümünü açar."))
            } else {
                Button("Göster", action: openPage).buttonStyle(.pocketSecondary).controlSize(.small)
                    .help(Text("Trackpad sayfasını açar."))
            }
        }
        .padding(.horizontal, PocketSpacing.m)
        .padding(.vertical, PocketSpacing.s)
        .background {
            let shape = RoundedRectangle(cornerRadius: PocketRadius.medium, style: .continuous)
            shape.fill(Color.orange.opacity(0.10))
                .overlay { shape.strokeBorder(Color.orange.opacity(0.25), lineWidth: 0.5) }
        }
    }

    private func detail(now: Date) -> String {
        switch status {
        case .paused(let end?):
            String(localized: "\(TrackpadGesturePause.remainingText(until: end, now: now)) kaldı · Bitiş: \(end.dayAndTime(date: .omitted, time: .shortened))")
        case .paused(nil): String(localized: "Sen sürdürene dek")
        default: String(localized: "Erişilebilirlik izni verilince çalışır.")
        }
    }
}
