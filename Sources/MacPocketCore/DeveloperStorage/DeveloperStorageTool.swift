import Foundation

/// Where a tool reads its storage location from. Each tool is moved through its own setting, never a symlink
/// (ADR 0014).
public enum DeveloperStorageSetting: Equatable, Sendable {
    /// A key in another app's preferences (`defaults`); written only while that app is not running.
    case preference(domain: String, key: String)
    /// A key in Go's environment file, written with `go env -w` and removed with `go env -u`.
    case goEnvironment(String)
    /// A key in `~/.npmrc`.
    case npmConfig(String)
    /// An environment variable, delivered through the login job and the managed `~/.zshenv` block.
    case environment(String)
    /// No setting MacPocket writes; the page explains the step in the tool's own settings.
    case guided
}

/// A developer tool whose data can live on another volume.
public enum DeveloperStorageTool: String, Codable, CaseIterable, Sendable, Identifiable {
    case xcodeDerivedData
    case xcodeArchives
    case xcodeCompilationCache
    case goBuildCache
    case goModuleCache
    case npmCache
    case homebrewCache
    case huggingFaceHub
    case ollamaModels
    case playwrightBrowsers
    case torchHome
    case gradleUserHome
    case docker

    public var id: String { rawValue }

    public static let xcodeDomain = "com.apple.dt.Xcode"

    public var title: String {
        switch self {
        case .xcodeDerivedData: String(localized: "Xcode DerivedData")
        case .xcodeArchives: String(localized: "Xcode Arşivleri")
        case .xcodeCompilationCache: String(localized: "Xcode Derleme Önbelleği")
        case .goBuildCache: String(localized: "Go derleme önbelleği")
        case .goModuleCache: String(localized: "Go modülleri")
        case .npmCache: String(localized: "npm önbelleği")
        case .homebrewCache: String(localized: "Homebrew indirmeleri")
        case .huggingFaceHub: String(localized: "Hugging Face modelleri")
        case .ollamaModels: String(localized: "Ollama modelleri")
        case .playwrightBrowsers: String(localized: "Playwright tarayıcıları")
        case .torchHome: String(localized: "PyTorch önbelleği")
        case .gradleUserHome: String(localized: "Gradle")
        case .docker: String(localized: "Docker disk görüntüsü")
        }
    }

    public var setting: DeveloperStorageSetting {
        switch self {
        case .xcodeDerivedData: .preference(domain: Self.xcodeDomain, key: "IDECustomDerivedDataLocation")
        case .xcodeArchives: .preference(domain: Self.xcodeDomain, key: "IDECustomDistributionArchivesLocation")
        case .xcodeCompilationCache: .preference(domain: Self.xcodeDomain, key: "IDECustomCompilationCacheLocation")
        case .goBuildCache: .goEnvironment("GOCACHE")
        case .goModuleCache: .goEnvironment("GOMODCACHE")
        case .npmCache: .npmConfig("cache")
        case .homebrewCache: .environment("HOMEBREW_CACHE")
        case .huggingFaceHub: .environment("HF_HUB_CACHE")
        case .ollamaModels: .environment("OLLAMA_MODELS")
        case .playwrightBrowsers: .environment("PLAYWRIGHT_BROWSERS_PATH")
        case .torchHome: .environment("TORCH_HOME")
        case .gradleUserHome: .environment("GRADLE_USER_HOME")
        case .docker: .guided
        }
    }

    /// The folder this tool gets under `<volume>/MacPocket Developer`.
    public var folderName: String {
        switch self {
        case .xcodeDerivedData: "Xcode DerivedData"
        case .xcodeArchives: "Xcode Archives"
        case .xcodeCompilationCache: "Xcode Compilation Cache"
        case .goBuildCache: "Go Build Cache"
        case .goModuleCache: "Go Modules"
        case .npmCache: "npm"
        case .homebrewCache: "Homebrew"
        case .huggingFaceHub: "Hugging Face Hub"
        case .ollamaModels: "Ollama Models"
        case .playwrightBrowsers: "Playwright"
        case .torchHome: "PyTorch"
        case .gradleUserHome: "Gradle"
        case .docker: "Docker"
        }
    }

    /// The tool rebuilds or downloads this data again on its own, so it can be switched without copying.
    public var isRebuildable: Bool {
        switch self {
        case .xcodeDerivedData, .xcodeCompilationCache, .goBuildCache, .npmCache, .homebrewCache: true
        case .xcodeArchives, .goModuleCache, .huggingFaceHub, .ollamaModels, .playwrightBrowsers, .torchHome, .gradleUserHome, .docker: false
        }
    }

    /// Read and written on every build step; a slow drive makes every build slower.
    public var isLatencySensitive: Bool {
        self == .xcodeDerivedData || self == .xcodeCompilationCache
    }

