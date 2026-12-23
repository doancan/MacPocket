import AppIntents
import AppKit
import MacPocketShared
import SwiftUI
import Testing
import WidgetKit
@testable import MacPocketWidgetUI

/// Draws the Mac Status widget in each size, look, state, language and appearance for review. The system's own tint and
/// glass are not reproduced: accented and vibrant images show the widget's inks on a plain stand-in background.
/// Images are written with `MACPOCKET_RENDER_DIR=<dir>`.
@MainActor
@Suite struct SystemStatusRenderTests {
    static let now = Date(timeIntervalSince1970: 1_798_034_700)

    struct Scene {
        var name: String
        var family = WidgetFamily.systemMedium
        var look = SystemStatusLook.ring
        var accent = SystemStatusAccent.automatic
        var slots: [SystemStatusSlot] = []
        var mode = WidgetRenderingMode.fullColor
        var language = "tr"
        var dark = false
        var snapshot: SystemStatusSnapshot?
    }

    static func size(_ family: WidgetFamily) -> CGSize {
        switch family {
        case .systemSmall: CGSize(width: 170, height: 170)
        case .systemMedium: CGSize(width: 364, height: 170)
        default: CGSize(width: 364, height: 382)
        }
    }

    static func text(_ language: String) throws -> SystemStatusText {
        guard language == "en" else { return SystemStatusText(bundle: .main, locale: Locale(identifier: "tr_TR")) }
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let bundle = try #require(Bundle(path: root.appending(path: "Resources/Widget/en.lproj").path))
        return SystemStatusText(bundle: bundle, locale: Locale(identifier: "en_US"))
    }

    static var sample: SystemStatusSnapshot {
        SystemStatusProvider(load: { nil }).sampleEntry(for: SystemStatusConfigurationIntent(), now: now).snapshot!
    }

    /// A warning, a critical reading, long values, a running Keep Awake session.
    static var busy: SystemStatusSnapshot {
        var snapshot = sample
        snapshot.processorPercent = 100
        snapshot.memory = .init(usedBytes: 66_571_993_088, totalBytes: 68_719_476_736, level: .warning)
        snapshot.disk = .init(freeBytes: 18_400_000_000, totalBytes: 494_000_000_000, level: .critical)
        snapshot.battery = .init(percent: 9, charging: true, level: .critical)
        snapshot.network = .init(receivedBytesPerSecond: 112_400_000, sentBytesPerSecond: 24_800_000)
        snapshot.temperature = .init(celsius: 101, level: .critical)
        snapshot.history = snapshot.history.enumerated().map { index, point in
            let load = Double(index) / 14
            return .init(date: point.date, processorPercent: 30 + 70 * load, memoryPercent: 70 + 27 * load, batteryPercent: 60 - 51 * load,
                         networkBytesPerSecond: 137_000_000 * load * load, celsius: 55 + 46 * load)
        }
        snapshot.keepAwake = .init(active: true, endsAt: now.addingTimeInterval(5_400))
        return snapshot
    }

    static func view(_ scene: Scene) throws -> some View {
        let configuration = SystemStatusConfigurationIntent()
        configuration.look = scene.look
        configuration.accent = scene.accent
        let slots = scene.slots + Array(repeating: .automatic, count: 6 - scene.slots.count)
        (configuration.first, configuration.second, configuration.third) = (slots[0], slots[1], slots[2])
        (configuration.fourth, configuration.fifth, configuration.sixth) = (slots[3], slots[4], slots[5])
        let size = size(scene.family)
        let background: Color = scene.mode == .fullColor ? (scene.dark ? Color(white: 0.14) : Color(white: 0.965))
            : (scene.dark ? Color(white: 0.25) : Color(white: 0.8))
        return SystemStatusWidgetView(entry: SystemStatusEntry(date: now, configuration: configuration, snapshot: scene.snapshot),
                                      family: scene.family, text: try text(scene.language))
            .environment(\.widgetRenderingMode, scene.mode)
            .padding(16).frame(width: size.width, height: size.height)
            .background(background).clipShape(.rect(cornerRadius: 20))
    }

