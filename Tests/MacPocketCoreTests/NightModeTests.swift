import XCTest
@testable import MacPocketCore

final class NightModeTests: XCTestCase {
    /// West of the date line the date is a day ahead of the longitude: noon in Samoa must not be night.
    func testTheDayHoldsItsOwnSunNearTheDateLine() throws {
        for (zone, latitude, longitude, offset) in [("Pacific/Apia", -13.83, -171.77, "+13:00"), ("Pacific/Kiritimati", 1.87, -157.4, "+14:00"),
                                                    ("Pacific/Honolulu", 21.3, -157.86, "-10:00"), ("Pacific/Auckland", -36.85, 174.76, "+13:00")] {
            let noon = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-11-09T12:00:00" + offset))
            let day = SolarCalculator.day(containing: noon, at: Coordinate(latitude: latitude, longitude: longitude),
                                          timeZone: try XCTUnwrap(TimeZone(identifier: zone)))
            guard case let .normal(sunrise, sunset) = day else { return XCTFail(zone) }
            XCTAssertTrue((sunrise...sunset).contains(noon), zone)
            XCTAssertEqual(NightCurve.target(at: noon, day: day, settings: NightSettings()).night, 0, zone)
        }
    }
    /// The Pacific islands west of the date line keep a date ahead of their longitude, and in June the sun of Tromsø or
    /// Reykjavik sets after midnight or not at all.
    func testNightFollowsTheSunOnBothSidesOfTheDateLineAndPastMidnight() throws {
        let places: [(String, Coordinate, String, String, Bool)] = [
            ("Apia noon", Coordinate(latitude: -13.83, longitude: -171.77), "Pacific/Apia", "2026-11-09T12:00:00+13:00", false),
            ("Apia midnight", Coordinate(latitude: -13.83, longitude: -171.77), "Pacific/Apia", "2026-11-09T00:30:00+13:00", true),
            ("Apia evening", Coordinate(latitude: -13.83, longitude: -171.77), "Pacific/Apia", "2026-11-09T22:00:00+13:00", true),
            ("Kiritimati noon", Coordinate(latitude: 1.87, longitude: -157.4), "Pacific/Kiritimati", "2026-11-09T12:00:00+14:00", false),
            ("Honolulu noon", Coordinate(latitude: 21.3, longitude: -157.86), "Pacific/Honolulu", "2026-11-09T12:00:00-10:00", false),
            ("Honolulu evening", Coordinate(latitude: 21.3, longitude: -157.86), "Pacific/Honolulu", "2026-11-09T21:00:00-10:00", true),
            ("Reykjavik before its late sunset", Coordinate(latitude: 64.15, longitude: -21.94), "Atlantic/Reykjavik", "2026-06-21T00:01:00Z", false),
            ("Reykjavik night", Coordinate(latitude: 64.15, longitude: -21.94), "Atlantic/Reykjavik", "2026-06-21T01:30:00Z", true),
            ("Tromsø midnight sun", Coordinate(latitude: 69.65, longitude: 18.96), "Europe/Oslo", "2026-06-21T00:30:00+02:00", false),
        ]
        for (name, coordinate, zone, time, night) in places {
            let date = try XCTUnwrap(ISO8601DateFormatter().date(from: time))
            XCTAssertEqual(SolarCalculator.isNight(at: date, at: coordinate, timeZone: try XCTUnwrap(TimeZone(identifier: zone))), night, name)
        }
    }

    private let istanbul = Coordinate(latitude: 41.0082, longitude: 28.9784)
    private let tromso = Coordinate(latitude: 69.6492, longitude: 18.9553)

