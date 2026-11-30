import XCTest
@testable import MacPocketCore

final class GPUSamplerTests: XCTestCase {
    func testTargetedPropertiesMatchWholeTableParsing() throws {
        let properties: [String: Any] = ["PerformanceStatistics": ["Device Utilization %": 28, "Renderer Utilization %": 27,
            "Tiler Utilization %": 14, "In use system memory": 1_073_741_824], "model":"Fixture GPU", "gpu-core-count":16,
            "UnrelatedDriverData": Data(repeating: 0, count: 100_000)]
        var requested: [String] = []
        let result = try XCTUnwrap(GPUSampler.snapshot { requested.append($0); return properties[$0] })
        XCTAssertEqual(result, GPUSnapshot(properties: properties))
        XCTAssertEqual(Set(requested), ["PerformanceStatistics", "model", "gpu-core-count"])
        XCTAssertEqual(requested.count, 3)
    }
    func testDeveloperCountersAreParsedAndAbsentOnesStayNil() throws {
        let full = try XCTUnwrap(GPUSampler.snapshot { $0 == "PerformanceStatistics" ? ["Device Utilization %": 5,
            "Alloc system memory": 6_686_457_856, "Allocated PB Size": 187_039_744, "TiledSceneBytes": 1_671_168,
            "SplitSceneCount": 12, "recoveryCount": 2] : nil })
        XCTAssertEqual(full.allocatedMemoryBytes, 6_686_457_856)
        XCTAssertEqual(full.parameterBufferBytes, 187_039_744)
        XCTAssertEqual(full.tiledSceneBytes, 1_671_168)
        XCTAssertEqual(full.splitSceneCount, 12)
        XCTAssertEqual(full.recoveryCount, 2)
        let bare = try XCTUnwrap(GPUSampler.snapshot { $0 == "PerformanceStatistics" ? ["Device Utilization %": 5] : nil })
        XCTAssertNil(bare.splitSceneCount, "a counter the driver does not publish is not reported as zero")
        XCTAssertNil(bare.recoveryCount)
        let hostile = try XCTUnwrap(GPUSampler.snapshot { $0 == "PerformanceStatistics" ? ["Device Utilization %": 5,
            "SplitSceneCount": -4, "recoveryCount": 1e30] : nil })
        XCTAssertEqual(hostile.splitSceneCount, 0, "a negative counter is clamped")
        XCTAssertNotNil(hostile.recoveryCount, "a huge one does not trap")
    }
    func testMissingOrMalformedStatisticsSkipMetadataAndDoNotInventZero() {
        for value in [nil, "unreadable"] as [Any?] {
            var requested: [String] = []
            XCTAssertNil(GPUSampler.snapshot { requested.append($0); return value })
            XCTAssertEqual(requested, ["PerformanceStatistics"])
        }
        XCTAssertNil(GPUSampler.snapshot { $0 == "PerformanceStatistics" ? ["Renderer Utilization %": 25] : nil })
    }
    func testOptionalMetadataCanBeMissingAndFallbackCounterStillWorks() throws {
        let result = try XCTUnwrap(GPUSampler.snapshot { $0 == "PerformanceStatistics" ? ["GPU Activity(%)": 0] : nil })
        XCTAssertEqual(result.utilizationPercent, 0)
        XCTAssertNil(result.model)
        XCTAssertNil(result.coreCount)
        XCTAssertNil(result.memoryInUseBytes)
    }
    func testEverySampleReadsFreshStatisticsAndMetadata() throws {
        var load = 10, cores = 8
        let read: (String) -> Any? = { key in
            switch key {
            case "PerformanceStatistics": ["Device Utilization %": load]
            case "gpu-core-count": cores
            case "model": "Fixture GPU"
            default: nil
            }
        }
        XCTAssertEqual(GPUSampler.snapshot(readProperty: read)?.utilizationPercent, 10)
        load = 80
        cores = 16
        let fresh = try XCTUnwrap(GPUSampler.snapshot(readProperty: read))
        XCTAssertEqual(fresh.utilizationPercent, 80)
        XCTAssertEqual(fresh.coreCount, 16)
    }
}
