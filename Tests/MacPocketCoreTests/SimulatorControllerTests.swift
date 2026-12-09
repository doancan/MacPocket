import Foundation
import Testing
@testable import MacPocketCore

/// Records what would have been passed to simctl and answers from fixtures; nothing runs on this Mac.
private final class FakeSimctl: SimctlRunning, @unchecked Sendable {
    // Guarded by `lock`; tests read it after the controller's calls finish.
    private let lock = NSLock()
    private var recorded: [[String]] = []
    private var pushedPayloads: [Data] = []
    var devicesJSON: String
    var failure: SimulatorControlError?
    var listFailure: SimulatorControlError?

    init(devicesJSON: String) { self.devicesJSON = devicesJSON }

    var calls: [[String]] { lock.withLock { recorded } }
    var payloads: [Data] { lock.withLock { pushedPayloads } }

    func run(_ arguments: [String], timeout: TimeInterval) async throws(SimulatorControlError) -> String {
        lock.withLock {
            recorded.append(arguments)
            if arguments.first == "push", let path = arguments.last, let data = FileManager.default.contents(atPath: path) {
                pushedPayloads.append(data)
            }
        }
        if let listFailure, arguments.first == "list" { throw listFailure }
        if let failure, arguments.first != "list" { throw failure }
        switch arguments.prefix(2) {
        case ["list", "devices"]: return devicesJSON
        case ["list", "runtimes"]: return SimulatorFixtures.runtimes
        case ["listapps", arguments.count > 1 ? arguments[1] : ""]: return SimulatorFixtures.apps
        default: return ""
        }
    }
}

enum SimulatorFixtures {
    static let bootedUDID = "11111111-2222-3333-4444-555555555555"
    static let shutUDID = "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE"
    static let goneUDID = "99999999-8888-7777-6666-555555555555"

    static let devices = """
    {"devices":{
      "com.apple.CoreSimulator.SimRuntime.iOS-26-4":[
        {"udid":"\(shutUDID)","name":"iPhone Old","dataPath":"/sim/\(shutUDID)/data","dataPathSize":1000,
         "isAvailable":true,"state":"Shutdown","deviceTypeIdentifier":"com.apple.CoreSimulator.SimDeviceType.iPhone-16"}],
      "com.apple.CoreSimulator.SimRuntime.iOS-27-2":[
        {"udid":"CCCCCCCC-0000-0000-0000-000000000001","name":"iPad Air","dataPath":"/sim/CCCCCCCC-0000-0000-0000-000000000001/data",
         "dataPathSize":500,"isAvailable":true,"state":"Shutdown","lastUsedAt":"2026-11-01T10:00:00Z",
         "deviceTypeIdentifier":"com.apple.CoreSimulator.SimDeviceType.iPad-Air-11-inch-M3"},
        {"udid":"\(bootedUDID)","name":"iPhone 18 Pro","dataPath":"/sim/\(bootedUDID)/data","dataPathSize":3000,
         "isAvailable":true,"state":"Booted","lastUsedAt":"2026-12-01T10:00:00Z",
         "deviceTypeIdentifier":"com.apple.CoreSimulator.SimDeviceType.iPhone-18-Pro"}],
      "com.apple.CoreSimulator.SimRuntime.watchOS-10-0":[
        {"udid":"\(goneUDID)","name":"Watch","dataPath":"/sim/\(goneUDID)/data","isAvailable":false,
         "availabilityError":"runtime profile not found","state":"Shutdown",
         "deviceTypeIdentifier":"com.apple.CoreSimulator.SimDeviceType.Apple-Watch-Series-9-45mm"}]
    }}
    """

    static let runtimes = """
    {"runtimes":[{"identifier":"com.apple.CoreSimulator.SimRuntime.iOS-27-2","name":"iOS 27.2","version":"27.2"},
                 {"identifier":"com.apple.CoreSimulator.SimRuntime.iOS-26-4","name":"iOS 26.4","version":"26.4"}]}
    """

    static let apps = """
    {
        "com.apple.mobilesafari" =     {
            ApplicationType = System;
            CFBundleDisplayName = Safari;
            CFBundleIdentifier = "com.apple.mobilesafari";
        };
        "com.example.Demo" =     {
            ApplicationType = User;
            CFBundleName = Demo;
        };
        "-bad id" = { ApplicationType = User; };
    }
    """
}

