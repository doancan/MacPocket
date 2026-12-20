import AppKit
import MacPocketCore
import MacPocketShared
import UniformTypeIdentifiers

extension HomebrewPopularLoader {
    /// formulae.brew.sh, with the last lists kept in `~/Library/Caches/<bundle identifier>`.
    package static let live = HomebrewPopularLoader(
        source: HomebrewAnalyticsHTTP(),
        cache: HomebrewPopularCache(directory: URL.cachesDirectory.appending(path: PocketIdentity.appBundleIdentifier, directoryHint: .isDirectory)))
}

/// The files around Homebrew that the Configuration section reads, and the one it writes. A test points it at a
/// temporary folder.
package struct HomebrewLocalFiles: Sendable {
    let home: String
    let read: @Sendable (String) -> String?
    /// Writes the whole file atomically, creating its folder (private to the person) when missing.
    let write: @Sendable (String, String) throws -> Void
    /// The folders a new login shell's `PATH` holds, worked out from its start-up files (never run).
    let loginPath: @Sendable () -> [String]
    /// The texts of the shell's start-up files, to see whether one sets `XDG_CONFIG_HOME`.
    let startupTexts: @Sendable () -> [String]

    static let startupFiles = [".zshenv", ".zprofile", ".zshrc", ".zlogin", ".bash_profile", ".bashrc", ".profile", ".config/fish/config.fish"]

    static let live: HomebrewLocalFiles = {
        let home = NSHomeDirectory()
        return HomebrewLocalFiles(
            home: home,
            read: { path in try? String(contentsOfFile: path, encoding: .utf8) },
            write: { path, text in
                // A linked file (kept with dotfiles) is written where it lives, and keeps its permissions: it may
                // hold a token.
                let target = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
                let manager = FileManager.default
                let mode = (try? manager.attributesOfItem(atPath: target))?[.posixPermissions] as? NSNumber
                try manager.createDirectory(atPath: (target as NSString).deletingLastPathComponent, withIntermediateDirectories: true,
                                            attributes: [.posixPermissions: 0o700])
                try text.write(toFile: target, atomically: true, encoding: .utf8)
                try manager.setAttributes([.posixPermissions: mode ?? NSNumber(value: 0o600)], ofItemAtPath: target)
            },
            loginPath: {
                let shell = ShellPath.Shell(loginShell: ProcessInfo.processInfo.environment["SHELL"])
                return ShellPath.analyze(home: home, shell: shell).entries.map(\.path)
            },
            startupTexts: {
                startupFiles.compactMap { try? String(contentsOfFile: home + "/" + $0, encoding: .utf8) }
            })
    }()
}

/// What the Configuration section shows, read together.
package struct HomebrewConfigurationSnapshot: Equatable {
    package let config: HomebrewConfig?
    package let analyticsEnabled: Bool?
    package let taps: [String]
    /// The text of each `brew.env` that exists.
    let environmentTexts: [HomebrewEnvironmentScope: String]
    package let environmentPaths: [HomebrewEnvironmentScope: String]
    package let shellFinding: HomebrewShellCheck.Finding
    /// A start-up file sets `XDG_CONFIG_HOME`; brew in that shell reads another user file.
    package let shellMovesUserFile: Bool
    /// Reads that failed, by what was read.
    package let problems: [String]

    package var effective: [String: HomebrewEnvironment.Value] { HomebrewEnvironment.effective(environmentTexts) }
    var userFilePath: String { environmentPaths[.user] ?? "" }
}

/// One `brew.env` change shown before it is written: the file and the exact lines.
package struct HomebrewEnvironmentEdit: Equatable, Identifiable {
    let setting: HomebrewSetting
    package let path: String
    package let removedLine: String?
    package let addedLine: String?
    let newText: String
    /// The same setting as a line for a shell's start-up file, to copy instead.
    package let exportLine: String?
    /// Another file also sets it; brew still reads that one when this line is gone.
    package let alsoSetIn: String?

    package var id: String { setting.key + (addedLine ?? "") }
}

extension HomebrewModel {
    // MARK: Discover

