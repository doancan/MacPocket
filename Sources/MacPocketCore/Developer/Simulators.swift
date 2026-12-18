import Foundation

/// One iOS, iPadOS, watchOS, tvOS or visionOS simulator device in the standard device set.
public struct SimulatorDevice: Identifiable, Equatable, Sendable {
    public enum Family: String, Sendable {
        case iPhone, iPad, watch, tv, vision, other

        /// From `com.apple.CoreSimulator.SimDeviceType.iPhone-18-Pro` and the like.
        init(deviceType: String) {
            let name = deviceType.split(separator: ".").last.map(String.init)?.lowercased() ?? ""
            self = if name.hasPrefix("iphone") { .iPhone }
            else if name.hasPrefix("ipad") { .iPad }
            else if name.hasPrefix("apple-watch") || name.hasPrefix("watch") { .watch }
            else if name.hasPrefix("apple-tv") { .tv }
            else if name.hasPrefix("apple-vision") || name.hasPrefix("vision") { .vision }
            else { .other }
        }
    }

    public let udid: String
    public let name: String
    public let family: Family
    public let runtimeIdentifier: String
    public let isBooted: Bool
    /// simctl reported "Shutdown". Only such a device is erased or deleted; any other or unknown state is left alone.
    public let isShutdown: Bool
    /// False when the device's runtime is no longer installed; it can never boot again.
    public let isAvailable: Bool
    /// The device's `data` folder; its parent is the device folder.
    public let dataPath: String
    /// Nil when simctl did not report a size.
    public let dataSizeBytes: Int64?
    public let lastUsed: Date?

    public var id: String { udid }
    public var deviceFolder: String { (dataPath as NSString).deletingLastPathComponent }

    public init(udid: String, name: String, family: Family, runtimeIdentifier: String, isBooted: Bool, isShutdown: Bool,
                isAvailable: Bool, dataPath: String, dataSizeBytes: Int64?, lastUsed: Date?) {
        self.udid = udid
        self.name = name
        self.family = family
        self.runtimeIdentifier = runtimeIdentifier
        self.isBooted = isBooted
        self.isShutdown = isShutdown
        self.isAvailable = isAvailable
        self.dataPath = dataPath
        self.dataSizeBytes = dataSizeBytes
        self.lastUsed = lastUsed
    }
}

/// The devices of one runtime, as the Simülatörler tab groups them.
public struct SimulatorRuntimeGroup: Identifiable, Equatable, Sendable {
    public let runtimeIdentifier: String
    public let name: String
    public let devices: [SimulatorDevice]

    public var id: String { runtimeIdentifier }
    public var totalBytes: Int64 { devices.reduce(0) { $0 + ($1.dataSizeBytes ?? 0) } }
}

/// Every device, grouped by runtime: newest runtime first, booted devices first inside a runtime, then by name.
public struct SimulatorInventory: Equatable, Sendable {
    public let groups: [SimulatorRuntimeGroup]

    public init(groups: [SimulatorRuntimeGroup]) { self.groups = groups }

    public var devices: [SimulatorDevice] { groups.flatMap(\.devices) }
    public var unavailable: [SimulatorDevice] { devices.filter { !$0.isAvailable } }
    public func device(_ udid: String) -> SimulatorDevice? { devices.first { $0.udid == udid } }

