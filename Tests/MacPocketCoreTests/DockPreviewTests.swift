import XCTest
@testable import MacPocketCore
import MacPocketTestSupport

final class DockPreviewTests: XCTestCase {
    func testLayoutsFitEveryEdgeAndSecondaryScreenOrigins() {
        for screen in [CGRect(x: 0, y: 0, width: 1440, height: 900), CGRect(x: -1920, y: 120, width: 1920, height: 1080),
                       CGRect(x: 100, y: -900, width: 1280, height: 800), CGRect(x: 0, y: 0, width: 320, height: 240)] {
            for edge in DockEdge.allCases {
                let icon: CGRect
                switch edge {
                case .bottom: icon = CGRect(x: screen.maxX - 80, y: screen.minY, width: 56, height: 56)
                case .left: icon = CGRect(x: screen.minX, y: screen.minY + 20, width: 56, height: 56)
                case .right: icon = CGRect(x: screen.maxX - 56, y: screen.maxY - 80, width: 56, height: 56)
                }
                for count in [0, 1, 4, 20, 80] {
                    let layout = DockPreviewLayout.compute(count: count, icon: icon, visibleFrame: screen, edge: edge)
                    XCTAssertTrue(screen.insetBy(dx: 9, dy: 9).contains(layout.frame), "\(screen) \(edge) \(count): \(layout.frame)")
                    XCTAssertGreaterThan(layout.frame.width, 0)
                    XCTAssertGreaterThan(layout.frame.height, 0)
                    XCTAssertTrue((1...3).contains(layout.columns))
                    XCTAssertLessThanOrEqual(CGFloat(layout.columns) * layout.cardSize.width, layout.frame.width)
                }
            }
        }
    }

    func testPointerCanCrossGapAfterAutoHideWithoutOpeningBroadDeadZone() {
        let icon = CGRect(x: 100, y: 0, width: 50, height: 50)
        let panel = CGRect(x: 20, y: 90, width: 300, height: 240)
        for point in [CGPoint(x: 125, y: 25), CGPoint(x: 125, y: 70), CGPoint(x: 40, y: 120), CGPoint(x: 300, y: 300)] {
            XCTAssertTrue(DockPreviewGeometry.keepsOpen(point: point, icon: icon, panel: panel, edge: .bottom))
        }
        for point in [CGPoint(x: 30, y: 0), CGPoint(x: 310, y: 60), CGPoint(x: 500, y: 250), CGPoint(x: CGFloat.nan, y: 20)] {
            XCTAssertFalse(DockPreviewGeometry.keepsOpen(point: point, icon: icon, panel: panel, edge: .bottom))
        }
        XCTAssertTrue(DockPreviewGeometry.keepsOpen(point: CGPoint(x: 70, y: 125), icon: CGRect(x: 0, y: 100, width: 50, height: 50),
                                                  panel: CGRect(x: 90, y: 20, width: 240, height: 300), edge: .left))
        XCTAssertTrue(DockPreviewGeometry.keepsOpen(point: CGPoint(x: 350, y: 125), icon: CGRect(x: 370, y: 100, width: 50, height: 50),
                                                  panel: CGRect(x: 90, y: 20, width: 240, height: 300), edge: .right))
    }

    func testOnlyRelevantScreenEdgeRequiresAccessibilityHitTesting() {
        let screen = CGRect(x: -1440, y: 100, width: 1440, height: 900)
        XCTAssertTrue(DockPreviewGeometry.nearDock(CGPoint(x: -500, y: 120), screen: screen, edge: .bottom))
        XCTAssertFalse(DockPreviewGeometry.nearDock(CGPoint(x: -500, y: 700), screen: screen, edge: .bottom))
        XCTAssertFalse(DockPreviewGeometry.nearDock(CGPoint(x: 10, y: 120), screen: screen, edge: .right))
        XCTAssertTrue(DockPreviewGeometry.nearDock(CGPoint(x: -1420, y: 400), screen: screen, edge: .left))
    }