struct SimulatorInventoryTests {
    @Test func devicesAreGroupedByRuntimeNewestFirstWithBootedDevicesOnTop() {
        let fallbackDate = Date(timeIntervalSince1970: 1_700_000_000)
        let inventory = SimulatorInventory.parse(devices: Data(SimulatorFixtures.devices.utf8), runtimes: Data(SimulatorFixtures.runtimes.utf8),
                                                 lastUsedFallback: { $0 == "/sim/\(SimulatorFixtures.shutUDID)" ? fallbackDate : nil })
        #expect(inventory.groups.map(\.name) == ["iOS 27.2", "iOS 26.4", "watchOS 10.0"])
        let current = inventory.groups[0]
        #expect(current.devices.map(\.name) == ["iPhone 18 Pro", "iPad Air"])
        #expect(current.devices.map(\.family) == [.iPhone, .iPad])
        #expect(current.totalBytes == 3_500)
        #expect(inventory.device(SimulatorFixtures.shutUDID)?.lastUsed == fallbackDate, "the device folder dates a device simctl did not")
        #expect(inventory.device(SimulatorFixtures.bootedUDID)?.lastUsed == Date(timeIntervalSince1970: 1_796_119_200))
        #expect(inventory.unavailable.map(\.udid) == [SimulatorFixtures.goneUDID])
        #expect(inventory.device(SimulatorFixtures.goneUDID)?.dataSizeBytes == nil, "no size reported is not zero bytes")
        #expect(inventory.device(SimulatorFixtures.goneUDID)?.family == .watch)
        #expect(inventory.device(SimulatorFixtures.bootedUDID)?.deviceFolder == "/sim/\(SimulatorFixtures.bootedUDID)")
    }

    @Test func runtimesWithTheSameNameAreToldApartByBuild() {
        let devices = """
        {"devices":{
          "com.apple.CoreSimulator.SimRuntime.iOS-27-2":[{"udid":"AAAAAAAA-0000-0000-0000-000000000001","name":"iPhone A","dataPath":"/s/A1/data","isAvailable":true,"state":"Shutdown",
            "deviceTypeIdentifier":"com.apple.CoreSimulator.SimDeviceType.iPhone-18-Pro"}],
          "com.apple.CoreSimulator.SimRuntime.iOS-27-2-24B8117":[{"udid":"BBBBBBBB-0000-0000-0000-000000000002","name":"iPhone B","dataPath":"/s/B1/data","isAvailable":true,"state":"Shutdown",
            "deviceTypeIdentifier":"com.apple.CoreSimulator.SimDeviceType.iPhone-18-Pro"}],
          "com.apple.CoreSimulator.SimRuntime.iOS-26-4":[{"udid":"CCCCCCCC-0000-0000-0000-000000000003","name":"iPhone C","dataPath":"/s/C1/data","isAvailable":true,"state":"Shutdown",
            "deviceTypeIdentifier":"com.apple.CoreSimulator.SimDeviceType.iPhone-16"}]}}
        """
        let runtimes = """
        {"runtimes":[{"identifier":"com.apple.CoreSimulator.SimRuntime.iOS-27-2","name":"iOS 27.2","buildversion":"24B8100"},
                     {"identifier":"com.apple.CoreSimulator.SimRuntime.iOS-27-2-24B8117","name":"iOS 27.2","buildversion":"24B8117"},
                     {"identifier":"com.apple.CoreSimulator.SimRuntime.iOS-26-4","name":"iOS 26.4","buildversion":"23E1"}]}
        """
        let names = SimulatorInventory.parse(devices: Data(devices.utf8), runtimes: Data(runtimes.utf8)).groups.map(\.name)
        #expect(Set(names) == ["iOS 27.2 (24B8100)", "iOS 27.2 (24B8117)", "iOS 26.4"], "a unique heading stays as it was")
    }

    @Test func runtimeNamesFallBackToTheIdentifier() {
        #expect(SimulatorInventory.runtimeName(fromIdentifier: "com.apple.CoreSimulator.SimRuntime.iOS-27-2") == "iOS 27.2")
        #expect(SimulatorInventory.runtimeName(fromIdentifier: "com.apple.CoreSimulator.SimRuntime.xrOS-3-0") == "xrOS 3.0")
        #expect(SimulatorInventory.runtimeName(fromIdentifier: "com.apple.CoreSimulator.SimRuntime.iOS-27-2-iPhone19-4") == "iOS-27-2-iPhone19-4")
    }