    /// Builds the inventory from the outputs of `simctl list devices -j` and `simctl list runtimes -j`.
    /// `lastUsedFallback` dates a device simctl did not date (older Xcode), from its device folder.
    public static func parse(devices deviceJSON: Data, runtimes runtimeJSON: Data?,
                             lastUsedFallback: (String) -> Date? = { _ in nil }) -> SimulatorInventory {
        let names = runtimeJSON.map(SystemDataParsers.simulatorRuntimeNames) ?? [:]
        let builds = runtimeJSON.map(SystemDataParsers.simulatorRuntimeBuilds) ?? [:]
        let devices = SystemDataParsers.simulatorDevices(deviceJSON).map { parsed in
            SimulatorDevice(udid: parsed.udid, name: parsed.name, family: .init(deviceType: parsed.deviceTypeIdentifier),
                            runtimeIdentifier: parsed.runtimeIdentifier, isBooted: parsed.isBooted, isShutdown: parsed.isShutdown,
                            isAvailable: parsed.isAvailable,
                            dataPath: parsed.dataPath, dataSizeBytes: parsed.dataPathSize > 0 ? parsed.dataPathSize : nil,
                            lastUsed: parsed.lastBooted ?? lastUsedFallback((parsed.dataPath as NSString).deletingLastPathComponent))
        }
        let groups = Dictionary(grouping: devices, by: \.runtimeIdentifier).map { runtime, devices in
            SimulatorRuntimeGroup(runtimeIdentifier: runtime, name: names[runtime] ?? runtimeName(fromIdentifier: runtime),
                                  devices: devices.sorted { lhs, rhs in
                                      if lhs.isBooted != rhs.isBooted { return lhs.isBooted }
                                      let order = lhs.name.localizedStandardCompare(rhs.name)
                                      return order == .orderedSame ? lhs.udid < rhs.udid : order == .orderedAscending
                                  })
        }
        return SimulatorInventory(groups: disambiguated(groups, builds: builds).sorted { lhs, rhs in
            let left = platformRank(lhs.runtimeIdentifier), right = platformRank(rhs.runtimeIdentifier)
            if left != right { return left < right }
            return lhs.name.compare(rhs.name, options: .numeric) == .orderedDescending
        })
    }

    /// Two runtimes of one version (different builds) would both read "iOS 27.2"; only those headings get the
    /// build (or, without one, the identifier's own suffix) appended.
    private static func disambiguated(_ groups: [SimulatorRuntimeGroup], builds: [String: String]) -> [SimulatorRuntimeGroup] {
        let repeated = Set(Dictionary(grouping: groups, by: \.name).filter { $1.count > 1 }.keys)
        return groups.map { group in
            guard repeated.contains(group.name) else { return group }
            let detail = builds[group.runtimeIdentifier] ?? group.runtimeIdentifier.split(separator: ".").last.map(String.init) ?? group.runtimeIdentifier
            return SimulatorRuntimeGroup(runtimeIdentifier: group.runtimeIdentifier, name: "\(group.name) (\(detail))", devices: group.devices)
        }
    }

    /// iOS first, then watchOS, tvOS and visionOS; anything else last.
    static func platformRank(_ runtimeIdentifier: String) -> Int {
        let platform = runtimeIdentifier.split(separator: ".").last?.split(separator: "-").first.map(String.init) ?? ""
        return ["iOS": 0, "watchOS": 1, "tvOS": 2, "xrOS": 3, "visionOS": 3][platform] ?? 4
    }

    /// `com.apple.CoreSimulator.SimRuntime.iOS-27-2` → `iOS 27.2`; the fallback when the runtime is not installed.
    static func runtimeName(fromIdentifier identifier: String) -> String {
        guard let last = identifier.split(separator: ".").last else { return identifier }
        let parts = last.split(separator: "-")
        guard let platform = parts.first, parts.count > 1, parts.dropFirst().allSatisfy({ Int($0) != nil }) else {
            return String(last)
        }
        return "\(platform) \(parts.dropFirst().joined(separator: "."))"
    }
}

/// An app installed on a booted simulator (`simctl listapps`).
public struct SimulatorApp: Identifiable, Equatable, Sendable {
    public let bundleID: String
    public let name: String
    /// Installed by the person, not shipped with the runtime.
    public let isUser: Bool
    public var id: String { bundleID }

    public init(bundleID: String, name: String, isUser: Bool) {
        self.bundleID = bundleID
        self.name = name
        self.isUser = isUser
    }

    /// Reads `simctl listapps <udid>`: an OpenStep property list keyed by bundle identifier. User apps first, then by
    /// name.
    public static func parseList(_ data: Data) -> [SimulatorApp] {
        guard let root = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any] else { return [] }
        return root.compactMap { key, value -> SimulatorApp? in
            guard let info = value as? [String: Any], SimulatorInput.isBundleID(key) else { return nil }
            let name = (info["CFBundleDisplayName"] as? String) ?? (info["CFBundleName"] as? String) ?? key
            return SimulatorApp(bundleID: key, name: name, isUser: (info["ApplicationType"] as? String) == "User")
        }
        .sorted { lhs, rhs in
            if lhs.isUser != rhs.isUser { return lhs.isUser }
            let order = lhs.name.localizedStandardCompare(rhs.name)
            return order == .orderedSame ? lhs.bundleID < rhs.bundleID : order == .orderedAscending
        }
    }
}

