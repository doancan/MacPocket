import Combine
import Foundation
import MacPocketCore
import MapKit

@MainActor
@Observable
final class WeatherService {
    static let shared = WeatherService()
    private static let locationKey = "MacPocket.weather.location"
    private static let basketKey = "MacPocket.weather.sources"
    /// No source is asked again sooner than this, however the refresh was triggered.
    private static let minimumAttemptSpacing: TimeInterval = 60
    /// A fetch that was dropped (source switched, module toggled) still holds its source back this long, so quick
    /// switching cannot hammer a provider; after that the source loads at once instead of waiting out the minute.
    private static let droppedFetchCooldown: TimeInterval = 5
    private(set) var location: WeatherLocation?
    private(set) var snapshot: WeatherSnapshot?
    private(set) var loading = false
    private(set) var error: String?
    /// The sources shown and the active one. A different active source, chosen here or by Settings › Import or Reset,
    /// drops the forecast and fetches the new source's.
    private(set) var basket: WeatherBasket {
        didSet { if basket.active != oldValue.active { invalidate(); refresh() } }
    }
    private(set) var configuredKeys: Set<WeatherSource>
    private(set) var credentialError: String?
    private(set) var nextRefreshAt: Date?
    /// Automatic, metric or imperial; the forecast itself stays metric and is converted for display.
    var unitChoice: WeatherUnitChoice {
        didSet { if unitChoice != oldValue { defaults.set(unitChoice.rawValue, forKey: WeatherUnitChoice.defaultsKey) } }
    }
    /// The units every weather surface shows, from the choice and the region (read when shown, so a region change
    /// applies at the next redraw).
    var units: WeatherUnits { WeatherUnits.resolve(unitChoice, locale: .current) }
    private let defaults: UserDefaults
    private let credentials: any WeatherCredentialStoring
    private let client: @Sendable (WeatherSource, WeatherLocation, String, String?) async throws -> WeatherSnapshot
    private let now: () -> Date
    private struct CacheKey: Hashable {
        let source: WeatherSource, locationID: String, zone: String, name: String
    }
    @ObservationIgnored private var cache: [CacheKey: WeatherSnapshot] = [:]
    @ObservationIgnored private var attempts: [CacheKey: Date] = [:]
    @ObservationIgnored private var failures: [CacheKey: Int] = [:]
    @ObservationIgnored private var enabled = false
    @ObservationIgnored private var refreshTimer: Task<Void, Never>?
    @ObservationIgnored private var fetch: Task<Void, Never>?
    @ObservationIgnored private var fetchKey: CacheKey?
    #if DEBUG
    @ObservationIgnored private let moduleProbe = ModuleServiceProbe("WeatherService")
    var moduleDiagnosticResources: [String: Int] {
        ["refreshTimer": refreshTimer == nil ? 0 : 1, "cachedForecasts": cache.count, "attempts": attempts.count]
    }
    #endif
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var basketObserver: AnyCancellable?
    init(defaults: UserDefaults = .standard, credentials: any WeatherCredentialStoring = WeatherKeychainStore(),
         now: @escaping () -> Date = Date.init,
         client: @escaping @Sendable (WeatherSource, WeatherLocation, String, String?) async throws -> WeatherSnapshot = {
            try await WeatherProviderClient.fetch(source: $0, location: $1, language: $2, apiKey: $3)
         }) {
        self.defaults = defaults
        self.credentials = credentials
        self.client = client
        self.now = now
        let stored = defaults.data(forKey: Self.locationKey).flatMap { try? JSONDecoder().decode(WeatherLocation.self, from: $0) }
        let restoredLocation = stored.flatMap { $0.isValid ? $0 : nil }
        basket = .restored(defaults.data(forKey: Self.basketKey))
        configuredKeys = Set(WeatherSource.catalog.filter { $0.requiresAPIKey && credentials.contains($0) })
        location = restoredLocation
        unitChoice = WeatherUnitChoice(stored: defaults.string(forKey: WeatherUnitChoice.defaultsKey))
        // Follows Settings › Import and Reset, so the next change does not save the older sources over them.
        basketObserver = DefaultsKeyObserver.shared.follow([Self.basketKey], in: defaults, into: self, \.basket,
                                                           load: { .restored($0.data(forKey: WeatherService.basketKey)) })
    }