    func testSettingsAreOptInBoundedAndExclusionsSurviveRelaunch() throws {
        let defaults = temporaryDefaults()
        XCTAssertFalse(DockPreviewSettings.load(from: defaults).enabled)
        var settings = DockPreviewSettings()
        settings.enabled = true
        settings.hoverDelayMilliseconds = Int.max
        settings.hideDelayMilliseconds = -100
        settings.excludedPaths = ["/Applications/Test.app", "/Applications/Test.app", "relative"]
        settings.save(to: defaults)
        let restored = DockPreviewSettings.load(from: defaults)
        XCTAssertTrue(restored.enabled)
        XCTAssertEqual(restored.hoverDelayMilliseconds, 1200)
        XCTAssertEqual(restored.hideDelayMilliseconds, 100)
        XCTAssertEqual(restored.excludedPaths, ["/Applications/Test.app"])
    }

    func testScopedCatalogNeverFallsBackToAllApplicationsAndRejectsStaleLayoutTargets() async {
        let catalog = WindowCatalog()
        let empty = await catalog.snapshot(processIDs: [], includingCurrentApplication: true)
        XCTAssertTrue(empty.windows.isEmpty)
        let wrongApplication = await catalog.snapshot(processIDs: [ProcessInfo.processInfo.processIdentifier], includingCurrentApplication: true,
                                                     matchingApplicationURL: URL(fileURLWithPath: "/Applications/Not-The-Running-App.app"))
        XCTAssertTrue(wrongApplication.windows.isEmpty)
        do { try await catalog.layout(.leftHalf, on: "not-a-live-window"); XCTFail("Unknown target accepted") }
        catch WindowCatalogError.expired {} catch { XCTFail("Unexpected error: \(error)") }
    }

    // MARK: - Settings compatibility

    func testSettingsSavedBeforeNewOptionsKeepTheirValuesAndGetDefaults() {
        let defaults = temporaryDefaults()
        let old = #"{"enabled":true,"thumbnails":false,"live":true,"currentSpaceOnly":true,"hoverDelayMilliseconds":500,"hideDelayMilliseconds":250,"excludedPaths":["/Applications/Safari.app"]}"#
        defaults.set(Data(old.utf8), forKey: DockPreviewSettings.storageKey)
        let settings = DockPreviewSettings.load(from: defaults)
        XCTAssertTrue(settings.enabled)
        XCTAssertFalse(settings.thumbnails)
        XCTAssertTrue(settings.currentSpaceOnly)
        XCTAssertEqual(settings.hoverDelayMilliseconds, 500)
        XCTAssertEqual(settings.excludedPaths, ["/Applications/Safari.app"])
        XCTAssertEqual(settings.previewSize, .medium)
        XCTAssertEqual(settings.windowOrder, .recent)
        XCTAssertTrue(settings.showMinimized)
        XCTAssertTrue(settings.keyboardHints)
        XCTAssertTrue(settings.middleClickCloses)
    }

    func testUnknownOrMistypedValuesFallBackOneByOne() {
        let defaults = temporaryDefaults()
        let stored = #"{"enabled":true,"previewSize":"gigantic","windowOrder":42,"showMinimized":"yes","hoverDelayMilliseconds":"fast","hideDelayMilliseconds":-5,"middleClickCloses":false}"#
        defaults.set(Data(stored.utf8), forKey: DockPreviewSettings.storageKey)
        let settings = DockPreviewSettings.load(from: defaults)
        XCTAssertTrue(settings.enabled)
        XCTAssertEqual(settings.previewSize, .medium)
        XCTAssertEqual(settings.windowOrder, .recent)
        XCTAssertTrue(settings.showMinimized)
        XCTAssertEqual(settings.hoverDelayMilliseconds, 350)
        XCTAssertEqual(settings.hideDelayMilliseconds, 100)
        XCTAssertFalse(settings.middleClickCloses)
    }

