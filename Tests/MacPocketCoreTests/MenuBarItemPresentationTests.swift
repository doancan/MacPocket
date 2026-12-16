import XCTest
@testable import MacPocketCore

/// Per-item parts (icon, label, value), the item's own symbol and label, density, speed unit, visibility rules and
/// copying a look to every item.
final class MenuBarItemPresentationTests: XCTestCase {
    // MARK: Following the style

    /// What the renderer decided before items had parts of their own, written out from that code, with one change
    /// (ADR 0029): a level style's graphic takes the icon's place, so only the offline glyph adds a symbol to it.
    private func legacyLayout(_ settings: MenuBarModuleSettings, lines: Int, offline: Bool) -> MenuBarItemLayout {
        if settings.style == .icon {
            return MenuBarItemLayout(symbolOnly: true, icon: true, label: nil, value: false, graphic: false)
        }
        let showText = settings.style == .value || settings.showValue
        let twoLines = lines > 1
        let stacked: Bool = switch settings.labelPosition {
        case .automatic, .above: settings.showLabel && showText && !twoLines
        case .beside: false
        }
        let side = settings.showLabel && !stacked
        let icon = (settings.showIcon && !settings.style.drawsLevel) || offline
        return MenuBarItemLayout(icon: icon, label: stacked ? .stacked : side ? .beside : nil,
                                 value: showText, graphic: settings.style.drawsLevel)
    }

    func testItemsWithoutPartsDrawExactlyWhatTheirStyleDrewBefore() {
        var compared = 0
        for style in MenuBarDisplayStyle.allCases {
            for icon in [false, true] {
                for label in [false, true] {
                    for value in [false, true] {
                        for position in MenuBarLabelPosition.allCases {
                            for lines in [1, 2] {
                                for offline in [false, true] {
                                    let settings = MenuBarModuleSettings(style: style, showLabel: label, showIcon: icon, showValue: value,
                                                                         value: .cpuTotal, labelPosition: position)
                                    XCTAssertNil(settings.parts)
                                    XCTAssertEqual(settings.layout(lineCount: lines, offline: offline),
                                                   legacyLayout(settings, lines: lines, offline: offline),
                                                   "\(style) icon \(icon) label \(label) value \(value) \(position) lines \(lines) offline \(offline)")
                                    compared += 1
                                }
                            }
                        }
                    }
                }
            }
        }
        XCTAssertEqual(compared, MenuBarDisplayStyle.allCases.count * 2 * 2 * 2 * 3 * 2 * 2)
    }

    func testEveryModuleDefaultFollowsItsStyle() {
        for module in MenuBarModule.allCases {
            let settings = MenuBarPreferences().settings(for: module)
            XCTAssertTrue(settings.followsStyleParts, "\(module)")
            XCTAssertEqual(settings.iconPosition, .leading)
            XCTAssertEqual(settings.density, .standard)
            XCTAssertEqual(settings.visibility, .always)
            XCTAssertEqual(settings.customSymbol, "")
            XCTAssertEqual(settings.customLabel, "")
        }
    }

    // MARK: Choosing parts

    func testValueStyleCanShowOnlyTheLabelOrOnlyTheIcon() {
        var settings = MenuBarModuleSettings(style: .value, showLabel: true, showIcon: true, value: .diskFreeBytes)
        settings.valueShown = false
        XCTAssertEqual(settings.parts, MenuBarItemParts(icon: true, label: true, value: false))
        XCTAssertEqual(settings.layout(lineCount: 1), MenuBarItemLayout(icon: true, label: .beside, value: false, graphic: false, tintsMarks: true))

        settings.iconShown = false
        XCTAssertEqual(settings.layout(lineCount: 1).label, .beside)
        XCTAssertFalse(settings.layout(lineCount: 1).icon)

        settings.labelShown = false
        XCTAssertTrue(settings.labelShown, "the last part of an item without a graphic stays on")

        settings.iconShown = true
        settings.labelShown = false
        let iconOnly = settings.layout(lineCount: 1)
        XCTAssertEqual(iconOnly, MenuBarItemLayout(icon: true, label: nil, value: false, graphic: false, tintsMarks: true))
    }

