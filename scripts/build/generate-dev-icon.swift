import AppKit
import Foundation

// Derives the development build's icon from the release icon: the blue M turns black and an orange "DEV"
// badge sits in the lower right, so the two builds can't be mistaken in the Dock, the menu bar or Finder.
// Usage: swift scripts/build/generate-dev-icon.swift <AppIcon.iconset> <AppIconDev.iconset>
let arguments = CommandLine.arguments
guard arguments.count == 3 else {
    FileHandle.standardError.write(Data("usage: generate-dev-icon.swift <source.iconset> <output.iconset>\n".utf8))
    exit(2)
}
let source = URL(fileURLWithPath: arguments[1], isDirectory: true)
let output = URL(fileURLWithPath: arguments[2], isDirectory: true)
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

let names = try FileManager.default.contentsOfDirectory(atPath: source.path).filter { $0.hasSuffix(".png") }.sorted()
for name in names {
    guard let image = NSImage(contentsOf: source.appending(path: name)),
          let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
        FileHandle.standardError.write(Data("unreadable \(name)\n".utf8))
        exit(1)
    }
    let width = cgImage.width, height = cgImage.height
    guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
          let pixels = context.data?.assumingMemoryBound(to: UInt8.self) else { exit(1) }
    context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

    // Recolor: a pixel's blueness (blue above red) says how much of the logo it holds; anti-aliased edges keep
    // their partial coverage, now between white and near-black instead of white and blue.
    let ink = (r: 17.0, g: 17.0, b: 20.0)
    for index in stride(from: 0, to: width * height * 4, by: 4) {
        let alpha = Double(pixels[index + 3])
        guard alpha > 0 else { continue }
        let r = Double(pixels[index]) / alpha * 255, g = Double(pixels[index + 1]) / alpha * 255
        let b = Double(pixels[index + 2]) / alpha * 255
        let blueness = b - max(r, g)
        guard blueness > 12 else { continue }
        let coverage = min(1, max(0, (255 - r) / 250))
        let base = max(r, g, b) // the plate behind the edge (white, or grey in the shadow)
        func mix(_ target: Double) -> UInt8 { UInt8(max(0, min(255, (base * (1 - coverage) + target * coverage) * alpha / 255))) }
        pixels[index] = mix(ink.r)
        pixels[index + 1] = mix(ink.g)
        pixels[index + 2] = mix(ink.b)
    }

    // The badge, in 1024-point icon coordinates scaled to this size. It stays inside the plate (100…923, with its
    // rounded corner): artwork reaching past the standard shape makes macOS shrink the icon onto a grey tile.
    let scale = CGFloat(width) / 1024
    let badge = CGRect(x: 500 * scale, y: 160 * scale, width: 350 * scale, height: 150 * scale)
    let path = CGPath(roundedRect: badge, cornerWidth: 75 * scale, cornerHeight: 75 * scale, transform: nil)
    context.setShadow(offset: CGSize(width: 0, height: -4 * scale), blur: 10 * scale,
                      color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.28))
    context.addPath(path)
    context.setFillColor(CGColor(srgbRed: 1.0, green: 0.48, blue: 0.0, alpha: 1))
    context.fillPath()
    context.setShadow(offset: .zero, blur: 0, color: nil)
    context.addPath(path)
    context.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
    context.setLineWidth(10 * scale)
    context.strokePath()
    // Below 64 pixels the letters would only be noise; the orange badge alone tells the builds apart.
    if width >= 64 {
        let font = NSFont.systemFont(ofSize: 108 * scale, weight: .heavy)
        let text = NSAttributedString(string: "DEV", attributes: [.font: font, .foregroundColor: NSColor.white, .kern: 4 * scale])
        let line = CTLineCreateWithAttributedString(text)
        let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        context.textPosition = CGPoint(x: badge.midX - bounds.width / 2 - bounds.minX, y: badge.midY - bounds.height / 2 - bounds.minY)
        CTLineDraw(line, context)
    }

    guard let result = context.makeImage(),
          let data = NSBitmapImageRep(cgImage: result).representation(using: .png, properties: [:]) else { exit(1) }
    try data.write(to: output.appending(path: name))
}
print("wrote \(names.count) images to \(output.path)")
