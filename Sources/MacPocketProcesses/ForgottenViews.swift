import MacPocketCore
import MacPocketUI
import SwiftUI

/// "Unutulan süreçler" at the top of Görev Yöneticisi: each finding with how long it has run, how busy it is and
/// who owns it, with Stop and Ignore. While the warnings are paused it shows one line with Resume; otherwise
/// nothing while there is nothing to report.
struct ForgottenFindingsSection: View {
    var service: ForgottenGuardService

    var body: some View {
        if !service.findings.isEmpty || service.notice != nil || service.activePauseEnd != nil {
            VStack(alignment: .leading, spacing: PocketSpacing.s) {
                if let until = service.activePauseEnd, service.findings.isEmpty {
                    ForgottenPausedRow(until: until, service: service)
                }
                if !service.findings.isEmpty {
                    PocketSectionHeader("Unutulan süreçler", icon: "hourglass.badge.eye") {
                        ForgottenPauseMenu(service: service)
                    }
                    Text("Uzun süredir işlemci kullanan ve bu sürede terminaline bir şey yazılmamış işler. Hâlâ gerekli olabilirler.")
                        .font(.callout).foregroundStyle(.secondary)
                    VStack(spacing: 0) {
                        ForEach(service.findings) { finding in
                            ForgottenFindingRow(finding: finding, service: service)
                            if finding.id != service.findings.last?.id { Divider().padding(.leading, 52) }
                        }
                    }
                    .pocketCard(padding: 0, radius: PocketRadius.medium)
                }
                if let notice = service.notice {
                    HStack(alignment: .firstTextBaseline) {
                        PocketMessage(notice, tone: .accent)
                        Button("Kapat", action: service.dismissNotice).buttonStyle(.pocketSecondary)
                    }
                }
            }
        }
    }
}

/// One finding. Stop asks first (a simulator loses its unsaved state, a process its unsaved work); Ignore offers
/// this run only or for good. The buttons are off while an action runs for it.
struct ForgottenFindingRow: View {
    let finding: ForgottenFinding
    var service: ForgottenGuardService
    @State private var confirmStop = false
    /// Some stops always ask, with a plain alert: "Don't ask again" must not cover losing container data, a model or a
    /// kernel, nor ending work in a terminal tab, an agent session or an app someone uses.
    @State private var confirmPlainStop = false

    private var needsPlainConfirmation: Bool { finding.needsExplicitConfirmation || finding.stopsWorkWhereAPersonWorks }

    private var isBusy: Bool { service.busy.contains(finding.key) }

    var body: some View {
        HStack(alignment: .center, spacing: PocketSpacing.m) {
            PocketIconTile(symbol: ForgottenText.symbol(finding.category), tint: .orange, size: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                Text(verbatim: ForgottenText.displayTitle(finding)).font(.body.weight(.semibold)).lineLimit(1).truncationMode(.middle)
                Text(verbatim: ForgottenText.summary(finding))
                    .font(.callout).foregroundStyle(.secondary).monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
                if finding.restartsItself {
                    Text(verbatim: ForgottenText.restartsSentence).font(.caption).foregroundStyle(PocketTone.warning.readableTextColor)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let deadline = service.graceDeadlines[finding.key] {
                    ForgottenGraceCountdown(deadline: deadline)
                }
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: PocketSpacing.m)
            if isBusy { ProgressView().controlSize(.small).accessibilityLabel("Durduruluyor") }
            if service.graceDeadlines[finding.key] != nil {
                Button("Çalışmaya devam etsin") { Task { await service.perform(.snooze, on: finding) } }
                    .buttonStyle(.pocketSecondary)
                    .disabled(isBusy)
            }
            ignoreMenu
            if let stop = finding.stopAction {
                Button(stopTitle(stop)) {
                    if needsPlainConfirmation {
                        confirmPlainStop = true
                    } else if PocketConfirmation.stopForgottenProcess.isSkipped {
                        Task { await service.perform(stop, on: finding) }
                    } else {
                        confirmStop = true
                    }
                }
                    .buttonStyle(.pocketSecondary)
                    .disabled(isBusy)
                    .help(ForgottenText.stopExplanation(finding))
                    .accessibilityHint(ForgottenText.stopExplanation(finding))
                    .alert(Text(String(localized: "\(finding.title) durdurulsun mu?")), isPresented: $confirmPlainStop) {
                        Button(finding.containsVirtualMachine ? String(localized: "Sanal makineyi durdur") : stopTitle(stop), role: .destructive) {
                            Task { await service.perform(stop, on: finding) }
                        }
                        Button("Vazgeç", role: .cancel) {}
                    } message: {
                        Text(verbatim: ForgottenText.stopExplanation(finding))
                    }
                    .pocketConfirmation(Text(String(localized: "\(finding.title) durdurulsun mu?")), isPresented: $confirmStop,
                                        skip: .stopForgottenProcess) {
                        Button(stopTitle(stop), role: .destructive) { Task { await service.perform(stop, on: finding) } }
                        Button("Vazgeç", role: .cancel) {}
                    } message: {
                        Text(verbatim: ForgottenText.stopExplanation(finding))
                    }
            }
        }
        .padding(.horizontal, PocketSpacing.m)
        .padding(.vertical, PocketSpacing.s)
        .contentShape(Rectangle())
    }

    private var ignoreMenu: some View {
        Menu("Yok say") {
            Button("Bu çalışmayı yok say") { Task { await service.perform(.snooze, on: finding) } }
            Button("Hep yok say") { Task { await service.perform(.exempt, on: finding) } }
        }
        .menuStyle(.button)
        .fixedSize()
        .disabled(isBusy)
        .help("Bu çalışma bitene kadar ya da her zaman için uyarma")
    }

    private func stopTitle(_ action: ForgottenAction) -> String {
        if case .shutdownSimulator = action { return String(localized: "Action.shutDown", defaultValue: "Kapat") }
        return String(localized: "Durdur")
    }
}

/// "47 sn sonra durdurulacak", counting down once a second.
private struct ForgottenGraceCountdown: View {
    let deadline: Date

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let seconds = max(0, Int(deadline.timeIntervalSince(context.date).rounded(.up)))
            Text(String(localized: "\(seconds) sn sonra otomatik durdurulacak"))
                .font(.caption.weight(.semibold)).foregroundStyle(PocketTone.warning.readableTextColor).monospacedDigit()
        }
    }
}