    /// Searches as the person types; a new query stops the one before it. The installed flags come from the lists.
    package func search(_ text: String) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            searchTask?.cancel()
            searchState = .idle
            return
        }
        guard let query = HomebrewSearchQuery.validated(trimmed) else {
            searchTask?.cancel()
            searchState = .invalid
            return
        }
        guard let client = currentClient else { return }
        // Coming back to Discover, or Return on the same query, redraws the same results instead of asking brew
        // again; the descriptions that read was still fetching are not stopped, and any it missed are read now.
        if case .results(let shown) = searchState, shown.query == query {
            await loadDiscoverDetails((shown.formulae + shown.casks).map(\.id))
            return
        }
        searchTask?.cancel()
        searchState = .searching(query)
        let installed = Set(inventory?.packages.map(\.id) ?? [])
        let task = Task { [weak self] in
            let state: SearchState
            do {
                state = .results(try await client.search(query, installed: installed))
            } catch HomebrewCommandError.cancelled {
                return
            } catch {
                state = .failed(error.localizedDescription)
            }
            guard !Task.isCancelled, let self, self.discoverQuery.trimmingCharacters(in: .whitespacesAndNewlines) == query else { return }
            self.searchState = state
            if case .results(let found) = state { await self.loadDiscoverDetails((found.formulae + found.casks).map(\.id)) }
        }
        searchTask = task
        await task.value
    }

    /// The popular list: the analytics (from the cache while it is a day old at most) narrowed to what brew can install
    /// here, then the descriptions of the packages shown. Coming back to Discover reads again only when the list shown
    /// is the saved one from a failed download or more than a day old; `force` downloads again (Refresh, Retry).
    package func loadPopular(force: Bool = false) async {
        guard let popularLoader, let client = currentClient else { return }
        let period = popularPeriod
        let previous = popularState
        if !force {
            switch previous {
            case .loading: return
            case .loaded(let fetchedAt, let stale):
                let age = now().timeIntervalSince(fetchedAt)
                if !stale, popularFailures.isEmpty, age >= 0, age < HomebrewPopularCache.maximumAge {
                    // The list is fresh, but leaving Discover may have stopped reading its descriptions.
                    await loadDiscoverDetails(HomebrewDiscover.popular(formulae: popular[.formula] ?? [], casks: popular[.cask] ?? [],
                                                                       filter: .all).map(\.id))
                    return
                }
            case .idle, .failed: break
            }
        }
        if case .loaded = previous {} else { popularState = .loading }
        async let formulaList = Self.result { () async throws(HomebrewPopularError) in try await popularLoader.load(.formula, period: period, force: force) }
        async let caskList = Self.result { () async throws(HomebrewPopularError) in try await popularLoader.load(.cask, period: period, force: force) }
        async let formulaNames = try? client.availableNames(.formula)
        async let caskNames = try? client.availableNames(.cask)
        let (formulae, casks, availableFormulae, availableCasks) = await (formulaList, caskList, formulaNames, caskNames)
        // Another period was chosen meanwhile: this answer is for a list that is no longer shown.
        guard period == popularPeriod else { return }
        let results: [HomebrewPackageKind: Result<HomebrewPopularLoader.Result, HomebrewPopularError>] = [.formula: formulae, .cask: casks]
        // Leaving Discover stops the download: what was shown stays, nothing is reported as a failure.
        if Task.isCancelled || results.values.contains(.failure(.cancelled)) {
            popularState = previous == .loading ? .idle : previous
            return
        }
        let loaded = results.values.compactMap { try? $0.get() }
        guard !loaded.isEmpty else {
            if case .failure(let error) = formulae { popularState = .failed(error.localizedDescription) }
            return
        }
        var counts: [HomebrewPackageID: Int] = [:]
        var failures: [HomebrewPackageKind: String] = [:]
        for (kind, result) in results {
            switch result {
            case .success(let read):
                for item in read.list.items { counts[item.id] = item.installs }
                // Without brew's own list the names are still valid ones; `brew info` drops any it does not know.
                let names = kind == .formula ? availableFormulae : availableCasks
                popular[kind] = names.map(read.list.available(in:)) ?? read.list.items
            case .failure(let error):
                popular[kind] = nil
                failures[kind] = error.localizedDescription
            }
        }
        installCounts = counts
        popularFailures = failures
        popularState = .loaded(fetchedAt: loaded.map(\.list.fetchedAt).min() ?? now(), stale: loaded.contains(where: \.isStale))
        let shown = HomebrewDiscover.popular(formulae: popular[.formula] ?? [], casks: popular[.cask] ?? [], filter: .all)
        await loadDiscoverDetails(shown.map(\.id))
    }

    /// Counts installs over another span: the list shown is dropped, the saved one of that span (or a download) replaces it.
    package func choosePopularPeriod(_ period: HomebrewAnalyticsPeriod) async {
        guard period != popularPeriod else { return }
        popularPeriod = period
        popular = [:]
        installCounts = [:]
        popularFailures = [:]
        popularState = .idle
        await loadPopular()
    }

    private static func result<Value: Sendable>(_ body: @Sendable () async throws(HomebrewPopularError) -> Value) async
        -> Result<Value, HomebrewPopularError> {
        do { return .success(try await body()) } catch { return .failure(error) }
    }

    /// Room for the popular list (two kinds of `HomebrewDiscover.popularPerKind`) and several searches.
    static let discoverDetailsLimit = 400

    /// Descriptions for Discover's rows, one `brew info` per kind for the ones not read yet. Installed packages are
    /// described by the installed list already. Rows without one still show; the inspector reads it again on demand.
    func loadDiscoverDetails(_ ids: [HomebrewPackageID]) async {
        guard let client = currentClient else { return }
        let installed = Set(inventory?.packages.map(\.id) ?? [])
        let missing = ids.filter { discoverDetails[$0] == nil && !installed.contains($0) }
        guard !missing.isEmpty else { return }
        if discoverDetails.count + missing.count > Self.discoverDetailsLimit {
            let popularIDs = HomebrewDiscover.popular(formulae: popular[.formula] ?? [], casks: popular[.cask] ?? [], filter: .all).map(\.id)
            let kept = Set(popularIDs + ids)
            discoverDetails = discoverDetails.filter { kept.contains($0.key) }
        }
        async let formulae = try? client.details(missing.filter { $0.kind == .formula }.map(\.name), kind: .formula)
        async let casks = try? client.details(missing.filter { $0.kind == .cask }.map(\.name), kind: .cask)
        for package in (await formulae ?? []) + (await casks ?? []) { discoverDetails[package.id] = package }
    }

    /// What Discover lists now: the search results while there is a query, otherwise the popular packages.
    package var discoverRows: [HomebrewDiscoverRow] {
        let ids: [HomebrewPackageID]
        if case .results(let found) = searchState, !discoverQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            ids = (found.formulae + found.casks).map(\.id)
        } else {
            ids = HomebrewDiscover.popular(formulae: popular[.formula] ?? [], casks: popular[.cask] ?? [], filter: discoverKind).map(\.id)
        }
        return HomebrewDiscover.rows(ids, installs: installCounts, details: discoverDetails, inventory: inventory, filter: discoverKind)
    }

    /// Reads `brew info` for one result; a second click on another result replaces it.
    package func showDetails(_ id: HomebrewPackageID) {
        lookupTask?.cancel()
        if let installed = inventory?.packages.first(where: { $0.id == id }) {
            lookup = .loaded(installed)
            return
        }
        if let known = discoverDetails[id] {
            lookup = .loaded(known)
            return
        }
        guard let client = currentClient else { return }
        lookup = .loading(id)
        lookupTask = Task { [weak self] in
            let state: Lookup
            do {
                state = .loaded(try await client.info(id))
            } catch HomebrewCommandError.cancelled {
                return
            } catch {
                state = .failed(id, error.localizedDescription)
            }
            guard !Task.isCancelled, let self, self.lookup?.id == id else { return }
            self.lookup = state
        }
    }

    package func closeDetails() {
        lookupTask?.cancel()
        lookup = nil
    }

    package func install(_ id: HomebrewPackageID) { perform(.install(id)) }

    /// Opens Kurulu on the package: its kind, every filter off, its name in the search.
    package func showInInstalled(_ id: HomebrewPackageID) {
        kind = id.kind
        requestFilter = .all
        installedSearch = id.name
        section = .installed
    }

    package func isInstalled(_ id: HomebrewPackageID) -> Bool { inventory?.packages.contains { $0.id == id } ?? false }

    // MARK: Configuration

    /// `brew config`, `brew analytics state`, `brew tap` and the `brew.env` files, read side by side.
    package func loadConfiguration() async {
        guard let client = currentClient else { return }
        guard !configurationLoading else {
            configurationReloadRequested = true
            return
        }
        configurationLoading = true
        defer { configurationLoading = false }
        repeat {
            configurationReloadRequested = false
            await readConfiguration(client)
        } while configurationReloadRequested
    }

    private func readConfiguration(_ client: HomebrewClient) async {
        async let config = Self.attempt { () async throws(HomebrewCommandError) in try await client.config() }
        async let analytics = Self.attempt { () async throws(HomebrewCommandError) in try await client.analyticsEnabled() }
        async let taps = Self.attempt { () async throws(HomebrewCommandError) in try await client.taps() }
        let prefix = summary?.prefix ?? ((client.executable as NSString).deletingLastPathComponent as NSString).deletingLastPathComponent
        let files = files
        let paths = Dictionary(uniqueKeysWithValues: HomebrewEnvironmentScope.allCases.map { ($0, $0.path(home: files.home, prefix: prefix)) })
        let texts = paths.compactMapValues { files.read($0) }
        let brewFolder = (client.executable as NSString).deletingLastPathComponent
        let finding = HomebrewShellCheck.finding(brewFolder: brewFolder, path: files.loginPath())
        let moves = HomebrewShellCheck.setsXDGConfigHome(files.startupTexts())
        let (configResult, analyticsResult, tapsResult) = await (config, analytics, taps)
        var problems: [String] = []
        for case .failure(let error) in [configResult.map { _ in () }, analyticsResult.map { _ in () }, tapsResult.map { _ in () }] {
            problems.append(error.localizedDescription)
        }
        configuration = (HomebrewConfigurationSnapshot(
            config: try? configResult.get(), analyticsEnabled: (try? analyticsResult.get()) ?? nil, taps: (try? tapsResult.get()) ?? [],
            environmentTexts: texts, environmentPaths: paths, shellFinding: finding, shellMovesUserFile: moves, problems: problems))
    }

    private static func attempt<Value: Sendable>(_ body: @Sendable () async throws(HomebrewCommandError) -> Value) async
        -> Result<Value, HomebrewCommandError> {
        do { return .success(try await body()) } catch { return .failure(error) }
    }

    /// Prepares setting `setting` to `value` (nil: back to Homebrew's default) in the person's `brew.env`; nothing
    /// is written until `confirmEnvironmentEdit`.
    package func proposeSetting(_ setting: HomebrewSetting, value: String?) {
        guard let configuration else { return }
        if let value, setting.validated(value) == nil {
            notice = Notice(text: String(localized: "Bu değer Homebrew ayarına yazılamaz."), tone: .warning)
            return
        }
        let path = configuration.userFilePath
        let old = configuration.environmentTexts[.user] ?? ""
        let oldValue = HomebrewEnvironment.values(old)[setting.key]
        guard oldValue != value else {
            // The switch shows what brew uses; that comes from another brew.env, which MacPocket does not change.
            if let other = configuration.effective[setting.key], other.scope != .user {
                let file = configuration.environmentPaths[other.scope] ?? ""
                notice = Notice(text: String(localized: "Bu ayar \(file) dosyasında; MacPocket o dosyayı değiştirmez."), tone: .warning)
            }
            return
        }
        let others = configuration.environmentTexts.filter { $0.key != .user && HomebrewEnvironment.values($0.value)[setting.key]?.isEmpty == false }
        environmentEdit = HomebrewEnvironmentEdit(
            setting: setting, path: path, removedLine: oldValue.map { setting.key + "=" + $0 }, addedLine: value.map { setting.key + "=" + $0 },
            newText: HomebrewEnvironment.setting(setting.key, to: value, in: old),
            exportLine: value.map { "export " + setting.key + "=" + ($0.contains(" ") ? "'" + $0 + "'" : $0) },
            alsoSetIn: value == nil ? others.keys.sorted { $0.rawValue < $1.rawValue }.first.flatMap { configuration.environmentPaths[$0] } : nil)
    }

    /// Writes the line the person saw, then reads the files again.
    package func confirmEnvironmentEdit(_ edit: HomebrewEnvironmentEdit) async {
        environmentEdit = nil
        // The file may have changed since the preview; the edit is made again on what is there now.
        let current = files.read(edit.path) ?? ""
        let text = HomebrewEnvironment.setting(edit.setting.key, to: edit.addedLine.map { String($0.dropFirst(edit.setting.key.count + 1)) }, in: current)
        do {
            try files.write(edit.path, text)
            notice = Notice(text: String(localized: "Homebrew ayarı kaydedildi. Bir sonraki brew komutunda geçerli olur."), tone: .success)
        } catch {
            notice = Notice(text: String(localized: "Ayar dosyası yazılamadı: \(error.localizedDescription)"), tone: .warning)
        }
        await loadConfiguration()
    }

    /// Adds a tap by its `owner/repo` name; anything else is refused before brew sees it.
    package func addTap(_ text: String) -> Bool {
        let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard HomebrewNames.isTap(name) else {
            notice = Notice(text: String(localized: "Depo adı kullanıcı/depo biçiminde olmalı (ör. owner/tools)."), tone: .warning)
            return false
        }
        perform(.tap(name))
        return true
    }

    package func confirmUntap(_ name: String) {
        untapCandidate = nil
        perform(.untap(name))
    }

    package func setAnalytics(_ enabled: Bool) { perform(.analytics(enabled: enabled)) }

    // MARK: Brewfile

    /// `brew bundle dump`, saved where the person chooses.
    package func exportBrewfile() async {
        guard let client = currentClient, !exportingBrewfile else { return }
        exportingBrewfile = true
        defer { exportingBrewfile = false }
        let text: String
        do { text = try await client.brewfile() } catch .cancelled { return } catch {
            notice = Notice(text: String(localized: "Brewfile oluşturulamadı: \(error.localizedDescription)"), tone: .warning)
            return
        }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Brewfile"
        panel.allowedContentTypes = [.plainText]
        panel.allowsOtherFileTypes = true
        panel.isExtensionHidden = false
        panel.message = String(localized: "Kurulu formül, cask ve depoların listesi. Başka bir Mac’te brew bundle ile kurulur.")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
            notice = Notice(text: String(localized: "Brewfile kaydedildi."), tone: .success)
        } catch {
            notice = Notice(text: String(localized: "Brewfile kaydedilemedi: \(error.localizedDescription)"), tone: .warning)
        }
    }
}