    /// Processes that hold this data open or rewrite the setting; nothing moves while one runs. Xcode's build
    /// services are left out: Xcode Service keeps them alive for weeks after Xcode quits, and a build they run
    /// mid-copy is caught by the copy's before-and-after check.
    public var ownerProcessNames: Set<String> {
        switch self {
        case .xcodeDerivedData, .xcodeArchives, .xcodeCompilationCache:
            ["Xcode", "xcodebuild"]
        case .goBuildCache, .goModuleCache: ["go", "gopls"]
        case .npmCache: ["npm", "npx"]
        case .homebrewCache: ["brew"]
        case .ollamaModels: ["ollama", "Ollama"]
        case .gradleUserHome: ["gradle", "GradleDaemon"]
        case .huggingFaceHub, .playwrightBrowsers, .torchHome: []
        case .docker: ["Docker", "com.docker.backend", "com.docker.virtualization"]
        }
    }

    /// One sentence on what deleting the old copy on the Mac costs, with the old copy's size: from then on the only
    /// copy is on the external drive, and while it is unplugged the tool starts from nothing.
    public func oldCopyLossWarning(size: String) -> String {
        switch self {
        case .xcodeDerivedData: String(localized: "Disk takılı değilken her proje sıfırdan derlenir (\(size) yeniden oluşur).")
        case .xcodeArchives:
            String(localized: "Arşivler (\(size)) yalnız harici diskte kalır; disk kaybolursa dSYM'ler silinir ve eski çökme raporları çözülemez.")
        case .xcodeCompilationCache: String(localized: "Disk takılı değilken derleme önbelleği (\(size)) yeniden oluşur; ilk build'ler yavaşlar.")
        case .goBuildCache: String(localized: "Disk takılı değilken Go paketleri yeniden derlenir (\(size)).")
        case .goModuleCache, .npmCache, .homebrewCache, .gradleUserHome:
            String(localized: "Disk takılı değilken \(size) indirme yeniden yapılır.")
        case .huggingFaceHub, .ollamaModels, .torchHome:
            String(localized: "Modeller (\(size)) yalnız harici diskte kalır; disk takılı değilken yeniden indirilmeleri gerekir.")
        case .playwrightBrowsers: String(localized: "Disk takılı değilken tarayıcılar (\(size)) yeniden indirilir.")
        case .docker: String(localized: "Docker verisi Docker'ın kendi ayarlarından yönetilir.")
        }
    }

    /// Environment variables that, set in the person's own shell files, win over the setting MacPocket writes.
    public var overridingVariables: [String] {
        switch setting {
        case .environment(let name), .goEnvironment(let name): [name]
        case .npmConfig(let key): ["npm_config_\(key)", "NPM_CONFIG_\(key.uppercased())"]
        case .preference, .guided: []
        }
    }

    /// Variables that decide the tool's default location; they matter only while its own setting is not set.
    public var locationVariables: [String] {
        switch self {
        case .huggingFaceHub: ["HF_HOME", "XDG_CACHE_HOME"]
        case .torchHome: ["XDG_CACHE_HOME"]
        case .goModuleCache: ["GOPATH"]
        default: []
        }
    }

    /// Changing the setting has no effect on a running copy of the tool; the page says to restart it.
    public var needsRestartNote: Bool { self == .ollamaModels }

    /// Xcode's own data: Xcode reads these locations when it opens, so it uses the new folder after a relaunch.
    public var belongsToXcode: Bool {
        switch self {
        case .xcodeDerivedData, .xcodeArchives, .xcodeCompilationCache: true
        default: false
        }
    }

    /// Folders inside the old location that are deleted once the person confirms. Nil means the whole folder.
    /// Gradle keeps `gradle.properties` and init scripts in the same folder as its caches; those stay.
    public var oldCopyRemovableSubpaths: [String]? {
        self == .gradleUserHome ? ["caches", "wrapper", "native", "jdks", "daemon"] : nil
    }

    /// Moving DerivedData carries the compilation cache along, which lives inside it unless set apart.
    public var travelsWith: DeveloperStorageTool? {
        self == .xcodeCompilationCache ? .xcodeDerivedData : nil
    }