    func testChoosingAPartKeepsTheOtherVisiblePartsAndFollowingTheStyleUndoesIt() {
        // A gauge user who hid the value and then switched to the value style still sees the value until a part is
        // chosen.
        var settings = MenuBarModuleSettings(style: .value, showLabel: false, showIcon: false, showValue: false, value: .cpuTotal)
        XCTAssertTrue(settings.valueShown)
        settings.iconShown = true
        XCTAssertEqual(settings.parts, MenuBarItemParts(icon: true, label: false, value: true))
        XCTAssertFalse(settings.showIcon, "the style's own inputs stay as they were")

        settings.followStyleParts()
        XCTAssertNil(settings.parts)
        XCTAssertEqual(settings.layout(lineCount: 1), MenuBarItemLayout(icon: false, label: nil, value: true, graphic: false),
                       "back to exactly what the style drew")

        var graph = MenuBarModuleSettings(style: .graph, showLabel: true, showIcon: false, showValue: true, value: .cpuTotal)
        graph.labelShown = false
        XCTAssertFalse(graph.layout(lineCount: 1).label != nil)
        graph.followStyleParts()
        XCTAssertEqual(graph.layout(lineCount: 1).label, .stacked)
    }

    /// Stats Bar › Tüm öğeler sets the switches of every module; a symbol-style item keeps no parts, so changing its
    /// style later still shows the value.
    func testSwitchesOnTheSymbolStyleSetOnlyItsStyleInputs() {
        var clipboard = MenuBarPreferences().settings(for: .clipboard)
        XCTAssertEqual(clipboard.style, .icon)
        clipboard.labelShown = true
        XCTAssertNil(clipboard.parts)
        XCTAssertTrue(clipboard.showLabel)
        clipboard.style = .value
        XCTAssertEqual(clipboard.layout(lineCount: 1).label, .stacked)
        XCTAssertTrue(clipboard.layout(lineCount: 1).value)
    }

    func testGraphicStylesCanHideEveryTextPart() {
        var settings = MenuBarModuleSettings(style: .graph, showLabel: true, showIcon: true, showValue: true, value: .cpuTotal)
        settings.iconShown = false
        settings.labelShown = false
        settings.valueShown = false
        let layout = settings.layout(lineCount: 1)
        XCTAssertEqual(layout, MenuBarItemLayout(icon: false, label: nil, value: false, graphic: true))
    }

    /// The graph, gauge, bar, pie, ring or cores is the item's icon: no symbol beside it, whatever the parts or the
    /// style's inputs say. The stored choice stays, so the icon comes back in the value style.
    func testLevelStylesNeverDrawASymbolBesideTheirGraphic() {
        let levelStyles = MenuBarDisplayStyle.allCases.filter(\.drawsLevel)
        XCTAssertEqual(Set(levelStyles), [.graph, .gauge, .bar, .pie, .ring, .cores])
        for style in levelStyles {
            for icon in [false, true] {
                for label in [false, true] {
                    for value in [false, true] {
                        var settings = MenuBarModuleSettings(style: style, showLabel: label, showIcon: icon, showValue: value, value: .diskFreeBytes)
                        XCTAssertFalse(settings.layout(lineCount: 1).icon, "\(style) following the style, icon \(icon)")
                        settings.parts = MenuBarItemParts(icon: icon, label: label, value: value)
                        let layout = settings.layout(lineCount: 1)
                        XCTAssertFalse(layout.icon, "\(style) parts \(icon) \(label) \(value)")
                        XCTAssertTrue(layout.graphic)
                        XCTAssertEqual(layout.value, value, "the value choice is kept")
                        XCTAssertEqual(layout.label != nil, label, "the label choice is kept")
                        XCTAssertTrue(settings.layout(lineCount: 1, offline: true).icon, "an offline network still shows its slashed glyph")
                    }
                }
            }
        }
        var disk = MenuBarModuleSettings(style: .gauge, value: .diskFreeBytes)
        disk.parts = MenuBarItemParts(icon: true, label: false, value: true)
        XCTAssertEqual(disk.parts?.icon, true, "the stored choice is not rewritten")
        disk.style = .value
        XCTAssertTrue(disk.layout(lineCount: 1).icon, "the icon returns with the value style")
    }

