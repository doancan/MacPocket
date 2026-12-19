import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// `NSWorkspace.icon(forFile:)` hits LaunchServices and decodes an image on every call.
/// Table rows re-render often, so icons are cached by path.
@MainActor
package enum PocketIconCache {
    private static let cache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 512
        return cache
    }()

    /// Icons are rasterised once at the size they are shown (32, 64 or 128 pt buckets, @2x). Keeping the
    /// workspace NSImage itself retained every representation up to 1024 px and cost ~300 MB for 119 apps.
    package static func icon(for url: URL, pointSize: CGFloat = 32) -> NSImage {
        let bucket: CGFloat = pointSize <= 32 ? 32 : pointSize <= 64 ? 64 : 128
        let key = "\(url.path)#\(Int(bucket))" as NSString
        if let image = cache.object(forKey: key) { return image }
        let image = rasterize(NSWorkspace.shared.icon(forFile: url.path), points: bucket)
        cache.setObject(image, forKey: key)
        return image
    }

    /// Type icon keyed by extension, so scanning thousands of files keeps a handful of cache entries.
    /// Folders and packages (which may carry custom icons) still resolve by path.
    package static func typeIcon(for url: URL, isDirectory: Bool) -> NSImage {
        if isDirectory { return icon(for: url) }
        let ext = url.pathExtension.lowercased()
        let key = "type:\(ext)" as NSString
        if let image = cache.object(forKey: key) { return image }
        let type = UTType(filenameExtension: ext) ?? .data
        let image = rasterize(NSWorkspace.shared.icon(for: type), points: 32)
        cache.setObject(image, forKey: key)
        return image
    }

    private static func rasterize(_ source: NSImage, points: CGFloat) -> NSImage {
        let pixels = Int(points * 2)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: rep) else { return source }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        source.draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels), from: .zero, operation: .copy, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        rep.size = NSSize(width: points, height: points)
        let image = NSImage(size: rep.size)
        image.addRepresentation(rep)
        return image
    }
}

package struct PocketAppIcon: View {
    package let url: URL?
    package var size: CGFloat = 24

    package init(url: URL?, size: CGFloat = 24) {
        self.url = url
        self.size = size
    }

    package var body: some View {
        Group {
            if let url {
                Image(nsImage: PocketIconCache.icon(for: url, pointSize: size)).resizable().interpolation(.high)
            } else {
                Image(systemName: "app.dashed").resizable().foregroundStyle(.secondary)
            }
        }
        .scaledToFit()
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
