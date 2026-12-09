import Foundation

/// Folders software is installed in: a package manager's prefix, the shared install folders and the home folders
/// of version managers. Removing one takes the tool and everything it installed, so MacPocket only explains them.
public enum SystemDataInstallRoots {
    enum Kind: Equatable {
        case homebrew
        case macPorts
        /// Any other folder in `/opt` or `/usr/local`: installed software, whoever put it there.
        case sharedInstall
        case versionManager(String)

        var detail: String {
            switch self {
            case .homebrew: String(localized: "Homebrew kurulumu: brew ve onunla kurduğun tüm paketler. Silinirse hepsi gider.")
            case .macPorts: String(localized: "MacPorts kurulumu: port ve onunla kurduğun tüm paketler. Silinirse hepsi gider.")
            case .sharedInstall: String(localized: "Yazılımların kurulu olduğu klasör; silmek bu yazılımları ve onlara bağlı araçları bozar.")
            case .versionManager(let tool): String(localized: "\(tool) kurulumu: araç ve onunla kurduğun sürümler. Silinirse hepsi gider.")
            }
        }

        var hint: String {
            switch self {
            case .homebrew: String(localized: "Paketleri “brew uninstall” ve “brew cleanup” ile kaldır; klasörü bütün olarak silme.")
            case .macPorts: String(localized: "Paketleri “port uninstall” ile kaldır; klasörü bütün olarak silme.")
            case .sharedInstall: String(localized: "Buradaki yazılımı kendi kaldırıcısıyla ya da onu kuran paket yöneticisiyle kaldır.")
            case .versionManager: String(localized: "Sürümleri aracın kendi komutuyla kaldır; klasörü bütün olarak silme.")
            }
        }
    }

    /// The roots that discovery lists folders of; every folder directly in them is an install folder.
    static let sharedRoots = ["/opt", "/usr/local"]
    static let homebrewFolders: Set<String> = ["/opt/homebrew", "/usr/local/Homebrew", "/usr/local/Cellar", "/usr/local/Caskroom"]
    static let macPortsFolder = "/opt/local"
    /// Home folders a version manager installs its tool and every version it manages into.
    static let versionManagers: [String: String] = [
        ".rustup": "rustup", ".cargo": "Cargo", ".pyenv": "pyenv", ".rbenv": "rbenv", ".nodenv": "nodenv",
        ".nvm": "nvm", ".sdkman": "SDKMAN!", ".asdf": "asdf", ".volta": "Volta", ".jenv": "jenv", ".ghcup": "GHCup",
        ".juliaup": "juliaup", ".elan": "elan", ".opam": "opam", ".swiftly": "swiftly", ".dotnet": ".NET",
    ]

    /// What `path` is when it is an install folder, otherwise nil. `path` is canonical and absolute.
    static func kind(of path: String, home: String, systemRoot: URL) -> Kind? {
        func canonical(_ url: URL) -> String { existingCanonicalPath(url) ?? url.path }
        let parent = (path as NSString).deletingLastPathComponent
        let name = (path as NSString).lastPathComponent
        if parent == canonical(URL(fileURLWithPath: home)) { return versionManagers[name].map(Kind.versionManager) }
        for root in sharedRoots where parent == canonical(SystemDataCatalog.absoluteURL(root, systemRoot: systemRoot)) {
            let systemPath = root + "/" + name
            if homebrewFolders.contains(systemPath) { return .homebrew }
            return systemPath == macPortsFolder ? .macPorts : .sharedInstall
        }
        return nil
    }

    /// What a folder on this Mac is.
    static let liveKind: @Sendable (String) -> Kind? = { path in
        kind(of: path, home: NSHomeDirectory(), systemRoot: URL(fileURLWithPath: "/"))
    }

    /// The check the remover applies to every row: true for an install folder on this Mac.
    public static let live: @Sendable (String) -> Bool = { liveKind($0) != nil }

    /// `item` shown as an install folder, never offered, when one of its paths is one. A report saved by an
    /// older version can still offer such a folder for removal, archiving or compressing.
    static func shownOnly(_ item: SystemDataItem, kind: (String) -> Kind?) -> SystemDataItem {
        guard item.safety != .manual, let root = item.paths.lazy.compactMap(kind).first else { return item }
        return SystemDataItem(id: item.id, group: item.group, title: item.title, detail: root.detail, safety: .manual,
                              regeneration: .doesNotReturn, paths: item.paths, sizeBytes: item.sizeBytes, lastActivity: item.lastActivity,
                              action: .manual(hint: root.hint), busyBundleIDs: item.busyBundleIDs, sizeKnown: item.sizeKnown,
                              projectPath: item.projectPath)
    }
}