    private func date(_ y: Int, _ m: Int, _ d: Int, _ zone: TimeZone) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar.date(from: DateComponents(year: y, month: m, day: d, hour: 12))!
    }

    private func minutes(_ date: Date, _ zone: TimeZone) -> Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let c = calendar.dateComponents([.hour, .minute], from: date)
        return c.hour! * 60 + c.minute!
    }

    private func assertNormal(_ day: SolarDay, sunrise: Int, sunset: Int, zone: TimeZone, file: StaticString = #filePath, line: UInt = #line) {
        guard case let .normal(rise, set) = day else { return XCTFail("expected .normal, got \(day)", file: file, line: line) }
        XCTAssertEqual(Double(minutes(rise, zone)), Double(sunrise), accuracy: 2, file: file, line: line)
        XCTAssertEqual(Double(minutes(set, zone)), Double(sunset), accuracy: 2, file: file, line: line)
    }

    func testIstanbulSummerSolstice() {
        let zone = TimeZone(identifier: "Europe/Istanbul")!
        let day = SolarCalculator.day(containing: date(2026, 6, 21, zone), at: istanbul, timeZone: zone)
        assertNormal(day, sunrise: 5 * 60 + 32, sunset: 20 * 60 + 39, zone: zone)
    }

    func testIstanbulWinterSolstice() {
        let zone = TimeZone(identifier: "Europe/Istanbul")!
        let day = SolarCalculator.day(containing: date(2026, 12, 21, zone), at: istanbul, timeZone: zone)
        assertNormal(day, sunrise: 8 * 60 + 25, sunset: 17 * 60 + 38, zone: zone)
    }

    func testTromsoPolarNightAndMidnightSun() {
        let zone = TimeZone(identifier: "Europe/Oslo")!
        XCTAssertEqual(SolarCalculator.day(containing: date(2026, 12, 21, zone), at: tromso, timeZone: zone), .alwaysNight)
        XCTAssertEqual(SolarCalculator.day(containing: date(2026, 6, 21, zone), at: tromso, timeZone: zone), .alwaysDay)
    }

    // MARK: Night curve

    func testDaylightIsNeutral() {
        let f = ColorTemperature.channelFactors(kelvin: 6500)
        XCTAssertEqual([f.red, f.green, f.blue], [1, 1, 1])
        let hot = ColorTemperature.channelFactors(kelvin: 9000)
        XCTAssertEqual([hot.red, hot.green, hot.blue], [1, 1, 1])
    }

    func testWarmCutsBlueMost() {
        let f = ColorTemperature.channelFactors(kelvin: 3400)
        XCTAssertEqual(f.red, 1)
        XCTAssertLessThan(f.blue, f.green)
        XCTAssertLessThan(f.green, 1)
        let low = ColorTemperature.channelFactors(kelvin: 500)
        let floor = ColorTemperature.channelFactors(kelvin: 1900)
        XCTAssertEqual(low.blue, floor.blue)
        for v in [low.red, low.green, low.blue] { XCTAssertTrue((0...1).contains(v)) }
    }

    private let zone = TimeZone(identifier: "Europe/Istanbul")!
    private func at(_ hour: Int, _ minute: Int) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar.date(from: DateComponents(year: 2026, month: 3, day: 1, hour: hour, minute: minute))!
    }
    private var normalDay: SolarDay { .normal(sunrise: at(6, 0), sunset: at(18, 0)) }

    func testCurveMidTransitionIsHalfway() {
        let t = NightCurve.target(at: at(18, 0), day: normalDay, settings: NightSettings())
        XCTAssertEqual(t.night, 0.5, accuracy: 1e-9)
        XCTAssertEqual(t.level, 0.8, accuracy: 1e-9)
        XCTAssertEqual(t.kelvin, 4950, accuracy: 1e-6)
    }

    func testCurveBeforeAndAfter() {
        let s = NightSettings()
        XCTAssertEqual(NightCurve.target(at: at(17, 29), day: normalDay, settings: s).night, 0)
        XCTAssertEqual(NightCurve.target(at: at(18, 31), day: normalDay, settings: s).night, 1)
        XCTAssertEqual(NightCurve.target(at: at(6, 16), day: normalDay, settings: s).night, 0)
        XCTAssertEqual(NightCurve.target(at: at(3, 0), day: normalDay, settings: s).night, 1)
        XCTAssertEqual(NightCurve.target(at: at(6, 0), day: normalDay, settings: s).night, 0.5, accuracy: 1e-9)
        XCTAssertEqual(NightCurve.target(at: at(12, 0), day: normalDay, settings: s).level, 1)
    }

    func testPolarDays() {
        let s = NightSettings()
        XCTAssertEqual(NightCurve.target(at: at(12, 0), day: .alwaysNight, settings: s).night, 1)
        XCTAssertEqual(NightCurve.target(at: at(0, 0), day: .alwaysDay, settings: s).night, 0)
    }

    func testOldScheduleDecodes() throws {
        let json = #"{"enabled":true,"points":[{"minute":420,"level":1},{"minute":1140,"level":0.8}]}"#
        let schedule = try JSONDecoder().decode(BrightnessSchedule.self, from: Data(json.utf8))
        XCTAssertTrue(schedule.enabled)
        XCTAssertNil(schedule.source)
        XCTAssertNil(schedule.night)
        XCTAssertEqual(schedule.points.count, 2)
    }

    func testPartialNightSettingsDecode() throws {
        let s = try JSONDecoder().decode(NightSettings.self, from: Data(#"{"nightLevel":0.5}"#.utf8))
        XCTAssertEqual(s.nightLevel, 0.5)
        XCTAssertEqual(s.nightKelvin, 3400)
        XCTAssertEqual(s.colorMethod, .macPocket)
    }

    func testComposeAppliesWarmthThenBrightness() {
        let result = GammaComposer.compose([1, 0.5], factor: 0.5, scale: 0.8)
        XCTAssertEqual(result[0], 0.4, accuracy: 1e-6)
        XCTAssertEqual(result[1], 0.2, accuracy: 1e-6)
        XCTAssertEqual(GammaComposer.compose([0.25, 1], factor: 1, scale: 1), [0.25, 1])
    }
    // MARK: Night Shift

    func testSessionRestoresPreviousNightShift() {
        let previous = NightShiftState(enabled: false, strength: 0.3, mode: 1)
        let fake = FakeNightShift(state: previous)
        var stored: NightShiftState?
        let session = NightShiftSession(client: fake, load: { stored }, save: { stored = $0 })
        session.activate(strength: 0.7)
        XCTAssertEqual(fake.state.enabled, true)
        XCTAssertEqual(fake.state.strength, 0.7, accuracy: 1e-9)
        session.deactivate()
        XCTAssertEqual(fake.restored, [previous])
        session.deactivate()
        XCTAssertEqual(fake.restored, [previous])
        XCTAssertNil(stored)
    }

    func testSessionPersistsSnapshotOnFirstActivate() {
        let previous = NightShiftState(enabled: true, strength: 0.5, mode: 2)
        let fake = FakeNightShift(state: previous)
        var stored: NightShiftState?
        let session = NightShiftSession(client: fake, load: { stored }, save: { stored = $0 })
        session.activate(strength: 0.4)
        XCTAssertEqual(stored, previous)
        session.activate(strength: 0.9)
        XCTAssertEqual(stored, previous)
        XCTAssertEqual(fake.snapshots, 1)
        XCTAssertEqual(fake.state.strength, 0.9, accuracy: 1e-9)
    }

    func testRecoverRestoresLeftoverSnapshot() {
        let leftover = NightShiftState(enabled: false, strength: 0.2, mode: 1)
        let fake = FakeNightShift(state: NightShiftState(enabled: true, strength: 0.8, mode: 0))
        var stored: NightShiftState? = leftover
        let session = NightShiftSession(client: fake, load: { stored }, save: { stored = $0 })
        session.recoverIfNeeded()
        XCTAssertEqual(fake.restored, [leftover])
        XCTAssertNil(stored)
        session.recoverIfNeeded()
        session.deactivate()
        XCTAssertEqual(fake.restored, [leftover])
    }

    func testActivateAfterLeftoverKeepsLeftoverAsPrevious() {
        let leftover = NightShiftState(enabled: false, strength: 0.2, mode: 1)
        let fake = FakeNightShift(state: NightShiftState(enabled: true, strength: 0.8, mode: 0))
        var stored: NightShiftState? = leftover
        let session = NightShiftSession(client: fake, load: { stored }, save: { stored = $0 })
        session.activate(strength: 0.6)
        XCTAssertEqual(stored, leftover)
        session.deactivate()
        XCTAssertEqual(fake.restored, [leftover])
        XCTAssertNil(stored)
    }

    func testNightShiftStrengthFromKelvin() {
        XCTAssertEqual(NightShiftStrength.from(kelvin: 6500), 0)
        XCTAssertEqual(NightShiftStrength.from(kelvin: 1900), 1)
        XCTAssertEqual(NightShiftStrength.from(kelvin: 4200), 0.5, accuracy: 1e-9)
        XCTAssertEqual(NightShiftStrength.from(kelvin: 9000), 0)
        XCTAssertEqual(NightShiftStrength.from(kelvin: 500), 1)
    }
}

private final class FakeNightShift: NightShiftControlling {
    var state: NightShiftState
    var restored: [NightShiftState] = []
    var snapshots = 0
    init(state: NightShiftState) { self.state = state }
    var isAvailable: Bool { true }
    func snapshot() -> NightShiftState? { snapshots += 1; return state }
    func apply(enabled: Bool, strength: Double) { state = NightShiftState(enabled: enabled, strength: strength, mode: 0) }
    func restore(_ state: NightShiftState) { restored.append(state); self.state = state }
}

extension NightModeTests {
    func testCityCatalogHasIstanbulAndUniqueNames() {
        let all = CityCatalog.all
        XCTAssertTrue(all.contains { $0.name == "İstanbul" })
        XCTAssertEqual(Set(all.map(\.name)).count, all.count)
        XCTAssertEqual(CityCatalog.turkishProvinces.count, 81)
        XCTAssertEqual(CityCatalog.worldCities.count, 40)
        XCTAssertTrue(all.allSatisfy { (-90...90).contains($0.coordinate.latitude) })
        XCTAssertTrue(all.allSatisfy { (-180...180).contains($0.coordinate.longitude) })
    }
}

extension NightModeTests {
    func testLocationRefreshAtMostOncePerDay() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertTrue(LocationRefreshPolicy.shouldFetch(lastFetch: nil, now: now))
        XCTAssertFalse(LocationRefreshPolicy.shouldFetch(lastFetch: now.addingTimeInterval(-60), now: now))
        XCTAssertFalse(LocationRefreshPolicy.shouldFetch(lastFetch: now.addingTimeInterval(-86_399), now: now))
        XCTAssertTrue(LocationRefreshPolicy.shouldFetch(lastFetch: now.addingTimeInterval(-86_400), now: now))
        XCTAssertTrue(LocationRefreshPolicy.shouldFetch(lastFetch: now.addingTimeInterval(60), now: now))
    }
}