    /// A reading with no text draws no value: a label stands beside the icon instead of over an empty line, and an
    /// item that showed only the value falls back to its icon.
    func testEmptyReadingDrawsNoValue() {
        let awake = MenuBarModuleSettings(style: .value, showLabel: true, showIcon: true, value: .awakeRemaining)
        XCTAssertEqual(awake.layout(lineCount: 1).label, .stacked)
        XCTAssertEqual(awake.layout(lineCount: 1, valueIsEmpty: true),
                       MenuBarItemLayout(icon: true, label: .beside, value: false, graphic: false))
        var valueOnly = awake
        valueOnly.parts = MenuBarItemParts(icon: false, label: false, value: true)
        XCTAssertEqual(valueOnly.layout(lineCount: 1, valueIsEmpty: true).icon, true)
        XCTAssertEqual(valueOnly.parts, MenuBarItemParts(icon: false, label: false, value: true), "the stored choice is kept")
    }

    /// With no level to show, a level style draws as the value style: the icon returns in the graphic's place.
    func testLevelStyleWithoutALevelShowsItsIcon() {
        var ring = MenuBarModuleSettings(style: .ring, showLabel: false, showIcon: true, value: .awakeRemaining)
        XCTAssertEqual(ring.layout(lineCount: 1, valueIsEmpty: true, levelIsMissing: true),
                       MenuBarItemLayout(icon: true, label: nil, value: false, graphic: false))
        ring.parts = MenuBarItemParts(icon: false, label: true, value: false)
        XCTAssertEqual(ring.layout(lineCount: 1, valueIsEmpty: true, levelIsMissing: true),
                       MenuBarItemLayout(icon: false, label: .beside, value: false, graphic: false, tintsMarks: true))
        ring.parts = MenuBarItemParts(icon: false, label: false, value: false)
        XCTAssertTrue(ring.layout(lineCount: 1, valueIsEmpty: true, levelIsMissing: true).icon, "never empty")
    }

    func testEmptyPartsWithoutAGraphicFallBackToTheIcon() throws {
        let json = #"{"style":"value","value":"cpuTotal","parts":{"icon":false,"label":false,"value":false}}"#
        let decoded = try JSONDecoder().decode(MenuBarModuleSettings.self, from: Data(json.utf8))
        let settings = MenuBarPreferences(modules: [.cpu: decoded]).settings(for: .cpu)
        XCTAssertEqual(settings.parts, MenuBarItemParts(icon: true, label: false, value: false))
        XCTAssertTrue(settings.layout(lineCount: 1).icon)
    }

    func testIconStyleStaysASymbolWhateverTheParts() {
        var settings = MenuBarModuleSettings(style: .icon, value: .cpuTotal)
        settings.parts = MenuBarItemParts(icon: false, label: true, value: true)
        XCTAssertTrue(settings.layout(lineCount: 1).symbolOnly)
    }

    func testStackedLabelNeedsTheValueAndTrailingIconIsKept() {
        var settings = MenuBarModuleSettings(style: .value, showLabel: true, showIcon: true, value: .cpuTotal)
        settings.iconPosition = .trailing
        XCTAssertEqual(settings.layout(lineCount: 1).label, .stacked)
        XCTAssertEqual(settings.layout(lineCount: 1).iconPosition, .trailing)
        settings.valueShown = false
        XCTAssertEqual(settings.layout(lineCount: 1).label, .beside)
    }

    // MARK: Own symbol and label

    func testCustomLabelReplacesTheShortLabel() {
        var settings = MenuBarModuleSettings(value: .diskFreeBytes)
        XCTAssertEqual(settings.label(for: .disk), MenuBarModule.disk.shortLabel(for: .diskFreeBytes))
        settings.customLabel = "SSD"
        XCTAssertEqual(settings.label(for: .disk), "SSD")
    }

    func testLabelsAreOneShortLine() {
        XCTAssertEqual(MenuBarModuleSettings.sanitizedLabel("  ssd  "), "ssd", "case is kept as typed")
        XCTAssertEqual(MenuBarModuleSettings.sanitizedLabel("İŞLEMCİ"), "İŞLEMC")
        XCTAssertEqual(MenuBarModuleSettings.sanitizedLabel("A\nB\tC"), "ABC")
        XCTAssertEqual(MenuBarModuleSettings.sanitizedLabel("🇹🇷🇹🇷🇹🇷🇹🇷🇹🇷🇹🇷🇹🇷"), "🇹🇷🇹🇷🇹🇷🇹🇷🇹🇷🇹🇷", "flags count as one character")
        XCTAssertEqual(MenuBarModuleSettings.sanitizedLabel("ab    cd"), "ab", "trailing space of a cut label goes")
        XCTAssertEqual(MenuBarModuleSettings.sanitizedLabel(""), "")
    }

