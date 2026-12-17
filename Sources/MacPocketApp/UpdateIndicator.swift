import MacPocketCore
import SwiftUI

/// The update cue wherever it appears: observes the update service and what MacPocket is busy with, and
/// shows nothing while there is no update.
struct UpdateIndicator: View {
    let placement: UpdateCue.Placement
    /// Space around the cue when it shows; an idle indicator takes no room at all.
    var insets = EdgeInsets()
    @ObservedObject private var updates = UpdateService.shared
    @PocketReduceMotion private var reduceMotion

    var body: some View {
        Group {
            if updates.phase != .idle {
                UpdateCue(placement: placement, phase: updates.phase, blocker: PocketActivity.blocker,
                          endsKeepAwake: PocketApplicationState.shared.model.awakeSession?.active == true,
                          canStart: updates.canCheck, action: updates.performCueAction)
                    .padding(insets)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.96, anchor: .bottom)))
            }
        }
        .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: updates.phase)
    }
}

/// One update cue, drawn from plain values so every phase can be rendered in tests.
struct UpdateCue: View {
    enum Placement {
        /// Above Settings at the bottom of the sidebar, which is narrow (200–280 pt): the button gets its own line.
        case sidebar
        /// Above the menu bar panel's footer: one row.
        case panel
    }

    let placement: Placement
    let phase: UpdatePhase
    /// Something the restart would cut short; the button waits for it.
    let blocker: BusyActivity?
    /// Restarting ends Keep Awake; said before the click rather than in a surprise alert.
    let endsKeepAwake: Bool
    /// Update starts a new check, which waits while Sparkle is still answering the last one.
    var canStart = true
    let action: () -> Void