    /// The tool's location when its setting is not set.
    public func defaultLocation(_ context: DeveloperStorageContext) -> String {
        let home = context.home
        let cache = context.variable("XDG_CACHE_HOME") ?? home + "/.cache"
        switch self {
        case .xcodeDerivedData: return home + "/Library/Developer/Xcode/DerivedData"
        case .xcodeArchives: return home + "/Library/Developer/Xcode/Archives"
        case .xcodeCompilationCache:
            let derivedData = context.currentValues[.xcodeDerivedData] ?? Self.xcodeDerivedData.defaultLocation(context)
            return derivedData + "/CompilationCache.noindex"
        case .goBuildCache: return home + "/Library/Caches/go-build"
        case .goModuleCache:
            // Go refuses a relative GOPATH entry, so only an absolute one decides the location.
            let gopath = [context.variable("GOPATH"), context.goEnvironmentPath].lazy.compactMap { $0 }.first { $0.hasPrefix("/") }
            let firstPath = gopath?.split(separator: ":").first.map(String.init)
            return (firstPath ?? home + "/go") + "/pkg/mod"
        case .npmCache: return home + "/.npm"
        case .homebrewCache: return home + "/Library/Caches/Homebrew"
        case .huggingFaceHub:
            let hfHome = context.variable("HF_HOME") ?? cache + "/huggingface"
            return hfHome + "/hub"
        case .ollamaModels: return home + "/.ollama/models"
        case .playwrightBrowsers: return home + "/Library/Caches/ms-playwright"
        case .torchHome: return cache + "/torch"
        case .gradleUserHome: return home + "/.gradle"
        case .docker: return home + "/Library/Containers/com.docker.docker/Data/vms/0/data"
        }
    }

    /// Paths whose presence shows the tool is installed or has data. Any one of them is enough.
    public func detectionPaths(_ context: DeveloperStorageContext) -> [String] {
        let home = context.home
        let location = defaultLocation(context)
        switch self {
        case .xcodeDerivedData, .xcodeArchives, .xcodeCompilationCache:
            return ["/Applications/Xcode.app", "/Applications/Xcode-beta.app", location]
        case .goBuildCache, .goModuleCache:
            return ["/opt/homebrew/bin/go", "/usr/local/bin/go", "/usr/local/go/bin/go", location]
        case .npmCache: return ["/opt/homebrew/bin/npm", "/usr/local/bin/npm", home + "/.nvm", location]
        case .homebrewCache: return ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"]
        case .ollamaModels: return ["/Applications/Ollama.app", "/opt/homebrew/bin/ollama", "/usr/local/bin/ollama", location]
        case .docker: return ["/Applications/Docker.app"]
        case .huggingFaceHub, .playwrightBrowsers, .torchHome, .gradleUserHome: return [location]
        }
    }

}

/// What the location rules need from the machine, gathered at the edge so the rules stay pure.
public struct DeveloperStorageContext: Sendable {
    public let home: String
    /// The environment MacPocket was started with (launchd's session environment).
    public let environment: [String: String]
    /// Explicit values read from each tool's setting; absent when the setting is not set.
    public let currentValues: [DeveloperStorageTool: String]
    /// Variables the person's own shell files set, with the file that sets them.
    public let shellVariables: [String: String]
    /// Values those files give with certainty (see `DeveloperShellFiles.Scan.values`).
    public let shellValues: [String: String]
    /// Shell files that exist but could not be read.
    public let unreadableShellFiles: [String]
    /// GOPATH from Go's own environment file; Go uses it when the environment does not set one.
    public let goEnvironmentPath: String?

    public init(home: String, environment: [String: String] = [:], currentValues: [DeveloperStorageTool: String] = [:],
                shellVariables: [String: String] = [:], shellValues: [String: String] = [:], unreadableShellFiles: [String] = [],
                goEnvironmentPath: String? = nil) {
        self.home = home
        self.environment = environment
        self.currentValues = currentValues
        self.shellVariables = shellVariables
        self.shellValues = shellValues
        self.unreadableShellFiles = unreadableShellFiles
        self.goEnvironmentPath = goEnvironmentPath
    }

    /// A variable as the person's shells see it: their shell files first, then MacPocket's own environment.
    public func variable(_ name: String) -> String? {
        [shellValues[name], environment[name]].lazy.compactMap { $0 }.first { !$0.isEmpty }
    }

    /// The tool's variables that shell files could set: its own, and those that move its default location
    /// while its setting is not set.
    func shellRelevantVariables(of tool: DeveloperStorageTool) -> [String] {
        tool.overridingVariables + (currentValues[tool] == nil ? tool.locationVariables : [])
    }

    /// The shell file that sets one of the tool's variables, if any.
    public func shellFile(overriding tool: DeveloperStorageTool) -> String? {
        shellRelevantVariables(of: tool).lazy.compactMap { shellVariables[$0] }.first
    }

    /// Where the tool writes today: a value the shell files set for its own variable, its explicit setting, or
    /// its default.
    public func currentLocation(of tool: DeveloperStorageTool) -> String {
        tool.overridingVariables.lazy.compactMap { shellValues[$0] }.first ?? currentValues[tool] ?? tool.defaultLocation(self)
    }
}
