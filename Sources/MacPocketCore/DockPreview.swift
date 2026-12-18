import CoreGraphics
import Foundation

public enum DockEdge: String, Codable, CaseIterable, Sendable { case bottom, left, right }

public enum DockPreviewSize: String, Codable, CaseIterable, Sendable { case small, medium, large }
public enum DockPreviewWindowOrder: String, Codable, CaseIterable, Sendable { case recent, title, creation }

public struct DockPreviewSettings: Codable, Equatable, Sendable {
    public var enabled = false
    public var thumbnails = true
    public var live = true
    public var currentSpaceOnly = false
    public var hoverDelayMilliseconds = 350
    public var hideDelayMilliseconds = 300
    public var excludedPaths: [String] = []
    public var previewSize = DockPreviewSize.medium
    public var windowOrder = DockPreviewWindowOrder.recent
    public var showMinimized = true
    public var keyboardHints = true
    public var middleClickCloses = true
    public static let storageKey = "MacPocket.dockPreview.settings"
    public init() {}

    private enum CodingKeys: String, CodingKey {
        case enabled, thumbnails, live, currentSpaceOnly, hoverDelayMilliseconds, hideDelayMilliseconds, excludedPaths
        case previewSize, windowOrder, showMinimized, keyboardHints, middleClickCloses
    }

    /// Every key is optional and read on its own: settings saved by an older version (without the newer keys) or
    /// holding one unreadable value keep everything else instead of falling back to defaults wholesale.
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        func read<Value: Decodable>(_ key: CodingKeys, _ fallback: Value) -> Value {
            (try? values.decodeIfPresent(Value.self, forKey: key)) ?? fallback
        }
        let defaults = Self()
        enabled = read(.enabled, defaults.enabled)
        thumbnails = read(.thumbnails, defaults.thumbnails)
        live = read(.live, defaults.live)
        currentSpaceOnly = read(.currentSpaceOnly, defaults.currentSpaceOnly)
        hoverDelayMilliseconds = read(.hoverDelayMilliseconds, defaults.hoverDelayMilliseconds)
        hideDelayMilliseconds = read(.hideDelayMilliseconds, defaults.hideDelayMilliseconds)
        excludedPaths = read(.excludedPaths, defaults.excludedPaths)
        previewSize = read(.previewSize, defaults.previewSize)
        windowOrder = read(.windowOrder, defaults.windowOrder)
        showMinimized = read(.showMinimized, defaults.showMinimized)
        keyboardHints = read(.keyboardHints, defaults.keyboardHints)
        middleClickCloses = read(.middleClickCloses, defaults.middleClickCloses)
    }
    public static func load(from defaults: UserDefaults = .standard) -> Self {
        guard let data = defaults.data(forKey: storageKey), let settings = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        return settings.normalized()
    }

    /// Clamped, deduplicated and bounded. Idempotent, so the defaults observer comparing a fresh `load()` with
    /// memory settles after one round.
    public func normalized() -> Self {
        var settings = self
        settings.hoverDelayMilliseconds = min(Self.delayRange.upperBound, max(Self.delayRange.lowerBound, hoverDelayMilliseconds))
        settings.hideDelayMilliseconds = min(Self.delayRange.upperBound, max(Self.delayRange.lowerBound, hideDelayMilliseconds))
        settings.excludedPaths = Array(Set(excludedPaths.filter { $0.hasPrefix("/") && $0.utf8.count <= 16_384 }).sorted().prefix(500))
        return settings
    }

    public static let delayRange = 100...1200

    /// Exclusions compare the form the Dock resolver reports: standardized with symlinks resolved. Swift string
    /// equality is canonical, so composed and decomposed spellings of the same name match.
    public func isExcluded(_ application: URL) -> Bool {
        excludedPaths.contains(DockItemResolver.canonical(application).path)
    }

    public func excluding(_ application: URL) -> Self {
        var settings = self
        settings.excludedPaths.append(DockItemResolver.canonical(application).path)
        return settings.normalized()
    }

    public func save(to defaults: UserDefaults = .standard) { defaults.set(try? JSONEncoder().encode(self), forKey: Self.storageKey) }
}

public extension DockPreviewSize {
    struct Metrics: Equatable, Sendable {
        /// Card width when the panel shows several columns, and the wider card of a single column.
        public let cardWidth: CGFloat
        public let singleCardWidth: CGFloat
        public let cardHeight: CGFloat
        public let imageHeight: CGFloat
        public let maxColumns: Int
        public let maxPanelWidth: CGFloat
        /// Upper bound for captured thumbnails, about twice the image area so Retina displays stay sharp.
        public let capturePixels: CGSize
    }

    var metrics: Metrics {
        switch self {
        // 140 pt holds the title row, an 80 pt image and the action row; 84 pt would clip the action row.
        case .small: Metrics(cardWidth: 160, singleCardWidth: 240, cardHeight: 140, imageHeight: 80, maxColumns: 4,
                             maxPanelWidth: 720, capturePixels: CGSize(width: 360, height: 200))
        case .medium: Metrics(cardWidth: 210, singleCardWidth: 320, cardHeight: 176, imageHeight: 112, maxColumns: 3,
                              maxPanelWidth: 720, capturePixels: CGSize(width: 480, height: 280))
        case .large: Metrics(cardWidth: 280, singleCardWidth: 400, cardHeight: 216, imageHeight: 150, maxColumns: 3,
                             maxPanelWidth: 900, capturePixels: CGSize(width: 640, height: 360))
        }
    }
}