    var body: some View {
        switch placement {
        case .sidebar: sidebar
        case .panel: panel
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            // Headline and version on their own lines: "MacPocket 1.4.0 hazır" breaks mid-name at 200 pt.
            HStack(alignment: .firstTextBaseline, spacing: PocketSpacing.s) {
                symbol
                VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                    Text(verbatim: sidebarHeadline).font(.callout.weight(.semibold)).foregroundStyle(.primary)
                    if let version = phase.version {
                        Text(verbatim: "MacPocket \(version)").font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
            progress
            // What the restart waits for or ends is read before the button, not after the click.
            if let note {
                Text(verbatim: note).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if hasButton {
                actionButton.controlSize(.regular).frame(maxWidth: .infinity)
            }
        }
        .padding(PocketSpacing.m)
        .background { surface }
        .accessibilityElement(children: .contain)
    }

    private var panel: some View {
        HStack(spacing: PocketSpacing.s) {
            symbol.font(.title3)
            VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                title.font(.callout.weight(.semibold))
                progress
                if let note {
                    Text(verbatim: note).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: PocketSpacing.s)
            if hasButton { actionButton.controlSize(.small) }
        }
        .padding(.horizontal, PocketSpacing.m)
        .padding(.vertical, PocketSpacing.s)
        .background { surface }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var symbol: some View {
        switch phase {
        case .preparing, .installing:
            ProgressView().controlSize(.small).accessibilityHidden(true)
        default:
            Image(systemName: "arrow.down.circle.fill")
                .foregroundStyle(PocketTheme.accent)
                .accessibilityHidden(true)
        }
    }

    private var sidebarHeadline: String {
        switch phase {
        case .idle: ""
        case .available: String(localized: "Güncelleme var")
        case .downloading: String(localized: "İndiriliyor…")
        case .preparing: String(localized: "Hazırlanıyor…")
        case .ready: String(localized: "Güncelleme hazır")
        case .installing: String(localized: "Yeniden başlatılıyor…")
        }
    }

    private var title: some View {
        Text(verbatim: titleText).foregroundStyle(.primary)
    }

    private var titleText: String {
        switch phase {
        case .idle: ""
        case .available(let version): String(localized: "MacPocket \(version) var")
        case .downloading(let version, _): String(localized: "MacPocket \(version) indiriliyor…")
        case .preparing(let version): String(localized: "MacPocket \(version) hazırlanıyor…")
        case .ready(let version): String(localized: "MacPocket \(version) hazır")
        case .installing: String(localized: "Yeniden başlatılıyor…")
        }
    }

    /// The download's progress under the headline while it runs; indeterminate until the size is known.
    @ViewBuilder private var progress: some View {
        if case .downloading(let version, let fraction) = phase {
            let percent = fraction.map { $0.formatted(.percent.precision(.fractionLength(0)).locale(pocketLocale)) }
            HStack(spacing: PocketSpacing.s) {
                ProgressView(value: fraction ?? 0, total: 1)
                    .progressViewStyle(.linear)
                    .controlSize(.small)
                    .tint(PocketTheme.accent)
                if let percent {
                    Text(verbatim: percent).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(String(localized: "MacPocket \(version) indiriliyor"))
            .accessibilityValue(percent ?? "")
        }
    }

    private var hasButton: Bool {
        switch phase {
        case .ready, .available: true
        case .idle, .downloading, .preparing, .installing: false
        }
    }

    /// The single action: Update for a release that was found (it downloads, installs and relaunches in one go),
    /// Restart for one that waited for a running operation.
    @ViewBuilder private var actionButton: some View {
        let fill: CGFloat? = placement == .sidebar ? .infinity : nil
        switch phase {
        case .available(let version):
            Button(action: action) { Text("Güncelle").frame(maxWidth: fill) }
                .buttonStyle(.pocketPrimary)
                .disabled(!canStart)
                .help(String(localized: "MacPocket’in en yeni sürümünü (\(version) ya da daha yenisi) kurup yeniden başlat"))
        case .ready(let version):
            Button(action: action) { Text("Yeniden Başlat").frame(maxWidth: fill) }
                .buttonStyle(.pocketPrimary)
                .disabled(blocker != nil)
                .help(blocker?.restartHint ?? String(localized: "MacPocket \(version) sürümünü kurup yeniden başlat"))
        case .idle, .downloading, .preparing, .installing:
            EmptyView()
        }
    }

    /// What the restart waits for or ends, read before the button rather than after the click.
    private var note: String? {
        switch phase {
        case .available, .downloading, .preparing:
            return endsKeepAwake ? String(localized: "Uyanık tutma sona erecek") : nil
        case .ready:
            if let blocker { return blocker.restartHint }
            return endsKeepAwake ? String(localized: "Uyanık tutma sona erecek") : nil
        case .idle, .installing:
            return nil
        }
    }

    private var surface: some View {
        let shape = RoundedRectangle(cornerRadius: PocketRadius.medium, style: .continuous)
        return shape.fill(PocketTheme.accent.opacity(0.10))
            .overlay { shape.strokeBorder(PocketTheme.accent.opacity(0.22), lineWidth: 0.5) }
    }
}

/// The toolbar's form of the cue while the sidebar (and its cue) is hidden.
struct UpdateToolbarButton: View {
    @ObservedObject private var updates = UpdateService.shared

    var body: some View {
        let blocker = PocketActivity.blocker
        Button(action: updates.performCueAction) {
            Label(title, systemImage: "arrow.down.circle.fill")
        }
        .tint(PocketTheme.accent)
        .disabled(updates.phase.isUnderway || (isReady && blocker != nil) || (isAvailable && !updates.canCheck))
        .help(blocker.flatMap { isReady ? $0.restartHint : nil } ?? title)
    }

    private var isReady: Bool {
        if case .ready = updates.phase { return true }
        return false
    }

    private var isAvailable: Bool {
        if case .available = updates.phase { return true }
        return false
    }

    private var title: String {
        switch updates.phase {
        case .available(let version): String(localized: "MacPocket \(version) var · Güncelle")
        case .downloading(let version, _): String(localized: "MacPocket \(version) indiriliyor…")
        case .preparing(let version): String(localized: "MacPocket \(version) hazırlanıyor…")
        case .ready(let version): String(localized: "MacPocket \(version) hazır · Yeniden Başlat")
        case .installing: String(localized: "Yeniden başlatılıyor…")
        case .idle: ""
        }
    }
}