    func testMalformedStoredSymbolsAndLabelsAreCleaned() throws {
        let long = String(repeating: "x", count: 40)
        let json = #"{"value":"diskFreeBytes","customSymbol":"Not A Symbol!","customLabel":"\#(long)"}"#
        let decoded = try JSONDecoder().decode(MenuBarModuleSettings.self, from: Data(json.utf8))
        let settings = MenuBarPreferences(modules: [.disk: decoded]).settings(for: .disk)
        XCTAssertEqual(settings.customSymbol, "")
        XCTAssertEqual(settings.customLabel, "xxxxxx")
        var valid = settings
        valid.customSymbol = " externaldrive.fill "
        XCTAssertEqual(MenuBarPreferences(modules: [.disk: valid]).settings(for: .disk).customSymbol, "externaldrive.fill")
    }

    // MARK: Storage

    func testSettingsSavedBeforePartsExistedDecodeUnchanged() throws {
        let json = #"{"style":"gauge","showLabel":true,"showIcon":false,"showValue":false,"value":"diskUsedPercent","labelPosition":"beside"}"#
        let settings = try JSONDecoder().decode(MenuBarModuleSettings.self, from: Data(json.utf8))
        XCTAssertNil(settings.parts)
        XCTAssertEqual(settings.iconPosition, .leading)
        XCTAssertEqual(settings.density, .standard)
        XCTAssertEqual(settings.rateUnit, .bytes)
        XCTAssertEqual(settings.visibility, .always)
        XCTAssertEqual(settings.layout(lineCount: 1), MenuBarItemLayout(icon: false, label: .beside, value: false, graphic: true))
    }

    func testUnknownValuesFallBackToTheDefaults() throws {
        let json = #"{"value":"networkCombined","iconPosition":"above","density":"tiny","rateUnit":"nibbles","visibility":"sometimes","parts":"all"}"#
        let settings = try JSONDecoder().decode(MenuBarModuleSettings.self, from: Data(json.utf8))
        XCTAssertNil(settings.parts)
        XCTAssertEqual(settings.iconPosition, .leading)
        XCTAssertEqual(settings.density, .standard)
        XCTAssertEqual(settings.rateUnit, .bytes)
        XCTAssertEqual(settings.visibility, .always)
    }