    func testCorruptSettingsDecodeToDefaultsAndNewOptionsSurviveRelaunch() {
        let defaults = temporaryDefaults()
        defaults.set(Data("not json".utf8), forKey: DockPreviewSettings.storageKey)
        XCTAssertEqual(DockPreviewSettings.load(from: defaults), DockPreviewSettings())
        var settings = DockPreviewSettings()
        settings.previewSize = .large
        settings.windowOrder = .title
        settings.showMinimized = false
        settings.keyboardHints = false
        settings.middleClickCloses = false
        settings.save(to: defaults)
        XCTAssertEqual(DockPreviewSettings.load(from: defaults), settings)
    }

    func testNormalizationIsIdempotentSoTheDefaultsObserverSettles() {
        var settings = DockPreviewSettings()
        settings.hoverDelayMilliseconds = 99_999
        settings.excludedPaths = ["/b.app", "/a.app", "/b.app", "relative.app"]
        let once = settings.normalized()
        XCTAssertEqual(once.normalized(), once)
        XCTAssertEqual(once.excludedPaths, ["/a.app", "/b.app"])
        XCTAssertEqual(once.hoverDelayMilliseconds, 1200)
    }

    // MARK: - Exclusions

    func testExclusionMatchesTheSameAppWhateverPathSpellingReachesIt() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DockExclusion-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let decomposed = "Tu\u{0308}rkc\u{0327}e Uygulama.app"
        let app = folder.appendingPathComponent(decomposed, isDirectory: true)
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        let link = folder.appendingPathComponent("Link.app")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: app)

        let settings = DockPreviewSettings().excluding(app)
        let composed = folder.appendingPathComponent("Türkçe Uygulama.app")
        for spelling in [app, link, composed, URL(fileURLWithPath: app.path + "/"),
                         URL(fileURLWithPath: folder.path + "/./" + decomposed)] {
            XCTAssertTrue(settings.isExcluded(spelling), spelling.path)
        }
        XCTAssertFalse(settings.isExcluded(folder.appendingPathComponent("Other.app")))
        // /var is a symlink to /private/var: either spelling is the same folder.
        let privateVar = DockPreviewSettings().excluding(URL(fileURLWithPath: "/private/var/folders"))
        XCTAssertTrue(privateVar.isExcluded(URL(fileURLWithPath: "/var/folders")))
    }

    func testExcludingTwiceStoresOneEntry() {
        let url = URL(fileURLWithPath: "/Applications/Safari.app")
        let settings = DockPreviewSettings().excluding(url).excluding(url)
        XCTAssertEqual(settings.excludedPaths.count, 1)
    }

    /// The resolver hands out the form the exclusion list stores, so a plain path comparison on its output agrees.
    func testResolverCanonicalFormEqualsStoredExclusionForm() {
        let url = URL(fileURLWithPath: "/Applications/../Applications/Safari.app/")
        XCTAssertEqual(DockItemResolver.canonical(url).path, DockPreviewSettings().excluding(url).excludedPaths.first)
    }

    // MARK: - Layout sizes

    func testEachPreviewSizeUsesItsCardMetricsAndStaysOnScreen() {
        let screen = CGRect(x: 0, y: 0, width: 2560, height: 1440)
        let icon = CGRect(x: 1250, y: 0, width: 56, height: 56)
        let expectations: [(DockPreviewSize, CGFloat, CGFloat, CGFloat, Int, CGFloat)] = [
            (.small, 160, 240, 140, 4, 720), (.medium, 210, 320, 176, 3, 720), (.large, 280, 400, 216, 3, 900),
        ]
        for (size, multi, single, height, columns, panelMax) in expectations {
            let one = DockPreviewLayout.compute(count: 1, icon: icon, visibleFrame: screen, edge: .bottom, size: size)
            XCTAssertEqual(one.cardSize, CGSize(width: single, height: height), "\(size)")
            let many = DockPreviewLayout.compute(count: 12, icon: icon, visibleFrame: screen, edge: .bottom, size: size)
            XCTAssertEqual(many.columns, columns, "\(size)")
            XCTAssertEqual(many.cardSize.width, multi, "\(size)")
            XCTAssertLessThanOrEqual(many.frame.width, panelMax, "\(size)")
            XCTAssertGreaterThan(size.metrics.imageHeight, 0)
            XCTAssertLessThan(size.metrics.imageHeight, height)
        }
        let small = DockPreviewLayout.compute(count: 12, icon: icon, visibleFrame: screen, edge: .bottom, size: .small)
        let large = DockPreviewLayout.compute(count: 12, icon: icon, visibleFrame: screen, edge: .bottom, size: .large)
        XCTAssertLessThan(small.cardSize.height, large.cardSize.height)
    }

    func testEverySizeFitsSmallAndOffsetScreens() {
        for size in DockPreviewSize.allCases {
            for screen in [CGRect(x: -1920, y: 120, width: 1920, height: 1080), CGRect(x: 100, y: -900, width: 1280, height: 800),
                           CGRect(x: 0, y: 0, width: 320, height: 240)] {
                for edge in DockEdge.allCases {
                    let icon = CGRect(x: screen.minX, y: screen.minY, width: 56, height: 56)
                    for count in [0, 1, 5, 80] {
                        let layout = DockPreviewLayout.compute(count: count, icon: icon, visibleFrame: screen, edge: edge, size: size)
                        XCTAssertTrue(screen.insetBy(dx: 9, dy: 9).contains(layout.frame), "\(size) \(screen) \(edge) \(count)")
                        XCTAssertTrue((1...size.metrics.maxColumns).contains(layout.columns))
                        XCTAssertLessThanOrEqual(CGFloat(layout.columns) * layout.cardSize.width, layout.frame.width)
                    }
                }
            }
        }
    }
}

