import AppKit
import XCTest
@testable import MacPocketApp
@testable import MacPocketCore

/// Renders every menu bar option combination with the real renderer. With MACPOCKET_MENUBAR_GALLERY=<dir> it
/// also writes contact sheets (light and dark menu bar) for visual review.
@MainActor final class MenuBarRendererTests: XCTestCase {
    private func snapshot(at index: Int) -> SystemSnapshot {
        let phase = Double(index)
        var snapshot = SystemSnapshot(
            capturedAt: Date(timeIntervalSince1970: 1_000 + phase), hardwareModel: "fixture", logicalCPUCount: 10,
            cpuUserPercent: 20 + 30 * abs(sin(phase / 4)), cpuSystemPercent: 8 + 6 * abs(cos(phase / 3)), cpuIdlePercent: 50,
            physicalMemoryBytes: 32 << 30, freeMemoryBytes: 2 << 30, wiredMemoryBytes: 4 << 30,
            compressedMemoryBytes: 1 << 30, appMemoryBytes: 14 << 30, swapUsedBytes: 0, uptimeSeconds: 100,
            thermalState: "nominal",
            volumes: [VolumeSnapshot(name: "Macintosh HD", path: "/", totalBytes: 1_000 << 30, availableBytes: 380 << 30)],
            power: PowerSnapshot(source: "Battery Power", batteryPresent: true, chargePercent: 64, isCharging: false, lowPowerMode: false,
                                 minutesRemaining: 215))
        snapshot.cpuCorePercents = (0..<10).map { 15 + Double(($0 * 37 + index * 11) % 70) }
        snapshot.memoryPressurePercent = 30 + 20 * abs(sin(phase / 5))
        snapshot.network = NetworkSnapshot(receivedBytesPerSecond: 400_000 * (1 + abs(sin(phase / 3))), sentBytesPerSecond: 90_000 * (1 + abs(cos(phase / 4))),
                                           primaryInterface: "en0", localIPv4: "10.0.0.2")
        snapshot.diskIO = DiskIOSnapshot(readBytesPerSecond: 2_000_000 * abs(sin(phase / 2)), writeBytesPerSecond: 800_000 * abs(cos(phase / 2)))
        snapshot.fans = [FanSnapshot(rpm: 1800 + phase * 10, minimumRPM: 1200, maximumRPM: 5800)]
        snapshot.temperatures = [TemperatureReading(name: "CPU Die", celsius: 52 + phase / 2)]
        snapshot.gpu = GPUSnapshot(utilizationPercent: 20 + 30 * abs(sin(phase / 6)), rendererPercent: 18, memoryInUseBytes: 3 << 30)
        snapshot.connectivity = ConnectivitySnapshot(online: true, link: .wifi, vpnActive: true, wifiRSSI: -58, pingMilliseconds: 24)
        return snapshot
    }

    private func history() -> (MenuBarHistory, SystemSnapshot) {
        let history = MenuBarHistory()
        for index in 0..<60 { history.record(snapshot(at: index)) }
        return (history, snapshot(at: 60))
    }

    private func render(_ module: MenuBarModule, _ settings: MenuBarModuleSettings, _ history: MenuBarHistory, _ snapshot: SystemSnapshot,
                        external: MenuBarReading? = nil, appearance: NSAppearance? = nil) -> NSImage {
        let reading = MenuBarFormatter.reading(module, settings: settings, snapshot: snapshot, binaryUnits: true, external: external)
        return MenuBarRenderer.module(module, settings: settings, reading: reading, snapshot: snapshot, history: history, appearance: appearance)
    }

    /// `image` drawn into a bitmap at `scale` device pixels per point (1 = non-Retina).
    private func bitmap(_ image: NSImage, scale: CGFloat) -> NSBitmapImageRep? {
        let width = Int(image.size.width * scale), height = Int(image.size.height * scale)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        // The point size must be set before the context is made, or the context draws one point per pixel.
        rep.size = image.size
        guard let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        image.draw(in: NSRect(origin: .zero, size: image.size))
        NSGraphicsContext.restoreGraphicsState()
        return rep
    }

    private func sample(_ module: MenuBarModule) -> MenuBarReading? {
        switch module {
        case .awake: MenuBarReading(lines: ["42 dk"], reserve: ["9:59"], fraction: 0.6, magnitude: 60, accessibility: "x", symbol: "cup.and.saucer.fill")
        case .bluetooth: MenuBarReading(lines: ["72%"], reserve: ["100%"], fraction: 0.72, magnitude: 72, accessibility: "x", symbol: "battery.75percent")
        case .display: MenuBarReading(lines: ["68%"], reserve: ["100%"], fraction: 0.68, magnitude: 68, accessibility: "x", symbol: "sun.max.fill")
        default: nil
        }
    }