// MARK: Pauses and manual hold

extension NightModeTests {
    private var now: Date { Date(timeIntervalSince1970: 2_000_000_000) }

    func testPauseUntilFutureDate() {
        var s = NightSettings()
        XCTAssertFalse(NightPause.isPaused(now: now, settings: s, frontmostBundleID: nil, night: 1, fullScreenVideo: { false }))
        s.pausedUntil = now.addingTimeInterval(60)
        XCTAssertTrue(NightPause.isPaused(now: now, settings: s, frontmostBundleID: nil, night: 1, fullScreenVideo: { false }))
        s.pausedUntil = now.addingTimeInterval(-1)
        XCTAssertFalse(NightPause.isPaused(now: now, settings: s, frontmostBundleID: nil, night: 1, fullScreenVideo: { false }))
        s.pausedUntil = now
        XCTAssertFalse(NightPause.isPaused(now: now, settings: s, frontmostBundleID: nil, night: 1, fullScreenVideo: { false }))
    }

    func testExcludedFrontmostAppPauses() {
        var s = NightSettings()
        s.excludedApps = ["com.adobe.Photoshop"]
        XCTAssertTrue(NightPause.isPaused(now: now, settings: s, frontmostBundleID: "com.adobe.Photoshop", night: 1, fullScreenVideo: { false }))
        XCTAssertFalse(NightPause.isPaused(now: now, settings: s, frontmostBundleID: "com.apple.Safari", night: 1, fullScreenVideo: { false }))
        XCTAssertFalse(NightPause.isPaused(now: now, settings: s, frontmostBundleID: nil, night: 1, fullScreenVideo: { false }))
    }

