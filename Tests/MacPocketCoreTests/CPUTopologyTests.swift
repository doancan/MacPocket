import XCTest
@testable import MacPocketCore

final class CPUTopologyTests: XCTestCase {
    private func levels(_ pairs: (String, Int)...) -> [(name: String, cpuCount: Int)] { pairs.map { (name: $0.0, cpuCount: $0.1) } }

    func testTheClusterTypeEachCPUReportsDecidesItsKind() {
        // An M1 Max: two efficiency cores first, then eight performance cores.
        let types: [String?] = ["E", "E"] + Array(repeating: "P", count: 8)
        let topology = CPUTopology.resolve(logicalCPUCount: 10, clusterTypes: types, performanceLevels: [])
        XCTAssertEqual(topology.efficiencyCount, 2)
        XCTAssertEqual(topology.performanceCount, 8)
        XCTAssertEqual(topology.kind(at: 0), .efficiency)
        XCTAssertEqual(topology.kind(at: 2), .performance)
    }

    func testAnOrderOtherThanEfficiencyFirstIsStillRead() {
        let types: [String?] = ["P", "E", "P", "E"]
        XCTAssertEqual(CPUTopology.resolve(logicalCPUCount: 4, clusterTypes: types, performanceLevels: []).kinds,
                       [.performance, .efficiency, .performance, .efficiency])
    }

    func testAnUnknownClusterLetterIsAPerformanceKindNotAnError() {
        let types: [String?] = ["E", "S", "P", "x"]
        XCTAssertEqual(CPUTopology.resolve(logicalCPUCount: 4, clusterTypes: types, performanceLevels: []).kinds,
                       [.efficiency, .performance, .performance, .performance])
    }

    func testWithoutClusterTypesThePerformanceLevelsAreUsedWithEfficiencyFirst() {
        // An M4 Pro: four efficiency and ten performance cores.
        let topology = CPUTopology.resolve(logicalCPUCount: 14, clusterTypes: Array(repeating: nil, count: 14),
                                           performanceLevels: levels(("Performance", 10), ("Efficiency", 4)))
        XCTAssertEqual(topology.efficiencyCount, 4)
        XCTAssertEqual(topology.performanceCount, 10)
        XCTAssertEqual(topology.kind(at: 3), .efficiency)
        XCTAssertEqual(topology.kind(at: 4), .performance)
    }

    func testAMissingClusterTypeFallsBackInsteadOfMixingSources() {
        let types: [String?] = ["E", nil, "P", "P"]
        let topology = CPUTopology.resolve(logicalCPUCount: 4, clusterTypes: types, performanceLevels: levels(("Performance", 3), ("Efficiency", 1)))
        XCTAssertEqual(topology.kinds, [.efficiency, .performance, .performance, .performance])
    }

    func testAnIntelMacHasOnlyPerformanceCores() {
        let topology = CPUTopology.resolve(logicalCPUCount: 8, clusterTypes: Array(repeating: nil, count: 8), performanceLevels: [])
        XCTAssertFalse(topology.hasEfficiencyCores)
        XCTAssertEqual(topology.performanceCount, 8)
    }

    func testMoreThanTwoLevelsAndNonsenseCountsDoNotTrap() {
        // A generation with a further level (named anything) keeps it as a performance kind.
        let topology = CPUTopology.resolve(logicalCPUCount: 6, clusterTypes: [], performanceLevels: levels(("Super", 2), ("Performance", 2), ("Efficiency", 2)))
        XCTAssertEqual(topology.efficiencyCount, 2)
        XCTAssertEqual(topology.performanceCount, 4)
        // More efficiency cores claimed than CPUs exist, and a negative CPU count.
        XCTAssertEqual(CPUTopology.resolve(logicalCPUCount: 2, clusterTypes: [], performanceLevels: levels(("Efficiency", 99))).efficiencyCount, 2)
        XCTAssertTrue(CPUTopology.resolve(logicalCPUCount: -3, clusterTypes: [], performanceLevels: []).kinds.isEmpty)
    }

    func testACoreBeyondTheTopologyCountsAsPerformance() {
        XCTAssertEqual(CPUTopology(kinds: [.efficiency]).kind(at: 5), .performance)
        XCTAssertEqual(CPUTopology(kinds: [.efficiency]).kind(at: -1), .performance)
    }

    func testTheLiveTopologyMatchesThisMacsCPUCount() {
        XCTAssertEqual(CPUTopology.current.kinds.count, ProcessInfo.processInfo.processorCount)
    }
}
