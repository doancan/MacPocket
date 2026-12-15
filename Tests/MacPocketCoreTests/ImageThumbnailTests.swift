import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import MacPocketCore

final class ImageThumbnailTests: XCTestCase {
    private func pngData(width: Int, height: Int) throws -> Data {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = try XCTUnwrap(context.makeImage())
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }

    func testPixelSizeScalesPointsAndNeverReachesZero() {
        XCTAssertEqual(ImageThumbnail.maxPixelSize(displayPoints: 34, scale: 2), 68)
        XCTAssertEqual(ImageThumbnail.maxPixelSize(displayPoints: 30, scale: 0.5), 30, "A scale below 1 is treated as 1")
        XCTAssertEqual(ImageThumbnail.maxPixelSize(displayPoints: 0, scale: 2), 1)
        XCTAssertEqual(ImageThumbnail.maxPixelSize(displayPoints: -5, scale: 2), 1)
    }

    func testLargeImageIsDownscaledKeepingAspectRatio() throws {
        let thumbnail = try XCTUnwrap(ImageThumbnail.make(from: pngData(width: 4000, height: 2000), maxPixelSize: 68))
        XCTAssertEqual(thumbnail.width, 68)
        XCTAssertEqual(thumbnail.height, 34)
    }

    func testSmallImageIsNotEnlarged() throws {
        let thumbnail = try XCTUnwrap(ImageThumbnail.make(from: pngData(width: 20, height: 10), maxPixelSize: 68))
        XCTAssertLessThanOrEqual(max(thumbnail.width, thumbnail.height), 68)
    }

    func testNonImageDataGivesNil() {
        XCTAssertNil(ImageThumbnail.make(from: Data("not an image".utf8), maxPixelSize: 68))
        XCTAssertNil(ImageThumbnail.make(from: Data(), maxPixelSize: 68))
    }
}