    func testFullScreenVideoOnlyWhenOptedIn() {
        var s = NightSettings()
        XCTAssertFalse(s.pauseForFullScreenVideo)
        XCTAssertFalse(NightPause.isPaused(now: now, settings: s, frontmostBundleID: nil, night: 1, fullScreenVideo: { true }))
        s.pauseForFullScreenVideo = true
        XCTAssertTrue(NightPause.isPaused(now: now, settings: s, frontmostBundleID: nil, night: 1, fullScreenVideo: { true }))
        XCTAssertFalse(NightPause.isPaused(now: now, settings: s, frontmostBundleID: nil, night: 1, fullScreenVideo: { false }))
    }

    /// Looking for full-screen video reads every window and power assertion; it runs only when it can change
    /// the answer.
    func testFullScreenVideoIsCheckedOnlyWhenItMatters() {
        var s = NightSettings()
        s.pauseForFullScreenVideo = true
        var checks = 0
        let probe = { checks += 1; return true }
        XCTAssertFalse(NightPause.isPaused(now: now, settings: s, frontmostBundleID: nil, night: 0, fullScreenVideo: probe))
        s.excludedApps = ["com.adobe.Photoshop"]
        XCTAssertTrue(NightPause.isPaused(now: now, settings: s, frontmostBundleID: "com.adobe.Photoshop", night: 1, fullScreenVideo: probe))
        s.pausedUntil = now.addingTimeInterval(60)
        XCTAssertTrue(NightPause.isPaused(now: now, settings: s, frontmostBundleID: nil, night: 1, fullScreenVideo: probe))
        XCTAssertEqual(checks, 0)
        s.pausedUntil = nil
        XCTAssertTrue(NightPause.isPaused(now: now, settings: s, frontmostBundleID: nil, night: 0.5, fullScreenVideo: probe))
        XCTAssertEqual(checks, 1)
        s.pauseForFullScreenVideo = false
        XCTAssertFalse(NightPause.isPaused(now: now, settings: s, frontmostBundleID: nil, night: 1, fullScreenVideo: probe))
        XCTAssertEqual(checks, 1)
    }

