import SwiftUI
import XCTest
@testable import MacPocketApp

final class HistoryLayersTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_000)

    private func samples(_ count: Int, interval: TimeInterval = 2, gpu: (Int) -> Double? = { _ in 10 }) -> [PocketSample] {
        (0..<count).map { PocketSample(date: start.addingTimeInterval(Double($0) * interval), cpuUser: 20, cpuSystem: 10,
                                       memoryUsedFraction: nil, gpu: gpu($0)) }
    }

    func testTheNewestSampleSitsAtTheRightEdgeAtAFixedScale() {
        let layers = HistoryLayers(samples: samples(5), window: 8, size: CGSize(width: 800, height: 200))
        XCTAssertEqual(layers.pixelsPerSecond, 100)
        let bounds = layers.userEdge.boundingRect
        XCTAssertEqual(bounds.maxX, 800, accuracy: 0.001)
        XCTAssertEqual(bounds.minX, 0, accuracy: 0.001, "four intervals of 2 s at 100 px/s")
        XCTAssertEqual(bounds.minY, 200 * (1 - 0.30), accuracy: 0.001, "user plus system, 30 %")
    }

    func testTooLittleDataOrAnEmptySizeDrawsNothing() {
        XCTAssertTrue(HistoryLayers(samples: samples(1), window: 10, size: CGSize(width: 100, height: 100)).userArea.isEmpty)
        XCTAssertTrue(HistoryLayers(samples: samples(5), window: 10, size: .zero).userArea.isEmpty)
        XCTAssertTrue(HistoryLayers(samples: samples(5), window: 0, size: CGSize(width: 100, height: 100)).userArea.isEmpty)
    }

    func testAMissingGPUReadingBreaksTheLineInsteadOfDrawingZero() {
        let withGap = HistoryLayers(samples: samples(5) { $0 == 2 ? nil : 50 }, window: 8, size: CGSize(width: 800, height: 100))
        var subpaths = 0
        withGap.gpuLine.forEach { if case .move = $0 { subpaths += 1 } }
        XCTAssertEqual(subpaths, 2)
        XCTAssertTrue(HistoryLayers(samples: samples(5) { _ in nil }, window: 8, size: CGSize(width: 800, height: 100)).gpuLine.isEmpty)
    }

    func testValuesBeyondTheScaleAreClamped() {
        let wild = [PocketSample(date: start, cpuUser: 300, cpuSystem: 50, memoryUsedFraction: nil, gpu: -20),
                    PocketSample(date: start.addingTimeInterval(2), cpuUser: 300, cpuSystem: 50, memoryUsedFraction: nil, gpu: 500)]
        let layers = HistoryLayers(samples: wild, window: 2, size: CGSize(width: 100, height: 100))
        XCTAssertGreaterThanOrEqual(layers.userEdge.boundingRect.minY, 0)
        XCTAssertLessThanOrEqual(layers.gpuLine.boundingRect.maxY, 100)
    }
}

final class HistoryCurveTests: XCTestCase {
    private let jagged: [CGPoint] = [(0, 10), (20, 80), (40, 15), (60, 60), (80, 55), (100, 5), (120, 95)].map { CGPoint(x: $0.0, y: $0.1) }

    func testAddingASampleOnlyAddsASegment() {
        let before = HistoryCurve(points: Array(jagged.prefix(5)))
        let after = HistoryCurve(points: Array(jagged.prefix(6)))
        XCTAssertEqual(after.segments.count, before.segments.count + 1)
        XCTAssertEqual(Array(after.segments.prefix(before.segments.count)), before.segments,
                       "what is already on screen keeps its shape when a sample arrives")
    }

    func testTheCurveNeverLeavesTheRangeOfTheValuesItJoins() {
        for segment in HistoryCurve(points: jagged).segments {
            let low = min(segment.start.y, segment.end.y), high = max(segment.start.y, segment.end.y)
            // Control points may sit outside only by the tangent's reach; a turn in direction is flattened to the value.
            XCTAssertGreaterThanOrEqual(segment.control1.y, min(low, 0) - 0.001)
            XCTAssertLessThanOrEqual(segment.control1.y, max(high, 100) + 0.001)
        }
        let flat = HistoryCurve(points: [CGPoint(x: 0, y: 50), CGPoint(x: 10, y: 50), CGPoint(x: 20, y: 50)])
        XCTAssertTrue(flat.segments.allSatisfy { $0.control1.y == 50 && $0.control2.y == 50 }, "a steady value stays a straight line")
    }

    func testADirectionTurnStartsFlat() {
        let up = [CGPoint(x: 0, y: 0), CGPoint(x: 10, y: 40), CGPoint(x: 20, y: 10)]
        XCTAssertEqual(HistoryCurve(points: up).segments[1].control1.y, 40, accuracy: 0.001, "the peak leaves horizontally")
    }

    func testSamplesAtTheSameInstantDoNotProduceBrokenSegments() {
        let curve = HistoryCurve(points: [CGPoint(x: 0, y: 0), CGPoint(x: 0, y: 10), CGPoint(x: 10, y: 20)])
        XCTAssertEqual(curve.segments.count, 1)
        XCTAssertTrue(curve.segments.allSatisfy { $0.control1.x.isFinite && $0.control1.y.isFinite })
    }

    func testBackwardWalksTheSameCurveInReverse() {
        let curve = HistoryCurve(points: jagged)
        var path = Path()
        curve.forward(into: &path, moveToStart: true)
        curve.backward(into: &path)
        XCTAssertEqual(path.currentPoint?.x ?? -1, 0, accuracy: 0.001)
    }

    func testOnlyTheLastWindowIsDrawn() {
        let start = Date(timeIntervalSince1970: 5_000)
        let samples = (0..<200).map { PocketSample(date: start.addingTimeInterval(Double($0) * 2), cpuUser: 20, cpuSystem: 5, memoryUsedFraction: nil) }
        let layers = HistoryLayers(samples: samples, window: 60, size: CGSize(width: 600, height: 100))
        XCTAssertEqual(layers.pixelsPerSecond, 10)
        XCTAssertGreaterThanOrEqual(layers.userEdge.boundingRect.minX, -60 - 0.001, "nothing older than the window plus a tenth of it")
        XCTAssertLessThan(layers.userEdge.boundingRect.minX, -50, "the margin is used, so the left edge is never bare")
    }
}