    func testEveryOptionCombinationRendersAMenuBarSizedImage() throws {
        let (history, snapshot) = history()
        var rendered = 0
        for module in MenuBarModule.allCases {
            for value in module.valueOptions {
                for style in module.styleOptions {
                    for kind in MenuBarGraphKind.allCases where style == .graph || kind == .bars {
                        for width in MenuBarGraphWidth.allCases where style == .graph || width == .standard {
                            for size in MenuBarTextSize.allCases {
                                for position in MenuBarLabelPosition.allCases {
                                    var settings = MenuBarModuleSettings.defaults(for: module)
                                    settings.value = value
                                    settings.style = style
                                    settings.graphKind = kind
                                    settings.graphWidth = width
                                    settings.textSize = size
                                    settings.labelPosition = position
                                    settings.showLabel = true
                                    settings.showIcon = true
                                    settings.showValue = true
                                    let image = render(module, settings, history, snapshot, external: sample(module))
                                    let context = "\(module) \(value) \(style) \(kind) \(width) \(size) \(position)"
                                    XCTAssertEqual(image.size.height, MenuBarRenderer.height, context)
                                    XCTAssertGreaterThan(image.size.width, 8, context)
                                    XCTAssertLessThan(image.size.width, 260, context)
                                    rendered += 1
                                }
                            }
                        }
                    }
                }
            }
        }
        XCTAssertGreaterThan(rendered, 1_000)
    }

    func testAccentColorsProduceColoredImagesAndAutomaticStaysTemplate() {
        let (history, snapshot) = history()
        var settings = MenuBarModuleSettings.defaults(for: .cpu)
        XCTAssertTrue(render(.cpu, settings, history, snapshot).isTemplate)
        for accent in MenuBarAccent.allCases where accent != .automatic {
            settings.accent = accent
            XCTAssertFalse(render(.cpu, settings, history, snapshot).isTemplate, accent.rawValue)
        }
    }

    func testGraphWidthChangesTheItemWidth() {
        let (history, snapshot) = history()
        var settings = MenuBarModuleSettings.defaults(for: .cpu)
        settings.style = .graph
        var widths: [Double] = []
        for width in MenuBarGraphWidth.allCases {
            settings.graphWidth = width
            widths.append(Double(render(.cpu, settings, history, snapshot).size.width))
        }
        XCTAssertEqual(widths, widths.sorted())
        XCTAssertLessThan(widths[0], widths[2])
    }

    func testTextSizeScalesTheItem() {
        let (history, snapshot) = history()
        var settings = MenuBarModuleSettings.defaults(for: .cpu)
        var widths: [Double] = []
        for size in MenuBarTextSize.allCases {
            settings.textSize = size
            widths.append(Double(render(.cpu, settings, history, snapshot).size.width))
        }
        XCTAssertLessThan(widths[0], widths[2])
    }

    func testGroupedStylesRenderAndDiffer() {
        let (history, snapshot) = history()
        var keys = Set<String>()
        for style in MenuBarGroupedStyle.allCases {
            var preferences = MenuBarPreferences()
            preferences.groupedStyle = style
            let state = MenuBarRenderer.groupedState(preferences: preferences, snapshot: snapshot, history: history, attention: false)
            let image = MenuBarRenderer.grouped(state)
            XCTAssertEqual(image.size.height, MenuBarRenderer.height)
            keys.insert(MenuBarRenderer.groupedKey(state).parts.joined(separator: "|"))
        }
        XCTAssertEqual(keys.count, MenuBarGroupedStyle.allCases.count)
    }

    func testAttentionDotNeverChangesTheGroupedItemWidth() {
        let (history, snapshot) = history()
        for style in MenuBarGroupedStyle.allCases {
            var preferences = MenuBarPreferences()
            preferences.groupedStyle = style
            preferences.groupedBadge = true
            let calm = MenuBarRenderer.grouped(MenuBarRenderer.groupedState(preferences: preferences, snapshot: snapshot, history: history, attention: false))
            let alert = MenuBarRenderer.grouped(MenuBarRenderer.groupedState(preferences: preferences, snapshot: snapshot, history: history, attention: true))
            XCTAssertEqual(calm.size.width, alert.size.width, style.rawValue)
        }
    }

    func testValueStyleShowsTheMetricBesideItsSymbol() {
        let (history, snapshot) = history()
        var preferences = MenuBarPreferences()
        preferences.groupedStyle = .value
        let state = MenuBarRenderer.groupedState(preferences: preferences, snapshot: snapshot, history: history, attention: false)
        XCTAssertFalse(state.text.isEmpty)
        XCTAssertGreaterThan(MenuBarRenderer.grouped(state).size.width, 30)
    }

    /// A colored item keeps its label in the menu bar's label color: only the value and graphic take the
    /// accent.
    func testColoredItemKeepsItsLabelInTheLabelColor() throws {
        let (history, snapshot) = history()
        var settings = MenuBarModuleSettings.defaults(for: .cpu)
        settings.accent = .red
        settings.showLabel = true
        settings.showIcon = false
        let dark = try XCTUnwrap(NSAppearance(named: .darkAqua))
        let image = render(.cpu, settings, history, snapshot, appearance: dark)
        let rep = try XCTUnwrap(bitmap(image, scale: 4))
        var labelPixels = 0, valuePixels = 0
        for y in 0..<rep.pixelsHigh {
            for x in 0..<rep.pixelsWide {
                guard let color = rep.colorAt(x: x, y: y), color.alphaComponent > 0.6 else { continue }
                let saturated = color.redComponent - color.blueComponent > 0.25
                if y < rep.pixelsHigh / 2 { if !saturated { labelPixels += 1 } } else if saturated { valuePixels += 1 }
            }
        }
        XCTAssertGreaterThan(labelPixels, 20, "the label above the value stays neutral")
        XCTAssertGreaterThan(valuePixels, 20, "the value takes the accent")
    }