    func testManualHoldEndsWithCurrentOrNextTransition() {
        let s = NightSettings() // 60 min evening transition: 17:30–18:30; morning 5:45–6:15
        XCTAssertEqual(NightCurve.transitionEnd(after: at(18, 0), day: normalDay, settings: s), at(18, 30))
        XCTAssertEqual(NightCurve.transitionEnd(after: at(5, 50), day: normalDay, settings: s), at(6, 15))
        XCTAssertEqual(NightCurve.transitionEnd(after: at(3, 0), day: normalDay, settings: s), at(6, 15))
        XCTAssertEqual(NightCurve.transitionEnd(after: at(12, 0), day: normalDay, settings: s), at(18, 30))
        XCTAssertNil(NightCurve.transitionEnd(after: at(20, 0), day: normalDay, settings: s))
        XCTAssertNil(NightCurve.transitionEnd(after: at(18, 30), day: normalDay, settings: s))
        XCTAssertNil(NightCurve.transitionEnd(after: at(12, 0), day: .alwaysNight, settings: s))
        XCTAssertNil(NightCurve.transitionEnd(after: at(12, 0), day: .alwaysDay, settings: s))
    }
}

extension NightModeTests {
    func testNearestCityIsOfflineGreatCircleMatch() {
        XCTAssertEqual(CityCatalog.nearest(to: istanbul)?.name, "İstanbul")
        // Çankaya, central Ankara.
        XCTAssertEqual(CityCatalog.nearest(to: Coordinate(latitude: 39.90, longitude: 32.85))?.name, "Ankara")
        // Mid-Pacific, far from every catalog city: a nearest exists, but not within a small radius.
        let pacific = Coordinate(latitude: -10, longitude: -150)
        XCTAssertNotNil(CityCatalog.nearest(to: pacific))
        XCTAssertNil(CityCatalog.nearest(to: pacific, within: 150))
        XCTAssertEqual(CityCatalog.distance(istanbul, istanbul), 0, accuracy: 1e-9)
        // İstanbul–Ankara ≈ 350 km great-circle.
        XCTAssertEqual(CityCatalog.distance(istanbul, Coordinate(latitude: 39.93, longitude: 32.86)), 350, accuracy: 15)
    }