    @Test func unreadableOutputGivesAnEmptyInventory() {
        #expect(SimulatorInventory.parse(devices: Data("garbage".utf8), runtimes: nil).groups.isEmpty)
    }

    @Test func appListPutsUserAppsFirstAndDropsMalformedIdentifiers() {
        let apps = SimulatorApp.parseList(Data(SimulatorFixtures.apps.utf8))
        #expect(apps == [SimulatorApp(bundleID: "com.example.Demo", name: "Demo", isUser: true),
                         SimulatorApp(bundleID: "com.apple.mobilesafari", name: "Safari", isUser: false)])
        #expect(SimulatorApp.parseList(Data("not a plist {".utf8)).isEmpty)
    }
}

struct SimulatorInputTests {
    @Test func urlsNeedASchemeAndCannotLookLikeOptions() {
        #expect(SimulatorInput.url("  myapp://item/42?x=1 ") == "myapp://item/42?x=1")
        #expect(SimulatorInput.url("https://example.com/ş") == "https://example.com/ş")
        #expect(SimulatorInput.url("example.com") == nil)
        #expect(SimulatorInput.url("-h") == nil)
        #expect(SimulatorInput.url("--set=/tmp x://y") == nil)
        #expect(SimulatorInput.url("myapp://a b") == nil)
        #expect(SimulatorInput.url("myapp://a\u{0}b") == nil)
        #expect(SimulatorInput.url("") == nil)
        #expect(SimulatorInput.url("x://" + String(repeating: "a", count: 3_000)) == nil)
    }

    @Test func bundleIdentifiersAreRestrictedToTheirAlphabet() {
        #expect(SimulatorInput.isBundleID("com.example.App-Dev"))
        #expect(!SimulatorInput.isBundleID("-com.example"))
        #expect(!SimulatorInput.isBundleID(".com"))
        #expect(!SimulatorInput.isBundleID("com example"))
        #expect(!SimulatorInput.isBundleID("com/example"))
        #expect(!SimulatorInput.isBundleID(""))
    }

    @Test func pushPayloadsMustBeAnObjectWithAPSWithinTheLimit() throws {
        let valid = try SimulatorInput.pushPayload(#"{"aps":{"alert":"Merhaba ğüş"}}"#).get()
        #expect(String(decoding: valid, as: UTF8.self).contains("aps"))
        #expect(SimulatorInput.pushPayload("{") == .failure(.notJSON))
        #expect(SimulatorInput.pushPayload("[1]") == .failure(.notAnObject))
        #expect(SimulatorInput.pushPayload(#"{"alert":"x"}"#) == .failure(.missingAPS))
        let huge = #"{"aps":{"alert":""# + String(repeating: "a", count: 5_000) + #""}}"#
        guard case .failure(.tooLarge) = SimulatorInput.pushPayload(huge) else {
            Issue.record("an oversized payload is refused")
            return
        }
    }

    @Test func recentValuesMoveToTheFrontWithoutRepeats() {
        #expect(RecentValues.adding("b", to: ["a", "b", "c"]) == ["b", "a", "c"])
        #expect(RecentValues.adding(" ", to: ["a"]) == ["a"])
        #expect(RecentValues.adding("d", to: ["a", "b", "c"], limit: 3) == ["d", "a", "b"])
    }
}

struct SimulatorControllerTests {
    private func controller(_ fake: FakeSimctl, directory: URL = FileManager.default.temporaryDirectory) -> SimulatorController {
        SimulatorController(runner: fake, lastUsedFallback: { _ in nil }, temporaryDirectory: directory)
    }

    @Test func eraseAndDeleteAreRefusedWhileTheDeviceIsBooted() async {
        let fake = FakeSimctl(devicesJSON: SimulatorFixtures.devices)
        for action in [SimulatorAction.erase, .delete] {
            await #expect(throws: SimulatorControlError.deviceBooted) {
                try await controller(fake).perform(action, on: SimulatorFixtures.bootedUDID)
            }
        }
        #expect(!fake.calls.contains { $0.first == "erase" || $0.first == "delete" })
    }

