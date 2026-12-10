import SSHConfigKit
import SwiftUI
import MacPocketShared

/// Status badge for one alias: spinner while testing, then the last result.
struct ConnectionStatusBadge: View {
    let model: ConnectionTestsModel
    let alias: String
    let showsTitle: Bool
    /// The connection bar prints the detail next to the badge, so its tooltip omits it.
    var showsDetailInHelp = true

    var body: some View {
        if model.running.contains(alias) {
            badge(ConnectionStatusStyle.testing, detail: nil)
        } else if let result = model.results[alias] {
            badge(ConnectionStatusStyle.style(for: result.status), detail: result.detail)
        }
    }

    private func badge(_ style: ConnectionStatusStyle, detail: String?) -> some View {
        HStack(spacing: 4) {
            Image(systemName: style.symbol).foregroundStyle(style.tint)
            if showsTitle { Text(style.title) }
        }
        .help(showsDetailInHelp ? (detail.map { style.title + "\n" + $0 } ?? style.title) : style.title)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(style.title)
    }
}

/// Above the host form: status, Test and Connect (⌘↩). Patterns, Match blocks and hosts that are
/// not in the saved file pass `alias: nil`.
struct ConnectionBar: View {
    let model: AppModel
    let alias: String?
    var showsSaveHint = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            buttons
            if showsSaveHint {
                Text(String(localized: "SSH.connect.saveToConnect", defaultValue: "Bu host'a bağlanmak ya da test etmek için dosyayı kaydedin."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if alias != nil && model.store.hasUnsavedChanges {
                Text(String(localized: "SSH.connect.usesSavedFile", defaultValue: "Kaydedilmemiş değişiklikler var — Bağlan ve Test kaydedilmiş dosyayı kullanır."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private var buttons: some View {
        // One container for the neighbouring glass buttons, so they render together. Its spacing stays below
        // the row's 8 pt gap so the buttons don't merge at rest.
        GlassEffectContainer(spacing: 4) {
            row
        }
        // The status chip fades in when a test starts and re-tints when the result arrives.
        .animation(reduceMotion ? .easeInOut(duration: 0.2) : .smooth(duration: 0.3), value: statusPhase)
    }

    private enum StatusPhase: Equatable {
        case running
        case finished(ConnectionStatus)
    }

    /// What the status capsule shows; drives the bar's animation.
    private var statusPhase: StatusPhase? {
        guard let alias else { return nil }
        if model.connectionTests.running.contains(alias) { return .running }
        return model.connectionTests.results[alias].map { .finished($0.status) }
    }

    private var row: some View {
        HStack {
            if let alias {
                let tests = model.connectionTests
                if tests.running.contains(alias) || tests.results[alias] != nil {
                    let tint = tests.running.contains(alias) ? Color.clear
                        : tests.results[alias].map { ConnectionStatusStyle.style(for: $0.status).tint } ?? .clear
                    ConnectionStatusBadge(model: tests, alias: alias, showsTitle: true, showsDetailInHelp: false)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        // A status chip, not a control: a tinted fill rather than glass.
                        .background(tint == .clear ? Color.primary.opacity(0.06) : tint.opacity(0.15), in: .capsule)
                        .transition(.opacity)
                }
                if let detail = model.connectionTests.results[alias]?.detail, !detail.isEmpty {
                    Text(verbatim: detail).font(.caption).foregroundStyle(.secondary).lineLimit(1).textSelection(.enabled)
                }
                if model.connectionTests.results[alias]?.status == .hostKeyChanged {
                    Button(String(localized: "SSH.action.removeKnownHost", defaultValue: "known_hosts Kaydını Sil…")) {
                        model.startHostKeyRemoval(alias: alias)
                    }
                    .buttonStyle(.adaptiveGlass)
                }
            }
            Spacer()
            if let alias {
                let isFavorite = model.memory.isFavorite(alias)
                let title = isFavorite ? String(localized: "SSH.favorite.remove", defaultValue: "Favorilerden Çıkar") : String(localized: "SSH.favorite.add", defaultValue: "Favorilere Ekle")
                Button { model.toggleFavorite(alias) } label: {
                    Image(systemName: isFavorite ? "star.fill" : "star").foregroundStyle(isFavorite ? .yellow : .primary)
                }
                .buttonStyle(.adaptiveGlass)
                .buttonBorderShape(.circle)
                .help(title)
                .accessibilityLabel(title)
            }
            Button(String(localized: "SSH.action.test", defaultValue: "Test Et")) {
                guard let alias else { return }
                Task { await model.test(alias: alias) }
            }
            .buttonStyle(.adaptiveGlass)
            .disabled(alias == nil || model.connectionTests.running.contains(alias ?? ""))
            Button(String(localized: "SSH.action.connect", defaultValue: "Bağlan")) {
                if let alias { Task { await model.connect(alias: alias) } }
            }
            .buttonStyle(.adaptiveGlassProminent)
            .help(String(localized: "SSH.action.connect.help", defaultValue: "Bağlan (⌘↩)"))
            .disabled(alias == nil || model.launchInFlight)
        }
    }
}