    func testManualChangeIsBaseByDayHoldsAtNightAndInTransitions() {
        var s = NightSettings() // evening 17:30–18:30, morning 5:45–6:15
        s.location = istanbul
        XCTAssertTrue(NightCurve.manualChangeIsBase(at: at(12, 0), day: normalDay, settings: s, paused: false))
        // Right after the sunrise transition ends: day again, so a base (even if the last evaluation still
        // saw night).
        XCTAssertTrue(NightCurve.manualChangeIsBase(at: at(6, 15), day: normalDay, settings: s, paused: false))
        XCTAssertTrue(NightCurve.manualChangeIsBase(at: at(6, 15).addingTimeInterval(1), day: normalDay, settings: s, paused: false))
        XCTAssertFalse(NightCurve.manualChangeIsBase(at: at(6, 14), day: normalDay, settings: s, paused: false))
        // Inside the evening transition (even its first seconds): hold until its end.
        XCTAssertFalse(NightCurve.manualChangeIsBase(at: at(17, 30).addingTimeInterval(5), day: normalDay, settings: s, paused: false))
        XCTAssertFalse(NightCurve.manualChangeIsBase(at: at(18, 0), day: normalDay, settings: s, paused: false))
        XCTAssertEqual(NightCurve.transitionEnd(after: at(18, 0), day: normalDay, settings: s), at(18, 30))
        XCTAssertFalse(NightCurve.manualChangeIsBase(at: at(23, 0), day: normalDay, settings: s, paused: false))
        // Paused, brightness not dimmed, or no location: always a base.
        XCTAssertTrue(NightCurve.manualChangeIsBase(at: at(23, 0), day: normalDay, settings: s, paused: true))
        var undimmed = s
        undimmed.dimBrightness = false
        XCTAssertTrue(NightCurve.manualChangeIsBase(at: at(23, 0), day: normalDay, settings: undimmed, paused: false))
        var nowhere = s
        nowhere.location = nil
        XCTAssertTrue(NightCurve.manualChangeIsBase(at: at(23, 0), day: normalDay, settings: nowhere, paused: false))
        XCTAssertFalse(NightCurve.manualChangeIsBase(at: at(12, 0), day: .alwaysNight, settings: s, paused: false))
        XCTAssertTrue(NightCurve.manualChangeIsBase(at: at(0, 0), day: .alwaysDay, settings: s, paused: false))
    }

    func testVideoAssertionFromFrontAppOrItsHelpers() {
        func owns(pid: Int32 = 50, behalf: Int32? = nil, path: String? = nil, name: String? = nil,
                  bundle: String? = "/Applications/Google Chrome.app", id: String? = "com.google.Chrome") -> Bool {
            VideoAssertionOwner.belongsToFrontApp(pid: pid, onBehalfOfPID: behalf, path: path, processName: name,
                                                  frontPID: 10, frontBundlePath: bundle, frontBundleID: id, ownPID: 99)
        }
        XCTAssertTrue(owns(pid: 10))
        XCTAssertTrue(owns(behalf: 10))
        XCTAssertTrue(owns(path: "/Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Framework.framework/Helpers/Google Chrome Helper (GPU).app/Contents/MacOS/Google Chrome Helper (GPU)"))
        XCTAssertFalse(owns(path: "/Applications/Google Chrome.app.old/x"))
        XCTAssertFalse(owns(path: "/Applications/Other.app/Contents/MacOS/Other"))
        let webKit = "/System/Library/Frameworks/WebKit.framework/Versions/A/XPCServices/com.apple.WebKit.GPU.xpc/Contents/MacOS/com.apple.WebKit.GPU"
        XCTAssertTrue(owns(path: webKit, name: "com.apple.WebKit.GPU", bundle: "/Applications/Safari.app", id: "com.apple.Safari"))
        XCTAssertFalse(owns(path: webKit, name: "com.apple.WebKit.GPU"))
        // MacPocket's own assertions never count, even when the front app is MacPocket.
        XCTAssertFalse(VideoAssertionOwner.belongsToFrontApp(pid: 99, onBehalfOfPID: nil, path: nil, processName: nil,
                                                             frontPID: 99, frontBundlePath: nil, frontBundleID: nil, ownPID: 99))
        XCTAssertFalse(owns(behalf: 99))
    }
}