/// Checks what the person types before it reaches `simctl` as an argument.
public enum SimulatorInput {
    /// The APNs payload limit; the simulator accepts more, a real device would not.
    public static let maximumPushPayloadBytes = 4_096
    static let maximumURLLength = 2_048

    public enum PushPayloadProblem: Error, Equatable, Sendable {
        case notJSON
        case notAnObject
        case missingAPS
        case tooLarge(bytes: Int)
    }

    /// The URL trimmed, or nil when it has no scheme, contains whitespace or control characters, or could be read
    /// as an option.
    public static func url(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= maximumURLLength, !trimmed.hasPrefix("-"),
              !trimmed.unicodeScalars.contains(where: { CharacterSet.whitespacesAndNewlines.contains($0) || CharacterSet.controlCharacters.contains($0) }),
              let components = URLComponents(string: trimmed), let scheme = components.scheme, !scheme.isEmpty,
              scheme.first?.isLetter == true else { return nil }
        return trimmed
    }

    /// `com.example.App`: letters, digits, dots and hyphens, not starting with a hyphen or dot.
    public static func isBundleID(_ text: String) -> Bool {
        text.count <= 255 && text.range(of: #"^[A-Za-z0-9][A-Za-z0-9.\-]*$"#, options: .regularExpression) != nil
    }

    public static func isUDID(_ text: String) -> Bool { SystemDataParsers.isUUID(text) }

    /// The payload as compact JSON bytes, ready to write to the file `simctl push` reads.
    public static func pushPayload(_ text: String) -> Result<Data, PushPayloadProblem> {
        guard let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)) else { return .failure(.notJSON) }
        guard let dictionary = object as? [String: Any] else { return .failure(.notAnObject) }
        guard dictionary["aps"] is [String: Any] else { return .failure(.missingAPS) }
        guard let data = try? JSONSerialization.data(withJSONObject: dictionary, options: [.sortedKeys]) else { return .failure(.notJSON) }
        guard data.count <= maximumPushPayloadBytes else { return .failure(.tooLarge(bytes: data.count)) }
        return .success(data)
    }
}

/// What the Simülatörler tab can ask `simctl` to do with one device.
public enum SimulatorAction: Equatable, Sendable {
    case boot
    case shutdown
    case openURL(String)
    /// The payload file is written by `SimulatorController` and removed afterwards.
    case push(bundleID: String, payload: Data)
    /// Every privacy permission of one app, or of all apps when nil.
    case resetPrivacy(bundleID: String?)
    case overrideStatusBar
    case clearStatusBar
    /// A PNG of the screen, written to `path`.
    case screenshot(path: String)
    case appearance(dark: Bool)
    case setLocation(SimulatorLocation)
    case clearLocation
    case erase
    case delete

    /// Removes data for good; refused while the device is booted.
    public var isDestructive: Bool {
        switch self {
        case .erase, .delete: true
        default: false
        }
    }

    /// Needs a running device: simctl refuses these on a shut-down one.
    public var needsBootedDevice: Bool {
        switch self {
        case .shutdown, .openURL, .push, .resetPrivacy, .overrideStatusBar, .clearStatusBar, .screenshot, .appearance, .setLocation, .clearLocation: true
        case .boot, .erase, .delete: false
        }
    }

    var timeout: TimeInterval {
        switch self {
        case .boot, .shutdown, .erase, .delete: 120
        default: 30
        }
    }