    /// On a 1× display every bar of a bar graph and of the core meter lands on whole pixels: no half-covered
    /// columns blur the bars into a gray smear.
    func testBarEdgesAreCrispOnNonRetinaDisplays() throws {
        let (history, snapshot) = history()
        for style in [MenuBarDisplayStyle.graph, .cores] {
            var settings = MenuBarModuleSettings.defaults(for: .cpu)
            settings.style = style
            settings.graphKind = .bars
            settings.showValue = false
            settings.showIcon = false
            settings.showLabel = false
            let rep = try XCTUnwrap(bitmap(render(.cpu, settings, history, snapshot), scale: 1))
            // The bottom row inside the frame, where every bar has ink.
            let row = rep.pixelsHigh - 1 - Int(((MenuBarRenderer.height - 16) / 2).rounded()) - 2
            let alphas = (0..<rep.pixelsWide).map { rep.colorAt(x: $0, y: row)?.alphaComponent ?? 0 }
            let full = alphas.max() ?? 1
            let blurred = alphas.filter { $0 > 0.45 && $0 < full - 0.15 }
            XCTAssertLessThanOrEqual(blurred.count, 2, "\(style): \(alphas.map { String(format: "%.2f", $0) })")
        }
    }

    /// A charging accessory gets a bolt before its value: wider item, new cache key; the icon-only style has no room.
    func testChargingBoltWidensTheBluetoothItemAndChangesItsKey() {
        let (history, snapshot) = history()
        let mouse = BluetoothBatteryDevice(address: "M", name: "MX Master", kind: .mouse, levels: .init(main: 40), charging: true)
        func item(showCharging: Bool, style: MenuBarDisplayStyle = .value) -> (width: CGFloat, key: MenuBarRenderer.Key) {
            var settings = MenuBarModuleSettings.defaults(for: .bluetooth)
            settings.style = style
            settings.showCharging = showCharging
            let reading = MenuBarFormatter.bluetoothReading([mouse], showCharging: settings.showCharging)
            let image = MenuBarRenderer.module(.bluetooth, settings: settings, reading: reading, snapshot: snapshot, history: history)
            return (image.size.width, MenuBarRenderer.moduleKey(.bluetooth, settings: settings, reading: reading, snapshot: snapshot, history: history))
        }
        let bolt = item(showCharging: true), plain = item(showCharging: false)
        XCTAssertGreaterThan(bolt.width, plain.width)
        XCTAssertNotEqual(bolt.key, plain.key)
        XCTAssertEqual(item(showCharging: true, style: .icon).width, item(showCharging: false, style: .icon).width)
    }

    func testRenderKeyChangesWithEveryAppearanceOption() {
        let (history, snapshot) = history()
        func key(_ change: (inout MenuBarModuleSettings) -> Void) -> MenuBarRenderer.Key {
            var settings = MenuBarModuleSettings.defaults(for: .cpu)
            settings.style = .graph
            change(&settings)
            let reading = MenuBarFormatter.reading(.cpu, settings: settings, snapshot: snapshot, binaryUnits: true)
            return MenuBarRenderer.moduleKey(.cpu, settings: settings, reading: reading, snapshot: snapshot, history: history)
        }
        let base = key { _ in }
        XCTAssertNotEqual(base, key { $0.graphKind = .line })
        XCTAssertNotEqual(base, key { $0.graphWidth = .wide })
        XCTAssertNotEqual(base, key { $0.textSize = .large })
        XCTAssertNotEqual(base, key { $0.labelPosition = .beside })
        XCTAssertNotEqual(base, key { $0.accent = .pink })
    }

    // MARK: Per-item parts

    /// Every combination of icon, label and value on the value style, as an item for each.
    private func partCombinations() -> [(String, MenuBarItemParts)] {
        [("icon", MenuBarItemParts(icon: true, label: false, value: false)),
         ("label", MenuBarItemParts(icon: false, label: true, value: false)),
         ("icon+label", MenuBarItemParts(icon: true, label: true, value: false)),
         ("value", MenuBarItemParts(icon: false, label: false, value: true)),
         ("icon+value", MenuBarItemParts(icon: true, label: false, value: true)),
         ("label+value", MenuBarItemParts(icon: false, label: true, value: true)),
         ("all", MenuBarItemParts(icon: true, label: true, value: true))]
    }

    func testEveryPartCombinationDrawsADistinctItem() {
        let (history, snapshot) = history()
        var widths: [String: CGFloat] = [:]
        var keys = Set<MenuBarRenderer.Key>()
        for (name, parts) in partCombinations() {
            var settings = MenuBarModuleSettings.defaults(for: .disk)
            settings.parts = parts
            let reading = MenuBarFormatter.reading(.disk, settings: settings, snapshot: snapshot, binaryUnits: true)
            let image = MenuBarRenderer.module(.disk, settings: settings, reading: reading, snapshot: snapshot, history: history)
            XCTAssertEqual(image.size.height, MenuBarRenderer.height, name)
            widths[name] = image.size.width
            keys.insert(MenuBarRenderer.moduleKey(.disk, settings: settings, reading: reading, snapshot: snapshot, history: history))
        }
        XCTAssertEqual(keys.count, partCombinations().count)
        XCTAssertLessThan(widths["icon"] ?? 0, widths["icon+label"] ?? 0)
        XCTAssertLessThan(widths["label"] ?? 0, widths["icon+label"] ?? 0)
        XCTAssertLessThan(widths["value"] ?? 0, widths["icon+value"] ?? 0)
    }