    static func bitmap(_ scene: Scene) throws -> NSBitmapImageRep {
        let size = size(scene.family)
        let host = NSHostingView(rootView: try view(scene))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: scene.dark ? .darkAqua : .aqua)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        let bitmap = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
                                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        bitmap.size = size
        host.cacheDisplay(in: host.bounds, to: bitmap)
        return bitmap
    }

    static var scenes: [Scene] {
        var scenes: [Scene] = []
        let families: [(WidgetFamily, String)] = [(.systemSmall, "small"), (.systemMedium, "medium"), (.systemLarge, "large")]
        var stale = sample, closed = sample, paused = sample
        stale = SystemStatusSnapshot(date: now.addingTimeInterval(-9_000), processorPercent: 34, memory: sample.memory, disk: sample.disk,
                                     battery: sample.battery, keepAwake: sample.keepAwake, uptimeSeconds: 273_600, history: sample.history)
        closed.monitoring = .stopped
        paused.monitoring = .paused
        for (family, size) in families {
            for look in SystemStatusLook.allCases {
                scenes.append(Scene(name: "\(size)-1-\(look.rawValue)", family: family, look: look, snapshot: sample))
                scenes.append(Scene(name: "\(size)-2-\(look.rawValue)-busy", family: family, look: look, language: "en", snapshot: busy))
            }
            scenes.append(Scene(name: "\(size)-3-empty", family: family, snapshot: nil))
            scenes.append(Scene(name: "\(size)-3-stale", family: family, snapshot: stale))
            scenes.append(Scene(name: "\(size)-3-closed", family: family, look: .bar, language: "en", snapshot: closed))
            scenes.append(Scene(name: "\(size)-3-paused", family: family, look: .trend, snapshot: paused))
            scenes.append(Scene(name: "\(size)-4-other", family: family, accent: .purple, slots: [.network, .keepAwake, .uptime, .fan], snapshot: busy))
            scenes.append(Scene(name: "\(size)-4-other-number", family: family, look: .number, slots: [.keepAwake, .uptime, .temperature, .fan], snapshot: busy))
            scenes.append(Scene(name: "\(size)-4-memory-first", family: family, slots: [.memory, .processor], snapshot: sample))
            scenes.append(Scene(name: "\(size)-4-three", family: family, look: .bar,
                                slots: [.disk, .network, .memory, .nothing, .nothing, .nothing], snapshot: sample))
            scenes.append(Scene(name: "\(size)-4-one", family: family, look: .trend,
                                slots: [.processor, .nothing, .nothing, .nothing, .nothing, .nothing], snapshot: sample))
            scenes.append(Scene(name: "\(size)-4-none", family: family, slots: Array(repeating: .nothing, count: 6), snapshot: sample))
            scenes.append(Scene(name: "\(size)-5-accented", family: family, mode: .accented, snapshot: busy))
            scenes.append(Scene(name: "\(size)-5-vibrant", family: family, look: .trend, mode: .vibrant, snapshot: sample))
        }
        return scenes
    }

    @Test func everySceneDrawsAndIsWrittenForReview() throws {
        let folder = ProcessInfo.processInfo.environment["MACPOCKET_RENDER_DIR"].map { URL(filePath: $0, directoryHint: .isDirectory) }
        if let folder { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        for family in ["small", "medium", "large"] {
            for dark in [false, true] {
                var images: [NSBitmapImageRep] = []
                for var scene in Self.scenes where scene.name.hasPrefix(family) {
                    scene.dark = dark
                    images.append(try Self.bitmap(scene))
                }
                guard let folder else { continue }
                let sheet = try Self.contactSheet(images, dark: dark)
                try sheet.write(to: folder.appending(path: "status-\(family)-\(dark ? "dark" : "light").png"))
            }
        }
    }

    /// All scenes of a size on one image, four to a row.
    static func contactSheet(_ images: [NSBitmapImageRep], dark: Bool) throws -> Data {
        let cell = try #require(images.first).size
        let columns = 4, gap = 12.0
        let rows = (images.count + columns - 1) / columns
        let size = CGSize(width: Double(columns) * (cell.width + gap) + gap, height: Double(rows) * (cell.height + gap) + gap)
        let sheet = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
                                                  bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                  colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        sheet.size = size
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: sheet)
        (dark ? NSColor(white: 0.32, alpha: 1) : NSColor(white: 0.55, alpha: 1)).setFill()
        NSRect(origin: .zero, size: size).fill()
        for (index, image) in images.enumerated() {
            let column = Double(index % columns), row = Double(index / columns)
            image.draw(in: NSRect(x: gap + column * (cell.width + gap), y: size.height - (row + 1) * (cell.height + gap),
                                  width: cell.width, height: cell.height))
        }
        return try #require(sheet.representation(using: .png, properties: [:]))
    }
}