    /// The `simctl` arguments. `payloadPath` is the file a push reads.
    func arguments(udid: String, payloadPath: String? = nil) -> [String] {
        switch self {
        case .boot: ["boot", udid]
        case .shutdown: ["shutdown", udid]
        case .openURL(let url): ["openurl", udid, url]
        case .push(let bundleID, _): ["push", udid, bundleID, payloadPath ?? ""]
        case .resetPrivacy(let bundleID): ["privacy", udid, "reset", "all"] + (bundleID.map { [$0] } ?? [])
        // The tidy status bar of Apple's own screenshots.
        case .overrideStatusBar:
            ["status_bar", udid, "override", "--time", "9:41", "--dataNetwork", "wifi", "--wifiMode", "active", "--wifiBars", "3",
             "--cellularMode", "active", "--cellularBars", "4", "--batteryState", "charged", "--batteryLevel", "100"]
        case .clearStatusBar: ["status_bar", udid, "clear"]
        case .screenshot(let path): ["io", udid, "screenshot", "--type=png", path]
        case .appearance(let dark): ["ui", udid, "appearance", dark ? "dark" : "light"]
        case .setLocation(let location): ["location", udid, "set", location.argument]
        case .clearLocation: ["location", udid, "clear"]
        case .erase: ["erase", udid]
        case .delete: ["delete", udid]
        }
    }

    /// Arguments are checked here as well as in the UI, so nothing malformed ever reaches simctl.
    var hasValidArguments: Bool {
        switch self {
        case .openURL(let url): SimulatorInput.url(url) == url
        case .push(let bundleID, let payload): SimulatorInput.isBundleID(bundleID) && !payload.isEmpty
            && payload.count <= SimulatorInput.maximumPushPayloadBytes
        case .resetPrivacy(let bundleID): bundleID.map(SimulatorInput.isBundleID) ?? true
        case .screenshot(let path): SimulatorRecordingFile.isValidOutputPath(path) && (path as NSString).pathExtension == "png"
        case .setLocation(let location): SimulatorLocation(latitude: location.latitude, longitude: location.longitude) != nil
        default: true
        }
    }
}

/// A point on Earth for `simctl location set`.
public struct SimulatorLocation: Equatable, Sendable {
    public let latitude: Double
    public let longitude: Double

    /// Nil outside -90…90 and -180…180, or for a value that is not a number.
    public init?(latitude: Double, longitude: Double) {
        guard latitude.isFinite, longitude.isFinite, (-90...90).contains(latitude), (-180...180).contains(longitude) else { return nil }
        self.latitude = latitude
        self.longitude = longitude
    }

    /// `41.0082,28.9784` with a dot whatever the language, as simctl reads it.
    var argument: String {
        let style = FloatingPointFormatStyle<Double>(locale: Locale(identifier: "en_US_POSIX")).precision(.fractionLength(0...6)).grouping(.never)
        return latitude.formatted(style) + "," + longitude.formatted(style)
    }

    /// Reads what the person types: `41.0082, 28.9784`, `41,0082 28,9784` (a decimal comma, as Turkish writes it) or
    /// `41.0082 28.9784`. Nil when it is not two numbers in range.
    public static func parse(_ text: String) -> SimulatorLocation? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 64 else { return nil }
        let parts: [String]
        let words = trimmed.split(whereSeparator: { $0 == " " || $0 == ";" || $0 == "\t" }).map(String.init)
        if words.count == 2 {
            // Two words: each may carry a decimal comma, and a separating comma may hang on the first.
            parts = words.map { $0.hasSuffix(",") ? String($0.dropLast()) : $0 }.map { $0.replacingOccurrences(of: ",", with: ".") }
        } else if words.count == 1 || (words.count == 3 && words[1] == ",") {
            // One comma between two dotted numbers.
            let joined = words.joined()
            let pieces = joined.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
            guard pieces.count == 2 else { return nil }
            parts = pieces
        } else {
            return nil
        }
        let allowed = CharacterSet(charactersIn: "+-.0123456789")
        guard parts.count == 2, parts.allSatisfy({ !$0.isEmpty && $0.unicodeScalars.allSatisfy(allowed.contains) }),
              let latitude = Double(parts[0]), let longitude = Double(parts[1]) else { return nil }
        return SimulatorLocation(latitude: latitude, longitude: longitude)
    }
}