public struct DockPreviewLayout: Equatable, Sendable {
    public let frame: CGRect
    public let columns: Int
    public let cardSize: CGSize
    public let size: DockPreviewSize
    public static let padding: CGFloat = 12
    public static let spacing: CGFloat = 10
    public static let chromeHeight: CGFloat = 116
    public static let maxPanelHeight: CGFloat = 600
    /// The grid's own inset inside the panel padding (2 pt on each side).
    static let gridInset: CGFloat = 4

    /// AppKit global coordinates. The screen may have a negative origin or sit above the primary display.
    public static func compute(count: Int, icon: CGRect, visibleFrame: CGRect, edge: DockEdge, size: DockPreviewSize = .medium) -> Self {
        let metrics = size.metrics
        let area = visibleFrame.insetBy(dx: 10, dy: 10)
        let width = max(100, min(metrics.maxPanelWidth, area.width))
        let fitting = Int((width - 2 * padding - gridInset + spacing) / (metrics.cardWidth + spacing))
        let columns = max(1, min(metrics.maxColumns, min(max(1, count), fitting)))
        let preferred = columns == 1 ? metrics.singleCardWidth : metrics.cardWidth
        let available = (width - 2 * padding - gridInset - CGFloat(columns - 1) * spacing) / CGFloat(columns)
        let cardWidth = min(preferred, max(80, available))
        let cardSize = CGSize(width: cardWidth, height: metrics.cardHeight)
        let rows = ceil(CGFloat(max(1, min(count, 80))) / CGFloat(columns))
        let panelWidth = min(area.width, 2 * padding + gridInset + CGFloat(columns) * cardWidth + CGFloat(columns - 1) * spacing)
        let panelHeight = min(max(100, area.height), min(maxPanelHeight, chromeHeight + rows * cardSize.height + max(0, rows - 1) * spacing))
        let origin: CGPoint
        switch edge {
        case .bottom: origin = CGPoint(x: icon.midX - panelWidth / 2, y: icon.maxY + 10)
        case .left: origin = CGPoint(x: icon.maxX + 10, y: icon.midY - panelHeight / 2)
        case .right: origin = CGPoint(x: icon.minX - panelWidth - 10, y: icon.midY - panelHeight / 2)
        }
        let frame = CGRect(x: max(area.minX, min(origin.x, area.maxX - panelWidth)),
                           y: max(area.minY, min(origin.y, area.maxY - panelHeight)), width: panelWidth, height: panelHeight)
        return Self(frame: frame, columns: columns, cardSize: cardSize, size: size)
    }
}

public enum DockPreviewGeometry {
    /// The bridge remains valid when an auto-hidden Dock retracts while the pointer enters the preview.
    public static func keepsOpen(point: CGPoint, icon: CGRect, panel: CGRect, edge: DockEdge) -> Bool {
        guard point.x.isFinite, point.y.isFinite, icon.width > 0, panel.width > 0 else { return false }
        let icon = icon.insetBy(dx: -6, dy: -6)
        let panel = panel.insetBy(dx: -6, dy: -6)
        if icon.contains(point) || panel.contains(point) { return true }
        let corners: [CGPoint]
        switch edge {
        case .bottom:
            corners = [CGPoint(x: icon.minX, y: icon.maxY), CGPoint(x: icon.maxX, y: icon.maxY),
                       CGPoint(x: panel.maxX, y: panel.minY), CGPoint(x: panel.minX, y: panel.minY)]
        case .left:
            corners = [CGPoint(x: icon.maxX, y: icon.minY), CGPoint(x: panel.minX, y: panel.minY),
                       CGPoint(x: panel.minX, y: panel.maxY), CGPoint(x: icon.maxX, y: icon.maxY)]
        case .right:
            corners = [CGPoint(x: panel.maxX, y: panel.minY), CGPoint(x: icon.minX, y: icon.minY),
                       CGPoint(x: icon.minX, y: icon.maxY), CGPoint(x: panel.maxX, y: panel.maxY)]
        }
        var sign: CGFloat = 0
        guard let minX = corners.map(\.x).min(), let maxX = corners.map(\.x).max(),
              let minY = corners.map(\.y).min(), let maxY = corners.map(\.y).max(),
              (minX...maxX).contains(point.x), (minY...maxY).contains(point.y) else { return false }
        for index in corners.indices {
            let a = corners[index], b = corners[(index + 1) % corners.count]
            let cross = (b.x - a.x) * (point.y - a.y) - (b.y - a.y) * (point.x - a.x)
            if abs(cross) < 0.001 { continue }
            if sign != 0, (cross > 0) != (sign > 0) { return false }
            sign = cross
        }
        return true
    }

    public static func nearDock(_ point: CGPoint, screen: CGRect, edge: DockEdge) -> Bool {
        guard screen.contains(point) else { return false }
        switch edge {
        case .bottom: return point.y <= screen.minY + 220
        case .left: return point.x <= screen.minX + 220
        case .right: return point.x >= screen.maxX - 220
        }
    }
}

/// The Dock's edge, read at most once per `interval`. The pointer handler asks on every mouse move, and the Dock's
/// preferences live in another process: reading them each time would go through cfprefsd dozens of times a
/// second. Moving the Dock to another edge shows up within the interval.
public struct DockEdgeReader {
    public static let interval: TimeInterval = 1

    private let read: () -> String?
    private let now: () -> TimeInterval
    private var cached: (edge: DockEdge, at: TimeInterval)?

    /// `read` returns the Dock's `orientation` preference; `now` is a monotonic clock in seconds.
    public init(read: @escaping () -> String?, now: @escaping () -> TimeInterval) {
        self.read = read
        self.now = now
    }

    public mutating func edge() -> DockEdge {
        let time = now()
        if let cached, time - cached.at < Self.interval, time >= cached.at { return cached.edge }
        let edge = read().flatMap(DockEdge.init(rawValue:)) ?? .bottom
        cached = (edge, time)
        return edge
    }
}