    var activeSource: WeatherSource { basket.active }
    func include(_ source: WeatherSource, included: Bool) {
        basket.include(source, included: included)
        persistBasket()
    }
    func selectSource(_ source: WeatherSource) {
        guard activeSource != source else { return }
        basket.select(source)
        persistBasket()
    }
    private func persistBasket() {
        if let data = try? JSONEncoder().encode(basket) { defaults.set(data, forKey: Self.basketKey) }
    }
    @discardableResult func saveKey(_ value: String?, for source: WeatherSource) -> Bool {
        guard source.requiresAPIKey else { return false }
        do {
            let validated = try value.map { try WeatherSourceError.validatedKey($0) }
            try credentials.save(validated, for: source)
            if validated == nil { configuredKeys.remove(source) } else { configuredKeys.insert(source) }
            cache = cache.filter { $0.key.source != source }
            attempts = attempts.filter { $0.key.source != source }
            failures = failures.filter { $0.key.source != source }
            credentialError = nil
            if activeSource == source { invalidate(); refresh() }
            return true
        } catch { credentialError = error.localizedDescription
        return false }
    }
    private func invalidate() {
        generation = UUID()
        cancelFetch()
        refreshTimer?.cancel()
        snapshot = nil
        error = nil
        nextRefreshAt = nil
    }

    func setEnabled(_ enabled: Bool) {
        guard self.enabled != enabled else { return }
        self.enabled = enabled
        refreshTimer?.cancel()
        refreshTimer = nil
        if !enabled { generation = UUID(); cancelFetch(); return }
        refresh()
    }

    /// Stops the fetch in flight. Its request is dropped, so it holds its source back only for the short cooldown,
    /// not for the whole minute with nothing to show.
    private func cancelFetch() {
        fetch?.cancel()
        if loading, let fetchKey {
            attempts[fetchKey] = now().addingTimeInterval(Self.droppedFetchCooldown - Self.minimumAttemptSpacing)
        }
        fetchKey = nil
        loading = false
    }

    /// With the weather module: no more fetching, and the forecasts kept in memory are let go. The place, the
    /// sources and the keys stay; switched on again, the module fetches anew.
    func releaseForModuleStop() {
        setEnabled(false)
        invalidate()
        refreshTimer = nil
        fetch = nil
        cache = [:]
        attempts = [:]
        failures = [:]
    }

    /// No polling while idle: one cancellable wakeup at the next actual refresh deadline.
    private func scheduleRefresh(at date: Date) {
        refreshTimer?.cancel()
        refreshTimer = Task { [weak self] in
            let delay = max(1, date.timeIntervalSince(self?.now() ?? Date()))
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            guard !Task.isCancelled else { return }
            self?.refresh()
        }
    }

    func select(_ location: WeatherLocation) {
        guard location.isValid else { return }
        invalidate()
        self.location = location
        if let data = try? JSONEncoder().encode(location) { defaults.set(data, forKey: Self.locationKey) }
        refresh()
    }