public enum SimulatorControlError: Error, Equatable, Sendable, LocalizedError {
    case toolMissing
    case timedOut
    case failed(String)
    case deviceBooted
    case deviceNotBooted
    /// Booting, shutting down, being created, or a state simctl did not name: not safe to erase or delete.
    case deviceBusy
    case deviceNotFound
    case invalidInput
    /// The device has no light and dark appearance (a watch or a TV).
    case appearanceUnsupported
    /// The task that waited for simctl was cancelled (the tab was left); not something to report.
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .toolMissing: String(localized: "simctl bulunamadı. Xcode’u kur ve bir kez aç.")
        case .timedOut: String(localized: "simctl zamanında yanıt vermedi.")
        // simctl's own reason (“No such app…”) is English text from the tool, shown after a localized sentence.
        case .failed(let detail): detail.isEmpty ? String(localized: "simctl işlemi tamamlayamadı.")
            : String(localized: "simctl işlemi tamamlayamadı: \(Self.firstLine(detail))")
        case .deviceBooted: String(localized: "Simülatör açık. Silmeden ya da sıfırlamadan önce kapat.")
        case .deviceNotBooted: String(localized: "Bunun için simülatörün açık olması gerekiyor.")
        case .deviceBusy: String(localized: "Simülatör şu an açılıyor ya da kapanıyor. Kapandığında yeniden dene.")
        case .deviceNotFound: String(localized: "Bu simülatör artık yok; liste yenilendi.")
        case .invalidInput: String(localized: "Girilen değer geçerli değil.")
        case .appearanceUnsupported: String(localized: "Bu simülatörün açık ve koyu görünümü yok.")
        case .cancelled: String(localized: "İşlem durduruldu.")
        }
    }

    static func firstLine(_ text: String) -> String {
        let line = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? text
        return line.count > 300 ? String(line.prefix(300)) + "…" : line
    }
}

/// Runs `xcrun simctl`. `Sendable`: it runs off the main thread.
public protocol SimctlRunning: Sendable {
    func run(_ arguments: [String], timeout: TimeInterval) async throws(SimulatorControlError) -> String
}

/// `xcrun simctl …` through `BoundedProcess`.
public struct XcrunSimctl: SimctlRunning {
    private let executable = "/usr/bin/xcrun"

    public init() {}