/// "Warnings paused until 17:05 · Resume". Ends itself when the pause runs out.
struct ForgottenPausedRow: View {
    let until: Date
    var service: ForgottenGuardService

    var body: some View {
        HStack(spacing: PocketSpacing.m) {
            Label(String(localized: "Unutulan süreç uyarıları \(pocketClockTime(until)) saatine kadar duraklatıldı"),
                  systemImage: "pause.circle")
                .font(.callout).foregroundStyle(.secondary)
            Spacer(minLength: PocketSpacing.m)
            Button("Sürdür") { service.resume() }.buttonStyle(.pocketSecondary)
        }
        .task(id: until) {
            do { try await Task.sleep(for: .seconds(max(0, until.timeIntervalSinceNow))) } catch { return }
            service.endExpiredPause()
        }
    }
}

/// Pause for 1 h, 4 h or until tomorrow, or resume.
struct ForgottenPauseMenu: View {
    var service: ForgottenGuardService

    var body: some View {
        if let until = service.activePauseEnd {
            Button(String(localized: "Sürdür")) { service.resume() }
                .buttonStyle(.pocketSecondary)
                .help(String(localized: "\(until.dayAndTime(date: .omitted, time: .shortened)) saatine kadar duraklatıldı"))
        } else {
            Menu("Duraklat") {
                ForEach(ForgottenPause.allCases) { pause in
                    Button(pause.title) { service.pause(pause) }
                }
            }
            .menuStyle(.button)
            .fixedSize()
            .help("Uzun bir testi çalıştırırken uyarıları bir süre durdur")
        }
    }
}

/// The Overview card while something is forgotten.
package struct ForgottenOverviewCard: View {
    var service: ForgottenGuardService
    let open: () -> Void

    package init(service: ForgottenGuardService, open: @escaping () -> Void) {
        self.service = service
        self.open = open
    }

    package var body: some View {
        if let first = service.findings.first {
            HStack(spacing: PocketSpacing.m) {
                PocketIconTile(symbol: "hourglass.badge.eye", tint: .orange, size: 32)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                    Text(verbatim: ForgottenText.headline(count: service.findings.count)).font(.headline)
                    Text(verbatim: "\(ForgottenText.displayTitle(first)) · \(ForgottenText.summary(first))")
                        .font(.callout).foregroundStyle(.secondary).lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: PocketSpacing.m)
                Button("Göster", action: open).buttonStyle(.pocketPrimary)
            }
            .pocketCard(padding: PocketSpacing.m)
        }
    }
}

/// The menu bar panel's row while something is forgotten, above the footer.
package struct ForgottenPanelRow: View {
    var service: ForgottenGuardService
    let open: () -> Void

    package init(service: ForgottenGuardService, open: @escaping () -> Void) {
        self.service = service
        self.open = open
    }

    package var body: some View {
        if let first = service.findings.first {
            HStack(spacing: PocketSpacing.s) {
                Image(systemName: "hourglass.badge.eye").font(.title3).foregroundStyle(.orange)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                    Text(verbatim: ForgottenText.headline(count: service.findings.count)).font(.callout.weight(.semibold))
                    Text(verbatim: ForgottenText.displayTitle(first)).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: PocketSpacing.s)
                Button("Göster", action: open).buttonStyle(.pocketSecondary).controlSize(.small)
            }
            .padding(.horizontal, PocketSpacing.m)
            .padding(.vertical, PocketSpacing.s)
            .background {
                let shape = RoundedRectangle(cornerRadius: PocketRadius.medium, style: .continuous)
                shape.fill(Color.orange.opacity(0.10))
                    .overlay { shape.strokeBorder(Color.orange.opacity(0.25), lineWidth: 0.5) }
            }
        }
    }
}

extension ForgottenText {
    /// "Unutulmuş olabilecek işler: 2" (no plural form needed in either language).
    static func headline(count: Int) -> String {
        String(localized: "Unutulmuş olabilecek işler: \(count)")
    }
}