    /// The graphic of a level style takes the icon's place: switching the icon part on draws the same item.
    func testLevelStylesDrawNoSymbolBesideTheirGraphic() {
        let (history, snapshot) = history()
        for module in MenuBarModule.allCases {
            for style in module.styleOptions where style.drawsLevel {
                var withIcon = MenuBarModuleSettings.defaults(for: module)
                withIcon.style = style
                withIcon.parts = MenuBarItemParts(icon: true, label: false, value: true)
                var without = withIcon
                without.parts = MenuBarItemParts(icon: false, label: false, value: true)
                let a = render(module, withIcon, history, snapshot, external: sample(module))
                let b = render(module, without, history, snapshot, external: sample(module))
                XCTAssertEqual(a.tiffRepresentation, b.tiffRepresentation, "\(module) \(style)")
            }
        }
    }

    /// Icon only and the value style draw the same glyph: the value style only adds the value beside it.
    func testIconOnlyAndValueStyleDrawTheSameSymbol() throws {
        let (history, snapshot) = history()
        for module in MenuBarModule.allCases where module.styleOptions.contains(.icon) && module.styleOptions.contains(.value) {
            var iconOnly = MenuBarModuleSettings.defaults(for: module)
            iconOnly.style = .icon
            // The VPN lock is a badge before the value, not part of the icon.
            iconOnly.showVPN = false
            var value = iconOnly
            value.style = .value
            value.parts = MenuBarItemParts(icon: true, label: false, value: false)
            for scale: CGFloat in [1, 2] {
                let a = try XCTUnwrap(bitmap(render(module, iconOnly, history, snapshot, external: sample(module)), scale: scale))
                let b = try XCTUnwrap(bitmap(render(module, value, history, snapshot, external: sample(module)), scale: scale))
                XCTAssertEqual(a.pixelsWide, b.pixelsWide, "\(module) @\(scale)x")
                XCTAssertEqual(a.tiffRepresentation, b.tiffRepresentation, "\(module) @\(scale)x")
            }
        }
    }

    /// Symbols are drawn at the menu bar font's size, as macOS draws a status item's symbol, for every module and
    /// text size, and never stretched past it or into the item's top or bottom row.
    func testSymbolsUseTheMenuBarFontSizeAndStayInsideTheItem() throws {
        let (history, snapshot) = history()
        for module in MenuBarModule.allCases {
            for size in MenuBarTextSize.allCases {
                var settings = MenuBarModuleSettings.defaults(for: module)
                settings.style = .icon
                settings.textSize = size
                let reading = MenuBarFormatter.reading(module, settings: settings, snapshot: snapshot, binaryUnits: true, external: sample(module))
                let name = MenuBarRenderer.itemSymbol(module, settings: settings, reading: reading, snapshot: snapshot)
                let pointSize = NSFont.menuBarFont(ofSize: 0).pointSize * CGFloat(size.scale)
                let natural = try XCTUnwrap(NSImage(systemSymbolName: name, accessibilityDescription: nil)?
                    .withSymbolConfiguration(.init(pointSize: pointSize, weight: .regular))).size
                let image = render(module, settings, history, snapshot, external: sample(module))
                let context = "\(module) \(name) \(size)"
                XCTAssertEqual(image.size.width, ceil(natural.width), accuracy: 0.01, context)
                let ink = try XCTUnwrap(inkRows(image), context)
                XCTAssertGreaterThanOrEqual(ink.low, 1, context)
                XCTAssertLessThanOrEqual(ink.high, MenuBarRenderer.height - 1, context)
                XCTAssertEqual((ink.low + ink.high) / 2, MenuBarRenderer.height / 2, accuracy: 1.5, "centered \(context)")
            }
        }
    }

    /// Runs of columns (in pixels at `scale`) that have ink.
    private func inkRuns(_ image: NSImage, scale: CGFloat) throws -> [ClosedRange<Int>] {
        let rep = try XCTUnwrap(bitmap(image, scale: scale))
        var runs: [ClosedRange<Int>] = []
        for x in 0..<rep.pixelsWide {
            let inked = (0..<rep.pixelsHigh).contains { (rep.colorAt(x: x, y: $0)?.alphaComponent ?? 0) > 0.25 }
            guard inked else { continue }
            if let last = runs.last, last.upperBound == x - 1 { runs[runs.count - 1] = last.lowerBound...x } else { runs.append(x...x) }
        }
        return runs
    }

    /// A value sits next to the symbol before it, as a status item's title does, however wide the reserve it
    /// keeps for longer values: the spare room goes to the far edge, not between the symbol and the text.
    func testValueSitsNextToItsSymbol() throws {
        let (history, snapshot) = history()
        let weather = MenuBarReading(lines: ["22°"], reserve: ["−88°"], fraction: nil, magnitude: 22, accessibility: "x", symbol: "sun.max.fill")
        for (module, external) in [(MenuBarModule.weather, weather), (.power, nil), (.cpu, nil), (.awake, sample(.awake))] {
            var settings = MenuBarModuleSettings.defaults(for: module)
            settings.parts = MenuBarItemParts(icon: true, label: false, value: true)
            settings.showVPN = false
            let runs = try inkRuns(render(module, settings, history, snapshot, external: external), scale: 1)
            XCTAssertGreaterThanOrEqual(runs.count, 2, "\(module)")
            let gap = runs[1].lowerBound - runs[0].upperBound - 1
            if module == .weather {
                // macOS leaves 5 px between a status item's sun.max.fill and its title "22°" at 1x.
                XCTAssertEqual(gap, 5, accuracy: 1, "\(module)")
            } else {
                // Only the glyphs' own side bearings (the "%" sign's is wide) add to the gap now.
                XCTAssertLessThanOrEqual(gap, 8, "\(module)")
                XCTAssertGreaterThanOrEqual(gap, 3, "\(module)")
            }
        }
    }