final class DockEdgeReaderTests: XCTestCase {
    private final class Source {
        var orientation: String? = "left"
        var reads = 0
        var clock: TimeInterval = 100
    }

    private func reader(_ source: Source) -> DockEdgeReader {
        DockEdgeReader(read: { source.reads += 1; return source.orientation }, now: { source.clock })
    }

    func testAThousandPointerMovesReadTheDockPreferencesOnce() {
        let source = Source()
        var reader = reader(source)
        for step in 0..<1000 {
            source.clock = 100 + Double(step) * 0.0009
            XCTAssertEqual(reader.edge(), .left)
        }
        XCTAssertEqual(source.reads, 1)
    }

    func testAMovedDockShowsUpAfterTheInterval() {
        let source = Source()
        var reader = reader(source)
        XCTAssertEqual(reader.edge(), .left)
        source.orientation = "right"
        source.clock += 0.5
        XCTAssertEqual(reader.edge(), .left)
        source.clock += DockEdgeReader.interval
        XCTAssertEqual(reader.edge(), .right)
        XCTAssertEqual(source.reads, 2)
    }

    func testAMissingOrUnknownValueIsTheBottom() {
        let source = Source()
        source.orientation = nil
        var reader = reader(source)
        XCTAssertEqual(reader.edge(), .bottom)
        source.orientation = "top"
        source.clock += 5
        XCTAssertEqual(reader.edge(), .bottom)
    }
}

final class DockApplicationCommandErrorTests: XCTestCase {
    func testARefusedQuitOrHideIsReported() {
        XCTAssertThrowsError(try DockApplicationCommandError.check([false], for: .quit)) {
            XCTAssertEqual($0 as? DockApplicationCommandError, .quitRefused)
        }
        XCTAssertThrowsError(try DockApplicationCommandError.check([false, false], for: .hide)) {
            XCTAssertEqual($0 as? DockApplicationCommandError, .hideRefused)
        }
    }

    func testOneProcessTakingTheRequestIsEnough() {
        XCTAssertNoThrow(try DockApplicationCommandError.check([false, true], for: .quit))
        XCTAssertNoThrow(try DockApplicationCommandError.check([true], for: .hide))
    }
}