    @Test func destructiveActionsReadTheDeviceAgainBeforeActing() async throws {
        let fake = FakeSimctl(devicesJSON: SimulatorFixtures.devices)
        try await controller(fake).perform(.erase, on: SimulatorFixtures.shutUDID)
        #expect(fake.calls == [["list", "devices", "-j"], ["erase", SimulatorFixtures.shutUDID]])
        // Booted since the list on screen was read.
        fake.devicesJSON = SimulatorFixtures.devices.replacingOccurrences(of: #""state":"Shutdown","deviceTypeIdentifier":"com.apple.CoreSimulator.SimDeviceType.iPhone-16""#,
                                                                          with: #""state":"Booted","deviceTypeIdentifier":"com.apple.CoreSimulator.SimDeviceType.iPhone-16""#)
        await #expect(throws: SimulatorControlError.deviceBooted) {
            try await controller(fake).perform(.delete, on: SimulatorFixtures.shutUDID)
        }
        await #expect(throws: SimulatorControlError.deviceNotFound) {
            try await controller(fake).perform(.delete, on: "00000000-0000-0000-0000-000000000000")
        }
    }

    @Test func aDeviceThatIsBootingOrInAnUnknownStateIsNeverErased() async {
        for state in ["Booting", "Shutting Down", "Creating", ""] {
            let fake = FakeSimctl(devicesJSON: SimulatorFixtures.devices.replacingOccurrences(
                of: #""state":"Shutdown","deviceTypeIdentifier":"com.apple.CoreSimulator.SimDeviceType.iPhone-16""#,
                with: #""state":"\#(state)","deviceTypeIdentifier":"com.apple.CoreSimulator.SimDeviceType.iPhone-16""#))
            await #expect(throws: SimulatorControlError.deviceBusy) {
                try await controller(fake).perform(.erase, on: SimulatorFixtures.shutUDID)
            }
            #expect(!fake.calls.contains { $0.first == "erase" })
        }
    }

    @Test func deletingUnavailableDevicesReportsEachOneAndTouchesOnlyWhatIsStillUnavailable() async throws {
        let booting = "BBBBBBBB-0000-0000-0000-000000000002"
        let devices = SimulatorFixtures.devices.replacingOccurrences(of: #""availabilityError":"runtime profile not found","state":"Shutdown","#,
            with: #""availabilityError":"runtime profile not found","state":"Shutdown","dataPathSize":42,"#)
            .replacingOccurrences(of: "\"com.apple.CoreSimulator.SimRuntime.watchOS-10-0\":[", with: """
            "com.apple.CoreSimulator.SimRuntime.watchOS-10-0":[
              {"udid":"\(booting)","name":"Watch 2","dataPath":"/sim/\(booting)/data","isAvailable":false,"state":"Booting"},
            """)
        let fake = FakeSimctl(devicesJSON: devices)
        let results = try await controller(fake).deleteUnavailable([SimulatorFixtures.goneUDID, SimulatorFixtures.shutUDID, booting,
                                                                    "00000000-0000-0000-0000-000000000000"])
        #expect(results.map(\.outcome) == [.done, .skipped("yeniden kullanılabilir durumda"),
                                           .skipped(SimulatorControlError.deviceBusy.localizedDescription), .skipped("artık yok")])
        #expect(results.map(\.name).prefix(3) == ["Watch", "iPhone Old", "Watch 2"])
        #expect(fake.calls.filter { $0.first == "delete" } == [["delete", SimulatorFixtures.goneUDID]],
                "an available, booting or vanished device is never deleted")
    }

    @Test func aFailedDeletionIsReportedWithSimctlsReason() async throws {
        let fake = FakeSimctl(devicesJSON: SimulatorFixtures.devices)
        fake.failure = .failed("Unable to delete: device is in use")
        let results = try await controller(fake).deleteUnavailable([SimulatorFixtures.goneUDID])
        #expect(results.map(\.outcome) == [.failed(SimulatorControlError.failed("Unable to delete: device is in use").localizedDescription)])
    }

    @Test func nothingIsDeletedWhenTheDevicesCannotBeRead() async {
        let fake = FakeSimctl(devicesJSON: "")
        fake.listFailure = .timedOut
        await #expect(throws: SimulatorControlError.timedOut) {
            _ = try await controller(fake).deleteUnavailable([SimulatorFixtures.goneUDID])
        }
        #expect(!fake.calls.contains { $0.first == "delete" })
    }

    @Test func actionsThatNeedARunningDeviceAreRefusedOnAShutDownOne() async {
        let fake = FakeSimctl(devicesJSON: SimulatorFixtures.devices)
        await #expect(throws: SimulatorControlError.deviceNotBooted) {
            try await controller(fake).perform(.openURL("myapp://x"), on: SimulatorFixtures.shutUDID)
        }
        #expect(!fake.calls.contains { $0.first == "openurl" })
    }

    @Test func invalidArgumentsNeverReachSimctl() async {
        let fake = FakeSimctl(devicesJSON: SimulatorFixtures.devices)
        await #expect(throws: SimulatorControlError.invalidInput) {
            try await controller(fake).perform(.openURL("-flag"), on: SimulatorFixtures.bootedUDID)
        }
        await #expect(throws: SimulatorControlError.invalidInput) {
            try await controller(fake).perform(.resetPrivacy(bundleID: "--all"), on: SimulatorFixtures.bootedUDID)
        }
        await #expect(throws: SimulatorControlError.invalidInput) {
            try await controller(fake).perform(.boot, on: "all")
        }
        await #expect(throws: SimulatorControlError.invalidInput) {
            _ = try await controller(fake).dataContainer(of: "-x", on: SimulatorFixtures.bootedUDID)
        }
        #expect(fake.calls.isEmpty)
    }

    @Test func eachActionPassesTheExpectedArguments() async throws {
        let fake = FakeSimctl(devicesJSON: SimulatorFixtures.devices)
        let udid = SimulatorFixtures.bootedUDID
        try await controller(fake).perform(.openURL("myapp://a"), on: udid)
        try await controller(fake).perform(.resetPrivacy(bundleID: "com.example.Demo"), on: udid)
        try await controller(fake).perform(.resetPrivacy(bundleID: nil), on: udid)
        try await controller(fake).perform(.clearStatusBar, on: udid)
        try await controller(fake).perform(.overrideStatusBar, on: udid)
        try await controller(fake).perform(.shutdown, on: udid)
        try await controller(fake).perform(.boot, on: SimulatorFixtures.shutUDID)
        let removed = try await controller(fake).deleteUnavailable([SimulatorFixtures.goneUDID])
        #expect(removed.map(\.outcome) == [.done])
        let actions = fake.calls.filter { $0.first != "list" }
        #expect(actions[0] == ["openurl", udid, "myapp://a"])
        #expect(actions[1] == ["privacy", udid, "reset", "all", "com.example.Demo"])
        #expect(actions[2] == ["privacy", udid, "reset", "all"])
        #expect(actions[3] == ["status_bar", udid, "clear"])
        #expect(actions[4].prefix(5) == ["status_bar", udid, "override", "--time", "9:41"])
        #expect(actions[5] == ["shutdown", udid])
        #expect(actions[6] == ["boot", SimulatorFixtures.shutUDID])
        #expect(actions[7] == ["delete", SimulatorFixtures.goneUDID])
    }

    @Test func aPushWritesThePayloadToATemporaryFileAndRemovesIt() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("push-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let fake = FakeSimctl(devicesJSON: SimulatorFixtures.devices)
        let payload = Data(#"{"aps":{"alert":"hi"}}"#.utf8)
        try await controller(fake, directory: directory).perform(.push(bundleID: "com.example.Demo", payload: payload),
                                                                 on: SimulatorFixtures.bootedUDID)
        let push = try #require(fake.calls.first { $0.first == "push" })
        #expect(Array(push.prefix(3)) == ["push", SimulatorFixtures.bootedUDID, "com.example.Demo"])
        #expect(push[3].hasPrefix(directory.path))
        #expect(fake.payloads == [payload])
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty, "the payload file is removed")
    }

    @Test func aFailingPushStillRemovesItsFile() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("push-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let fake = FakeSimctl(devicesJSON: SimulatorFixtures.devices)
        fake.failure = .failed("No such app")
        await #expect(throws: SimulatorControlError.failed("No such app")) {
            try await controller(fake, directory: directory).perform(.push(bundleID: "com.example.Demo", payload: Data(#"{"aps":{}}"#.utf8)),
                                                                     on: SimulatorFixtures.bootedUDID)
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
    }

    @Test func simctlsOwnReasonFollowsALocalizedSentenceOnOneLine() {
        let message = SimulatorControlError.failed("No such app\nDetails: …").localizedDescription
        #expect(message.hasSuffix("No such app"))
        #expect(!message.contains("\n"))
    }

    @Test func theAppContainerPathMustBeAbsolute() async {
        let fake = FakeSimctl(devicesJSON: SimulatorFixtures.devices)
        await #expect(throws: SimulatorControlError.failed("")) {
            _ = try await controller(fake).dataContainer(of: "com.example.Demo", on: SimulatorFixtures.bootedUDID)
        }
    }
}