    /// An item whose value has nothing to say (Keep Awake while off) is just its symbol: no empty room after it,
    /// so the glyph stays centered in its status item.
    func testEmptyValueLeavesNoRoomAfterTheSymbol() throws {
        let (history, snapshot) = history()
        let off = MenuBarFormatter.awakeReading(nil)
        var value = MenuBarModuleSettings.defaults(for: .awake)
        XCTAssertEqual(value.style, .value)
        var iconOnly = value
        iconOnly.style = .icon
        let a = render(.awake, value, history, snapshot, external: off)
        let b = render(.awake, iconOnly, history, snapshot, external: off)
        XCTAssertEqual(a.size, b.size)
        XCTAssertEqual(try XCTUnwrap(bitmap(a, scale: 2)).tiffRepresentation, try XCTUnwrap(bitmap(b, scale: 2)).tiffRepresentation)
        value.showLabel = true
        let labelled = try inkRuns(render(.awake, value, history, snapshot, external: off), scale: 1)
        let width = render(.awake, value, history, snapshot, external: off).size.width
        XCTAssertGreaterThanOrEqual(CGFloat(try XCTUnwrap(labelled.last).upperBound), width - 3, "no trailing gap after the label")
    }

    /// Keep Awake while off has no level: its pie, ring or bar would be an empty shape, so the item shows its cup.
    func testLevelStyleWithoutALevelShowsTheSymbol() throws {
        let (history, snapshot) = history()
        let off = MenuBarFormatter.awakeReading(nil)
        var iconOnly = MenuBarModuleSettings.defaults(for: .awake)
        iconOnly.style = .icon
        let expected = try XCTUnwrap(bitmap(render(.awake, iconOnly, history, snapshot, external: off), scale: 2)).tiffRepresentation
        for style in [MenuBarDisplayStyle.pie, .ring, .bar] {
            var settings = MenuBarModuleSettings.defaults(for: .awake)
            settings.style = style
            XCTAssertEqual(try XCTUnwrap(bitmap(render(.awake, settings, history, snapshot, external: off), scale: 2)).tiffRepresentation,
                           expected, "\(style)")
            let empty = MenuBarReading(lines: [""], reserve: [""], fraction: 0, magnitude: nil, accessibility: "x", symbol: off.symbol)
            XCTAssertNotEqual(MenuBarRenderer.moduleKey(.awake, settings: settings, reading: off, snapshot: snapshot, history: history),
                              MenuBarRenderer.moduleKey(.awake, settings: settings, reading: empty, snapshot: snapshot, history: history),
                              "\(style): no level and a level of 0 draw different items")
            let running = render(.awake, settings, history, snapshot, external: sample(.awake))
            XCTAssertNotEqual(try XCTUnwrap(bitmap(running, scale: 2)).tiffRepresentation, expected, "\(style) running draws its graphic")
        }
    }

    /// Before the first sample a system metric has no level either, but it keeps its graphic so the item doesn't
    /// change shape at launch.
    func testSystemMetricKeepsItsGraphicBeforeTheFirstSample() throws {
        let empty = MenuBarHistory()
        var gauge = MenuBarModuleSettings.defaults(for: .cpu)
        gauge.style = .gauge
        let reading = MenuBarFormatter.reading(.cpu, settings: gauge, snapshot: nil, binaryUnits: true)
        XCTAssertFalse(MenuBarRenderer.hasNoLevel(.cpu, settings: gauge, reading: reading))
        var iconOnly = gauge
        iconOnly.style = .icon
        let gaugeImage = MenuBarRenderer.module(.cpu, settings: gauge, reading: reading, snapshot: nil, history: empty)
        let iconImage = MenuBarRenderer.module(.cpu, settings: iconOnly, reading: reading, snapshot: nil, history: empty)
        XCTAssertNotEqual(try XCTUnwrap(bitmap(gaugeImage, scale: 2)).tiffRepresentation, try XCTUnwrap(bitmap(iconImage, scale: 2)).tiffRepresentation)
    }