    func refresh(manual: Bool = false) {
        guard enabled, !loading, let location else { return }
        let source = activeSource, date = now()
        let key = CacheKey(source: source, locationID: location.id, zone: location.timeZone, name: location.name)
        // No retry is planned this far ahead: the attempt was made before the Mac's clock was set back.
        if let attempt = attempts[key], attempt > date.addingTimeInterval(source.refreshInterval) {
            attempts[key] = nil
            cache[key] = nil
        }
        if let cached = cache[key], let deadline = cached.nextRefreshAt, deadline > date {
            snapshot = cached
            error = nil
            nextRefreshAt = deadline
            scheduleRefresh(at: deadline)
            return
        }
        if let attempt = attempts[key], date.timeIntervalSince(attempt) < Self.minimumAttemptSpacing {
            let retryAt = attempt.addingTimeInterval(Self.minimumAttemptSpacing)
            nextRefreshAt = retryAt
            scheduleRefresh(at: retryAt)
            return
        }
        let apiKey: String?
        do { apiKey = source.requiresAPIKey ? try credentials.read(source) : nil
            if source.requiresAPIKey { _ = try WeatherSourceError.validatedKey(apiKey) }
        } catch {
            self.error = error.localizedDescription
            // A locked keychain opens again without telling anyone; a key that is missing waits for the person.
            if error is WeatherCredentialError {
                scheduleRefresh(at: date.addingTimeInterval(WeatherRetry.delay(after: error, failures: 1, source: source)))
            }
            return
        }
        let token = generation
        loading = true
        error = nil
        attempts[key] = date
        fetchKey = key
        nextRefreshAt = date.addingTimeInterval(Self.minimumAttemptSpacing)
        let client = client
        fetch = Task { [weak self] in
            do {
                let language = Bundle.main.preferredLocalizations.first?.hasPrefix("en") == true ? "en" : "tr"
                var result = try await client(source, location, language, apiKey)
                guard let self, self.generation == token, !Task.isCancelled else { return }
                result.source = source
                let refreshAt = max(result.nextRefreshAt ?? .distantPast, date.addingTimeInterval(source.refreshInterval))
                result.nextRefreshAt = refreshAt
                self.cache[key] = result
                self.failures[key] = nil
                self.snapshot = result
                self.loading = false
                self.fetchKey = nil
                self.nextRefreshAt = refreshAt
                self.scheduleRefresh(at: refreshAt)
            } catch {
                guard let self, self.generation == token, !Task.isCancelled else { return }
                self.loading = false
                self.fetchKey = nil
                self.error = error.localizedDescription
                let failureCount = (self.failures[key] ?? 0) + 1
                self.failures[key] = failureCount
                let retryAt = self.now().addingTimeInterval(WeatherRetry.delay(after: error, failures: failureCount, source: source))
                self.nextRefreshAt = retryAt
                self.attempts[key] = retryAt.addingTimeInterval(-Self.minimumAttemptSpacing)
                self.scheduleRefresh(at: retryAt)
            }
        }
    }

    /// Nothing to show and nothing failed: the source is held back for a moment and loads by itself at `nextRefreshAt`.
    var isWaitingToLoad: Bool {
        enabled && location != nil && snapshot == nil && !loading && error == nil && nextRefreshAt != nil
    }

    var canRefresh: Bool {
        canRefresh(at: now())
    }
    func canRefresh(at date: Date) -> Bool {
        enabled && location != nil && !loading && date >= (nextRefreshAt ?? .distantPast)
            && (!activeSource.requiresAPIKey || configuredKeys.contains(activeSource))
    }
}

/// Place lookup needs a search phrase, not permission to read the user's current location.
@MainActor
enum WeatherLocationSearch {
    static func find(_ query: String) async throws -> [WeatherLocation] {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        request.resultTypes = .address
        let response = try await MKLocalSearch(request: request).start()
        try Task.checkCancellation()
        var seen = Set<String>()
        return response.mapItems.compactMap { item in
            let coordinate = item.location.coordinate
            let location = WeatherLocation(name: item.address?.fullAddress ?? item.name ?? query,
                                           latitude: coordinate.latitude, longitude: coordinate.longitude,
                                           timeZone: item.timeZone?.identifier ?? TimeZone.current.identifier,
                                           city: item.addressRepresentations?.cityName)
            return location.isValid && seen.insert(location.id).inserted ? location : nil
        }.prefix(6).map { $0 }
    }
}