    func testNewOptionsRoundTripThroughStorage() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "MenuBarItemPresentationTests." + UUID().uuidString))
        defaults.set(MenuBarPreferences.schemaVersion, forKey: MenuBarPreferences.schemaKey)
        var preferences = MenuBarPreferences()
        var network = preferences.settings(for: .network)
        network.iconShown = true
        network.iconPosition = .trailing
        network.customSymbol = "globe"
        network.customLabel = "NET"
        network.density = .compact
        network.rateUnit = .bits
        network.visibility = .whenActive
        preferences.modules[.network] = network
        preferences.save(to: defaults)

        let loaded = MenuBarPreferences.load(from: defaults).settings(for: .network)
        XCTAssertEqual(loaded, network)
        XCTAssertEqual(loaded.parts, MenuBarItemParts(icon: true, label: false, value: true))
    }

    // MARK: Speed unit

    func testNetworkSpeedsInBits() {
        XCTAssertEqual(MenuBarFormatter.bitRate(nil), "— kb/s")
        XCTAssertEqual(MenuBarFormatter.bitRate(0), "0 kb/s")
        XCTAssertEqual(MenuBarFormatter.bitRate(105_000), "840 kb/s")
        XCTAssertEqual(MenuBarFormatter.bitRate(1_500_000), MenuBarFormatter.number(12, fractionDigits: 0) + " Mb/s")
        XCTAssertEqual(MenuBarFormatter.bitRate(150_000), MenuBarFormatter.number(1.2, fractionDigits: 1) + " Mb/s")
        XCTAssertEqual(MenuBarFormatter.bitRate(250_000_000), MenuBarFormatter.number(2, fractionDigits: 1) + " Gb/s")
    }

    func testNetworkItemUsesTheChosenUnitAndKeepsItsWidthReserve() {
        var snapshot = SystemSnapshot(
            capturedAt: Date(), hardwareModel: "fixture", logicalCPUCount: 2,
            cpuUserPercent: 8, cpuSystemPercent: 4, cpuIdlePercent: 88,
            physicalMemoryBytes: 16 << 30, freeMemoryBytes: 1 << 30, wiredMemoryBytes: 2 << 30,
            compressedMemoryBytes: 1 << 30, appMemoryBytes: 5 << 30, swapUsedBytes: 0, uptimeSeconds: 100,
            thermalState: "nominal", volumes: [],
            power: PowerSnapshot(source: "AC Power", batteryPresent: false, chargePercent: nil, isCharging: nil, lowPowerMode: false))
        snapshot.network = NetworkSnapshot(receivedBytesPerSecond: 1_500_000, sentBytesPerSecond: 105_000,
                                           primaryInterface: "en0", localIPv4: "192.168.1.4")
        var settings = MenuBarModuleSettings(value: .networkUpDown)
        settings.rateUnit = .bits
        let reading = MenuBarFormatter.reading(.network, settings: settings, snapshot: snapshot)
        XCTAssertEqual(reading.lines, ["↑ 840 kb/s", "↓ 12 Mb/s"])
        XCTAssertEqual(reading.reserve, ["↑ 999 Mb/s", "↓ 999 Mb/s"])
        settings.rateUnit = .bytes
        XCTAssertTrue(MenuBarFormatter.reading(.network, settings: settings, snapshot: snapshot).lines[0].hasSuffix("KB/s"))
    }

    // MARK: Visibility

    func testVisibilityChoicesDependOnTheValue() {
        XCTAssertTrue(MenuBarItemVisibility.whenActive.applies(to: .networkCombined))
        XCTAssertTrue(MenuBarItemVisibility.whenActive.applies(to: .diskActivity))
        XCTAssertFalse(MenuBarItemVisibility.whenActive.applies(to: .cpuTotal))
        XCTAssertTrue(MenuBarItemVisibility.onAlert.applies(to: .cpuTotal))
        XCTAssertFalse(MenuBarItemVisibility.onAlert.applies(to: .networkCombined))

        var settings = MenuBarModuleSettings(value: .cpuTotal)
        settings.visibility = .whenActive
        XCTAssertEqual(MenuBarPreferences(modules: [.cpu: settings]).settings(for: .cpu).visibility, .always,
                       "a rule the value can't follow never hides the item")
    }

    func testActivityAndAlertRules() {
        func reading(magnitude: Double?, percent: Double? = nil) -> MenuBarReading {
            MenuBarReading(lines: ["x"], reserve: ["x"], fraction: percent.map { $0 / 100 }, magnitude: magnitude, accessibility: "",
                           thresholdValue: percent)
        }
        var network = MenuBarModuleSettings(value: .networkCombined)
        network.visibility = .whenActive
        XCTAssertFalse(network.wantsToShow(reading(magnitude: 1_000)))
        XCTAssertFalse(network.wantsToShow(reading(magnitude: nil)))
        XCTAssertTrue(network.wantsToShow(reading(magnitude: MenuBarItemVisibility.activityFloor)))

        var cpu = MenuBarModuleSettings(value: .cpuTotal)
        cpu.visibility = .onAlert
        XCTAssertEqual(cpu.colorMode, .monochrome, "alerts work without threshold colors")
        XCTAssertFalse(cpu.wantsToShow(reading(magnitude: 40, percent: 40)))
        XCTAssertTrue(cpu.wantsToShow(reading(magnitude: 75, percent: 75)))
        cpu.warningThreshold = 80
        XCTAssertFalse(cpu.wantsToShow(reading(magnitude: 75, percent: 75)))
    }

    func testHiddenItemsWaitBeforeLeavingAndOneItemAlwaysStays() {
        var hide = MenuBarAutoHide()
        let start = Date(timeIntervalSinceReferenceDate: 1_000)
        var busy = true
        XCTAssertEqual(hide.visible([.network, .cpu], wants: { $0 == .cpu || busy }, hasGroupedItem: true, now: start), [.network, .cpu])
        busy = false
        XCTAssertEqual(hide.visible([.network, .cpu], wants: { $0 == .cpu || busy }, hasGroupedItem: true, now: start + 5), [.network, .cpu],
                       "a short dip keeps the item")
        XCTAssertEqual(hide.visible([.network, .cpu], wants: { $0 == .cpu || busy }, hasGroupedItem: true,
                                    now: start + MenuBarItemVisibility.hideDelay + 1), [.cpu])
        XCTAssertEqual(hide.visible([.network, .cpu], wants: { $0 == .cpu || busy }, pinned: [.network], hasGroupedItem: true,
                                    now: start + 60), [.network, .cpu], "the item whose panel is open stays")

        var lonely = MenuBarAutoHide()
        XCTAssertEqual(lonely.visible([.network, .disk], wants: { _ in false }, hasGroupedItem: false, now: start), [.network],
                       "without the grouped item MacPocket stays reachable")
        XCTAssertEqual(lonely.visible([.network, .disk], wants: { _ in false }, hasGroupedItem: true, now: start), [])
    }

    // MARK: Apply to all

    func testApplyingALookCopiesPresentationButNotWhatEachItemShows() {
        var preferences = MenuBarPreferences()
        var cpu = preferences.settings(for: .cpu)
        cpu.style = .cores
        cpu.iconShown = true
        cpu.valueShown = false
        cpu.iconPosition = .trailing
        cpu.density = .compact
        cpu.textSize = .small
        cpu.accent = .teal
        cpu.colorMode = .thresholds
        cpu.customSymbol = "cpu.fill"
        cpu.customLabel = "İŞL"
        preferences.modules[.cpu] = cpu

        var disk = preferences.settings(for: .disk)
        disk.value = .diskUsedPercent
        disk.customLabel = "SSD"
        disk.warningThreshold = 60
        preferences.modules[.disk] = disk

        preferences.applyPresentation(of: .cpu)
        let copied = preferences.settings(for: .disk)
        XCTAssertEqual(copied.style, .value, "cores exist only for the CPU")
        XCTAssertEqual(copied.parts, cpu.parts)
        XCTAssertEqual(copied.iconPosition, .trailing)
        XCTAssertEqual(copied.density, .compact)
        XCTAssertEqual(copied.textSize, .small)
        XCTAssertEqual(copied.accent, .teal)
        XCTAssertEqual(copied.colorMode, .thresholds)
        XCTAssertEqual(copied.value, .diskUsedPercent)
        XCTAssertEqual(copied.customLabel, "SSD")
        XCTAssertEqual(copied.customSymbol, "")
        XCTAssertEqual(copied.warningThreshold, 60)
        XCTAssertEqual(preferences.settings(for: .network).colorMode, .monochrome, "speeds have no thresholds")
        XCTAssertEqual(preferences.settings(for: .cpu), cpu, "the source is unchanged")
    }

    func testBulkPartSwitchesReadAcrossModules() {
        var preferences = MenuBarPreferences()
        preferences.setForAllModules(\.labelShown, false)
        XCTAssertEqual(preferences.sharedValue(\.labelShown), false)
        preferences.setForAllModules(\.labelShown, true)
        XCTAssertEqual(preferences.sharedValue(\.labelShown), true)
    }

    // MARK: Symbol catalog

    func testSuggestionsLeadWithTheModulesOwnSymbol() {
        for module in MenuBarModule.allCases {
            let suggestions = MenuBarSymbolCatalog.suggestions(for: module)
            XCTAssertEqual(suggestions.first, module.symbol)
            XCTAssertEqual(Set(suggestions).count, suggestions.count, "\(module) lists a symbol twice")
            XCTAssertGreaterThanOrEqual(suggestions.count, 4, "\(module)")
        }
        XCTAssertTrue(MenuBarSymbolCatalog.suggestions(for: .disk).contains("externaldrive"))
        XCTAssertTrue(MenuBarSymbolCatalog.all.allSatisfy(MenuBarPreferences.isValidSymbolName))
        XCTAssertGreaterThan(MenuBarSymbolCatalog.all.count, 120)
    }

    func testSymbolSearchMatchesNamesAndCategories() {
        XCTAssertEqual(MenuBarSymbolCatalog.search("drive fill", in: .hardware),
                       ["internaldrive.fill", "externaldrive.fill", "opticaldiscdrive.fill"])
        XCTAssertEqual(MenuBarSymbolCatalog.search("", in: .shapes), MenuBarSymbolCatalog.Category.shapes.symbols)
        XCTAssertEqual(MenuBarSymbolCatalog.search(MenuBarSymbolCatalog.Category.power.title, in: .power),
                       MenuBarSymbolCatalog.Category.power.symbols)
        XCTAssertTrue(MenuBarSymbolCatalog.search("zzz", in: .network).isEmpty)
    }
}