    /// A narrow symbol is not padded on one side to a minimum width, which would push it off center.
    func testNarrowSymbolIsNotPaddedToAMinimumWidth() {
        let (history, snapshot) = history()
        var settings = MenuBarModuleSettings.defaults(for: .cpu)
        settings.parts = MenuBarItemParts(icon: true, label: false, value: false)
        settings.customSymbol = "exclamationmark"
        let width = render(.cpu, settings, history, snapshot).size.width
        let natural = NSImage(systemSymbolName: "exclamationmark", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: NSFont.menuBarFont(ofSize: 0).pointSize, weight: .regular))?.size.width ?? 0
        XCTAssertEqual(width, ceil(natural))
    }

    func testItemsWithoutPartsRenderAsBefore() {
        let (history, snapshot) = history()
        for module in MenuBarModule.allCases {
            for style in module.styleOptions {
                var legacy = MenuBarModuleSettings.defaults(for: module)
                legacy.style = style
                legacy.showIcon = true
                // What the parts resolve to, chosen explicitly: the same drawing as following the style.
                var chosen = legacy
                chosen.parts = legacy.styleParts
                let a = render(module, legacy, history, snapshot, external: sample(module))
                let b = render(module, chosen, history, snapshot, external: sample(module))
                XCTAssertEqual(a.size, b.size, "\(module) \(style)")
                XCTAssertEqual(a.tiffRepresentation, b.tiffRepresentation, "\(module) \(style)")
            }
        }
    }

    func testCustomSymbolAndLabelChangeTheItem() {
        let (history, snapshot) = history()
        func key(_ change: (inout MenuBarModuleSettings) -> Void) -> (MenuBarRenderer.Key, CGFloat) {
            var settings = MenuBarModuleSettings.defaults(for: .disk)
            settings.showIcon = true
            change(&settings)
            let reading = MenuBarFormatter.reading(.disk, settings: settings, snapshot: snapshot, binaryUnits: true)
            return (MenuBarRenderer.moduleKey(.disk, settings: settings, reading: reading, snapshot: snapshot, history: history),
                    render(.disk, settings, history, snapshot).size.width)
        }
        let base = key { _ in }
        XCTAssertNotEqual(base.0, key { $0.customSymbol = "externaldrive.fill" }.0)
        XCTAssertEqual(key { $0.customSymbol = "no.such.symbol.anywhere" }.0.parts[1], MenuBarModule.disk.symbol,
                       "a symbol this macOS lacks falls back to the module's")
        XCTAssertGreaterThan(key { $0.customLabel = "WWWWWW" }.1, base.1)
        XCTAssertLessThan(key { $0.density = .compact }.1, base.1)
    }

    func testOfflineNetworkKeepsItsGlyphOverACustomSymbol() {
        var snapshot = history().1
        snapshot.connectivity = ConnectivitySnapshot(online: false, link: .none, vpnActive: false, wifiRSSI: nil, pingMilliseconds: nil)
        var settings = MenuBarModuleSettings.defaults(for: .network)
        settings.customSymbol = "globe"
        let reading = MenuBarFormatter.reading(.network, settings: settings, snapshot: snapshot)
        XCTAssertEqual(MenuBarRenderer.itemSymbol(.network, settings: settings, reading: reading, snapshot: snapshot), "wifi.slash")
        snapshot.connectivity = ConnectivitySnapshot(online: true, link: .wifi, vpnActive: false, wifiRSSI: -50, pingMilliseconds: 20)
        XCTAssertEqual(MenuBarRenderer.itemSymbol(.network, settings: settings, reading: reading, snapshot: snapshot), "globe")
    }

    func testTrailingIconMovesToTheRightEdge() throws {
        let (history, snapshot) = history()
        var settings = MenuBarModuleSettings.defaults(for: .cpu)
        settings.parts = MenuBarItemParts(icon: true, label: false, value: true)
        let leading = render(.cpu, settings, history, snapshot)
        settings.iconPosition = .trailing
        let trailing = render(.cpu, settings, history, snapshot)
        XCTAssertEqual(leading.size.width, trailing.size.width)
        XCTAssertNotEqual(leading.tiffRepresentation, trailing.tiffRepresentation)
    }

    /// An icon-only item has nothing else to show an alarm or accent, so its icon takes the color.
    func testIconOnlyItemTakesTheAlarmColor() throws {
        let (history, snapshot) = history()
        var settings = MenuBarModuleSettings.defaults(for: .cpu)
        settings.parts = MenuBarItemParts(icon: true, label: false, value: false)
        settings.accent = .red
        let dark = try XCTUnwrap(NSAppearance(named: .darkAqua))
        let rep = try XCTUnwrap(bitmap(render(.cpu, settings, history, snapshot, appearance: dark), scale: 4))
        var saturated = 0
        for y in 0..<rep.pixelsHigh {
            for x in 0..<rep.pixelsWide {
                guard let color = rep.colorAt(x: x, y: y), color.alphaComponent > 0.6 else { continue }
                if color.redComponent - color.blueComponent > 0.25 { saturated += 1 }
            }
        }
        XCTAssertGreaterThan(saturated, 20)
    }

    func testEveryCatalogSymbolExistsOnThisMacOS() {
        let missing = MenuBarSymbolCatalog.all.filter { MenuBarRenderer.existingSymbol($0) == nil }
            + MenuBarModule.allCases.flatMap(MenuBarSymbolCatalog.suggestions(for:)).filter { MenuBarRenderer.existingSymbol($0) == nil }
        XCTAssertEqual(missing, [])
    }

    /// Rows (in points from the bottom) between which the image has ink.
    private func inkRows(_ image: NSImage) -> (low: CGFloat, high: CGFloat)? {
        let scale: CGFloat = 4
        let width = Int(image.size.width * scale), height = Int(image.size.height * scale)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        rep.size = image.size
        guard let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        image.draw(in: NSRect(origin: .zero, size: image.size))
        NSGraphicsContext.restoreGraphicsState()
        var low = height, high = -1
        for y in 0..<height {
            for x in 0..<width where (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.3 {
                low = min(low, height - 1 - y)
                high = max(high, height - 1 - y)
            }
        }
        return high < 0 ? nil : (CGFloat(low) / scale, CGFloat(high + 1) / scale)
    }

    func testStackedTextIsCenteredVerticallyForEveryAlignmentAndSize() throws {
        let (history, snapshot) = history()
        for size in MenuBarTextSize.allCases {
            for alignment in MenuBarTextAlignment.allCases {
                var settings = MenuBarModuleSettings.defaults(for: .cpu)
                settings.textSize = size
                settings.textAlignment = alignment
                let stacked = try XCTUnwrap(inkRows(render(.cpu, settings, history, snapshot)))
                // "CPU" over "%50": no descenders, so the ink block must sit in the middle of the 22-pt item.
                XCTAssertEqual(stacked.low, MenuBarRenderer.height - stacked.high, accuracy: 1.5, "stacked \(size) \(alignment)")
                var network = MenuBarModuleSettings.defaults(for: .network)
                network.textSize = size
                network.textAlignment = alignment
                network.showVPN = false
                let two = try XCTUnwrap(inkRows(render(.network, network, history, snapshot)))
                XCTAssertEqual(two.low, MenuBarRenderer.height - two.high, accuracy: 2.0, "two lines \(size) \(alignment)")
            }
        }
    }

    func testSingleLineValueIsCenteredVertically() throws {
        let (history, snapshot) = history()
        var settings = MenuBarModuleSettings.defaults(for: .cpu)
        settings.showLabel = false
        let ink = try XCTUnwrap(inkRows(render(.cpu, settings, history, snapshot)))
        XCTAssertEqual(ink.low, MenuBarRenderer.height - ink.high, accuracy: 1.0)
    }

    func testAlignmentMovesTheStackedLabel() throws {
        let (history, snapshot) = history()
        func leftInk(_ alignment: MenuBarTextAlignment) -> CGFloat {
            var settings = MenuBarModuleSettings.defaults(for: .cpu)
            settings.textAlignment = alignment
            let image = render(.cpu, settings, history, snapshot)
            return inkColumns(image).low
        }
        XCTAssertLessThan(leftInk(.leading), leftInk(.trailing) + 0.01)
    }

    private func inkColumns(_ image: NSImage) -> (low: CGFloat, high: CGFloat) {
        let scale: CGFloat = 4
        let width = Int(image.size.width * scale), height = Int(image.size.height * scale)
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = image.size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(origin: .zero, size: image.size))
        NSGraphicsContext.restoreGraphicsState()
        // Ink of the top text row only (the label), so alignment shows in its left edge.
        var low = width, high = -1
        for y in 0..<(height / 3) { for x in 0..<width where (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.3 { low = min(low, x); high = max(high, x) } }
        return (CGFloat(low) / scale, CGFloat(high + 1) / scale)
    }

    func testContactSheets() throws {
        guard let directory = ProcessInfo.processInfo.environment["MACPOCKET_MENUBAR_GALLERY"] else { throw XCTSkip("Set MACPOCKET_MENUBAR_GALLERY to write contact sheets.") }
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        let (history, snapshot) = history()
        for dark in [false, true] {
            let surface = MenuBarSurface(dark: dark)
            var rows: [(String, [NSImage])] = []
            for module in MenuBarModule.allCases {
                var images: [NSImage] = []
                for style in module.styleOptions {
                    var settings = MenuBarModuleSettings.defaults(for: module)
                    settings.style = style
                    settings.showLabel = true
                    settings.showIcon = true
                    images.append(render(module, settings, history, snapshot, external: sample(module)))
                    if style == .graph {
                        for kind in [MenuBarGraphKind.line, .area] {
                            settings.graphKind = kind
                            images.append(render(module, settings, history, snapshot, external: sample(module)))
                        }
                        settings.graphKind = .area
                        settings.graphWidth = .wide
                        images.append(render(module, settings, history, snapshot, external: sample(module)))
                    }
                }
                for accent in MenuBarAccent.allCases where accent != .automatic {
                    var settings = MenuBarModuleSettings.defaults(for: module)
                    settings.accent = accent
                    images.append(render(module, settings, history, snapshot, external: sample(module)))
                }
                var critical = MenuBarModuleSettings.defaults(for: module)
                critical.colorMode = .thresholds
                critical.warningThreshold = 1
                critical.criticalThreshold = 2
                if critical.value.thresholdUnit != nil { images.append(render(module, critical, history, snapshot, external: sample(module))) }
                rows.append((module.rawValue, images))
            }
            for (title, module, value) in [("align cpu", MenuBarModule.cpu, MenuBarValue.cpuTotal), ("align net", .network, .networkUpDown),
                                           ("align disk", .disk, .diskReadWrite), ("align mem", .memory, .memoryUsedBytes)] {
                var images: [NSImage] = []
                for size in MenuBarTextSize.allCases {
                    for alignment in MenuBarTextAlignment.allCases {
                        var settings = MenuBarModuleSettings.defaults(for: module)
                        settings.value = value
                        settings.textAlignment = alignment
                        settings.textSize = size
                        settings.showLabel = true
                        images.append(render(module, settings, history, snapshot))
                    }
                    var beside = MenuBarModuleSettings.defaults(for: module)
                    beside.value = value
                    beside.textSize = size
                    beside.labelPosition = .beside
                    beside.showLabel = true
                    beside.showIcon = true
                    images.append(render(module, beside, history, snapshot))
                }
                rows.append((title, images))
            }
            for module in [MenuBarModule.disk, .cpu, .network] {
                var images: [NSImage] = []
                for (_, parts) in partCombinations() {
                    var settings = MenuBarModuleSettings.defaults(for: module)
                    settings.parts = parts
                    images.append(render(module, settings, history, snapshot))
                }
                var variant = MenuBarModuleSettings.defaults(for: module)
                variant.parts = MenuBarItemParts(icon: true, label: false, value: true)
                variant.iconPosition = .trailing
                images.append(render(module, variant, history, snapshot))
                variant.iconPosition = .leading
                variant.customSymbol = module == .disk ? "externaldrive.fill" : module == .cpu ? "flame.fill" : "globe"
                variant.density = .compact
                images.append(render(module, variant, history, snapshot))
                var custom = MenuBarModuleSettings.defaults(for: module)
                custom.parts = MenuBarItemParts(icon: false, label: true, value: true)
                custom.customLabel = module == .disk ? "SSD" : module == .cpu ? "İŞL" : "NET"
                custom.rateUnit = .bits
                images.append(render(module, custom, history, snapshot))
                var alarm = MenuBarModuleSettings.defaults(for: module)
                alarm.parts = MenuBarItemParts(icon: true, label: false, value: false)
                alarm.accent = .orange
                images.append(render(module, alarm, history, snapshot))
                rows.append(("parts " + module.rawValue, images))
            }
            // Keep Awake while off in every style, and Weather with and without its symbol.
            var states: [NSImage] = []
            for style in MenuBarModule.awake.styleOptions {
                var settings = MenuBarModuleSettings.defaults(for: .awake)
                settings.style = style
                states.append(render(.awake, settings, history, snapshot, external: MenuBarFormatter.awakeReading(nil)))
            }
            let weather = MenuBarReading(lines: ["22°"], reserve: ["−88°"], fraction: nil, magnitude: 22, accessibility: "x", symbol: "sun.max.fill")
            for parts in [MenuBarItemParts(icon: true, label: false, value: true), MenuBarItemParts(icon: false, label: false, value: true)] {
                var settings = MenuBarModuleSettings.defaults(for: .weather)
                settings.parts = parts
                states.append(render(.weather, settings, history, snapshot, external: weather))
            }
            rows.append(("awake off, wx", states))
            var grouped: [NSImage] = []
            for style in MenuBarGroupedStyle.allCases {
                var preferences = MenuBarPreferences()
                preferences.groupedStyle = style
                grouped.append(MenuBarRenderer.grouped(MenuBarRenderer.groupedState(preferences: preferences, snapshot: snapshot, history: history, attention: style == .ring)))
            }
            rows.append(("grouped", grouped))
            try sheet(rows, surface: surface).write(to: URL(fileURLWithPath: directory).appendingPathComponent(dark ? "dark.png" : "light.png"))
        }
    }

    private func sheet(_ rows: [(String, [NSImage])], surface: MenuBarSurface) -> Data {
        // 1 shows what a non-Retina display gets; the default 3 is for close inspection.
        let scale = CGFloat(Double(ProcessInfo.processInfo.environment["MACPOCKET_MENUBAR_GALLERY_SCALE"] ?? "") ?? 3), rowHeight: CGFloat = 30, labelWidth: CGFloat = 70, gap: CGFloat = 14
        let width = (rows.map { $0.1.reduce(labelWidth) { $0 + $1.size.width + gap } }.max() ?? 400) + 20
        let height = rowHeight * CGFloat(rows.count) + 10
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(width * scale), pixelsHigh: Int(height * scale), bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = NSSize(width: width, height: height)
        let context = NSGraphicsContext(bitmapImageRep: rep)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        surface.appearance.performAsCurrentDrawingAppearance {
            (surface.dark ? NSColor(white: 0.18, alpha: 1) : NSColor(white: 0.93, alpha: 1)).setFill()
            NSRect(x: 0, y: 0, width: width, height: height).fill()
            for (rowIndex, row) in rows.enumerated() {
                let y = height - CGFloat(rowIndex + 1) * rowHeight - 2
                (row.0 as NSString).draw(at: NSPoint(x: 6, y: y + 8), withAttributes: [.font: NSFont.systemFont(ofSize: 9), .foregroundColor: surface.foreground])
                var x = labelWidth
                for image in row.1 {
                    surface.flatten(image).draw(in: NSRect(x: x, y: y + 4, width: image.size.width, height: image.size.height))
                    x += image.size.width + gap
                }
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])!
    }

    func testColorfulWeatherSymbolIsAColoredImageWithReadableClouds() {
        var settings = MenuBarModuleSettings.defaults(for: .weather)
        let reading = MenuBarReading(lines: ["18°"], reserve: ["18°"], fraction: nil, magnitude: 18, accessibility: "")
        let (history, snapshot) = history()
        XCTAssertTrue(MenuBarRenderer.module(.weather, settings: settings, reading: reading, snapshot: snapshot, history: history).isTemplate)
        settings.colorfulSymbol = true
        // Template images are tinted in one color by the bar; a colorful symbol must keep its own.
        XCTAssertFalse(MenuBarRenderer.module(.weather, settings: settings, reading: reading, snapshot: snapshot, history: history,
                                              appearance: NSAppearance(named: .aqua)).isTemplate)
        XCTAssertEqual(MenuBarRenderer.weatherPalette("sun.max.fill"), [.systemYellow])
        XCTAssertEqual(MenuBarRenderer.weatherPalette("cloud.rain.fill").last, .systemBlue)
        XCTAssertEqual(MenuBarRenderer.weatherPalette("cloud.snow.fill").last, .systemCyan)
        // Clouds and the moon are never drawn white, which a light menu bar would hide.
        XCTAssertFalse(MenuBarRenderer.weatherPalette("cloud.fog.fill").contains(.white))
    }
}