    public func run(_ arguments: [String], timeout: TimeInterval) async throws(SimulatorControlError) -> String {
        guard FileManager.default.isExecutableFile(atPath: executable) else { throw .toolMissing }
        let result: BoundedProcess.Result
        do {
            result = try await BoundedProcess.run(executable, ["simctl"] + arguments, timeout: timeout)
        } catch BoundedProcess.Failure.timedOut {
            throw .timedOut
        } catch BoundedProcess.Failure.cancelled {
            throw .cancelled
        } catch is CancellationError {
            throw .cancelled
        } catch {
            throw .failed(error.localizedDescription)
        }
        guard result.status == 0 else {
            // xcrun prints this when no Xcode or command line tools are selected.
            if result.errorOutput.contains("unable to find utility") { throw .toolMissing }
            throw .failed(result.errorOutput.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return result.output
    }
}

/// Lists simulators and acts on one. Every destructive action reads the device again at the moment it acts and
/// refuses a booted or vanished device, whatever the list on screen said.
public struct SimulatorController: Sendable {
    private let runner: any SimctlRunning
    private let lastUsedFallback: @Sendable (String) -> Date?
    private let temporaryDirectory: URL

    public init(runner: any SimctlRunning = XcrunSimctl(),
                lastUsedFallback: @escaping @Sendable (String) -> Date? = SimulatorController.deviceFolderDate,
                temporaryDirectory: URL = FileManager.default.temporaryDirectory) {
        self.runner = runner
        self.lastUsedFallback = lastUsedFallback
        self.temporaryDirectory = temporaryDirectory
    }

    /// When the device last changed: `device.plist` is rewritten on every boot and shutdown.
    public static let deviceFolderDate: @Sendable (String) -> Date? = { folder in
        (try? FileManager.default.attributesOfItem(atPath: (folder as NSString).appendingPathComponent("device.plist")))?[.modificationDate] as? Date
    }

    /// `runtimeNames: false` skips the second simctl call when only the devices' state matters.
    public func inventory(runtimeNames: Bool = true) async throws(SimulatorControlError) -> SimulatorInventory {
        let devices = try await runner.run(["list", "devices", "-j"], timeout: 20)
        // Runtime names only make the headings nicer; the list stands without them.
        let runtimes = runtimeNames ? try? await runner.run(["list", "runtimes", "-j"], timeout: 20) : nil
        return SimulatorInventory.parse(devices: Data(devices.utf8), runtimes: runtimes.map { Data($0.utf8) },
                                        lastUsedFallback: lastUsedFallback)
    }

    public func apps(on udid: String) async throws(SimulatorControlError) -> [SimulatorApp] {
        guard SimulatorInput.isUDID(udid) else { throw .invalidInput }
        return SimulatorApp.parseList(Data(try await runner.run(["listapps", udid], timeout: 30).utf8))
    }

    /// The data folder of an app on a booted device.
    public func dataContainer(of bundleID: String, on udid: String) async throws(SimulatorControlError) -> String {
        guard SimulatorInput.isUDID(udid), SimulatorInput.isBundleID(bundleID) else { throw .invalidInput }
        let path = try await runner.run(["get_app_container", udid, bundleID, "data"], timeout: 30)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard path.hasPrefix("/") else { throw .failed("") }
        return path
    }

    public func perform(_ action: SimulatorAction, on udid: String) async throws(SimulatorControlError) {
        guard SimulatorInput.isUDID(udid), action.hasValidArguments else { throw .invalidInput }
        if action.isDestructive || action.needsBootedDevice {
            guard let device = try await inventory(runtimeNames: false).device(udid) else { throw .deviceNotFound }
            if action.isDestructive && device.isBooted { throw .deviceBooted }
            if action.isDestructive && !device.isShutdown { throw .deviceBusy }
            if action.needsBootedDevice && !device.isBooted { throw .deviceNotBooted }
        }
        guard case .push(_, let payload) = action else {
            _ = try await runner.run(action.arguments(udid: udid), timeout: action.timeout)
            return
        }
        let file = temporaryDirectory.appendingPathComponent("macpocket-push-\(UUID().uuidString).json")
        do {
            try payload.write(to: file, options: [.atomic])
        } catch {
            throw .failed(error.localizedDescription)
        }
        defer { try? FileManager.default.removeItem(at: file) }
        _ = try await runner.run(action.arguments(udid: udid, payloadPath: file.path), timeout: action.timeout)
    }
}

extension SimulatorController {
    /// A screenshot in the current appearance, then one in the other, then the device's own appearance back, also
    /// when a step fails. `settle` gives the apps time to redraw after a switch.
    public func screenshotsInBothAppearances(on udid: String, lightPath: String, darkPath: String,
                                             settle: Duration = .seconds(1)) async throws(SimulatorControlError) {
        guard SimulatorInput.isUDID(udid), SimulatorAction.screenshot(path: lightPath).hasValidArguments,
              SimulatorAction.screenshot(path: darkPath).hasValidArguments, lightPath != darkPath else { throw .invalidInput }
        let current = try await runner.run(["ui", udid, "appearance"], timeout: 30).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let startsDark = ["light": false, "dark": true][current] else { throw .appearanceUnsupported }
        do {
            for dark in [startsDark, !startsDark] {
                try await perform(.appearance(dark: dark), on: udid)
                try? await Task.sleep(for: settle)
                try await perform(.screenshot(path: dark ? darkPath : lightPath), on: udid)
            }
        } catch {
            try? await perform(.appearance(dark: startsDark), on: udid)
            throw error
        }
        try await perform(.appearance(dark: startsDark), on: udid)
    }
}

/// Most recent first, without repeats, at most `limit`; for the URLs and push payloads the tab remembers.
public enum RecentValues {
    public static func adding(_ value: String, to list: [String], limit: Int = 8) -> [String] {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, limit > 0 else { return Array(list.prefix(max(0, limit))) }
        return Array(([trimmed] + list.filter { $0 != trimmed }).prefix(limit))
    }
}
