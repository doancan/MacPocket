import AppKit

/// Apps a project folder can be opened in, among those installed.
package enum ProjectOpener: String, CaseIterable, Identifiable {
    case xcode = "com.apple.dt.Xcode"
    case visualStudioCode = "com.microsoft.VSCode"
    case cursor = "com.todesktop.230313mzl4w4u92"
    case zed = "dev.zed.Zed"
    case sublime = "com.sublimetext.4"
    case nova = "com.panic.Nova"
    case terminal = "com.apple.Terminal"
    case iTerm = "com.googlecode.iterm2"
    case ghostty = "com.mitchellh.ghostty"
    case warp = "dev.warp.Warp-Stable"

    package var id: String { rawValue }
    var isTerminal: Bool { [.terminal, .iTerm, .ghostty, .warp].contains(self) }

    /// Product names are not translated.
    package var name: String {
        switch self {
        case .xcode: "Xcode"
        case .visualStudioCode: "Visual Studio Code"
        case .cursor: "Cursor"
        case .zed: "Zed"
        case .sublime: "Sublime Text"
        case .nova: "Nova"
        case .terminal: "Terminal"
        case .iTerm: "iTerm2"
        case .ghostty: "Ghostty"
        case .warp: "Warp"
        }
    }

    var applicationURL: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: rawValue) }

    /// Looked up once per launch: a row's menu is built often, and installing an editor while MacPocket runs is rare.
    package static let installedEditors: [ProjectOpener] = allCases.filter { !$0.isTerminal && $0.applicationURL != nil }
    package static let installedTerminals: [ProjectOpener] = allCases.filter { $0.isTerminal && $0.applicationURL != nil }

    /// Opens the folder; `failed` gets a sentence to show when the app is gone or refuses it.
    @MainActor package func open(_ path: String, failed: @escaping @MainActor (String) -> Void) {
        let name = name
        guard let application = applicationURL else {
            failed(String(localized: "\(name) bulunamadı; kaldırılmış olabilir."))
            return
        }
        NSWorkspace.shared.open([URL(fileURLWithPath: path, isDirectory: true)], withApplicationAt: application,
                                configuration: NSWorkspace.OpenConfiguration()) { _, error in
            guard let error else { return }
            let text = String(localized: "\(name) ile açılamadı: \(error.localizedDescription)")
            Task { @MainActor in failed(text) }
        }
    }
}
