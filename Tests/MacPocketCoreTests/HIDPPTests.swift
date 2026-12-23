import MacPocketCore
import XCTest

/// HID++ framing and the shared features, from byte fixtures.
final class HIDPPTests: XCTestCase {
    private func message(_ bytes: [UInt8]) throws -> HIDPPMessage {
        try XCTUnwrap(HIDPPMessage(report: ScriptedHIDPPLink.padded(bytes)))
    }

    private func device(_ link: ScriptedHIDPPLink, index: UInt8 = HIDPP.directDevice) -> HIDPPDevice {
        HIDPPDevice(link: link, deviceIndex: index, softwareID: HIDPP.controlsSoftwareID)
    }

    func testARequestIsATwentyByteLongReport() {
        let request = HIDPPMessage(deviceIndex: 0xFF, featureIndex: 0, function: 0, softwareID: 0xB, parameters: [0x1B, 0x04])
        XCTAssertEqual(request.longReport, [0x11, 0xFF, 0x00, 0x0B, 0x1B, 0x04] + [UInt8](repeating: 0, count: 14))
        let long = HIDPPMessage(deviceIndex: 1, featureIndex: 2, function: 3, softwareID: 4, parameters: .init(repeating: 9, count: 40))
        XCTAssertEqual(long.longReport.count, 20, "parameters beyond the report are cut")
    }

    func testOnlyWholeHIDPPReportsAreRead() throws {
        XCTAssertNil(HIDPPMessage(report: []))
        XCTAssertNil(HIDPPMessage(report: [0x02, 0, 0, 0, 0x20, 0, 0, 0]), "a plain mouse report")
        XCTAssertNil(HIDPPMessage(report: [0x11, 0xFF, 0x06, 0x01]), "a cut long report")
        let short = try XCTUnwrap(HIDPPMessage(report: [0x10, 0x02, 0x07, 0x3B, 1, 2, 3]))
        XCTAssertEqual(short, HIDPPMessage(deviceIndex: 2, featureIndex: 7, function: 3, softwareID: 0xB, parameters: [1, 2, 3]))
    }

    func testARequestRecognisesOnlyItsOwnAnswer() throws {
        let request = HIDPPMessage(deviceIndex: 0xFF, featureIndex: 6, function: 1, softwareID: 0xB)
        XCTAssertEqual(request.reply(in: try message([0x10, 0xFF, 6, 0x1B, 5, 0, 0])), .answer([5, 0, 0]))
        XCTAssertNil(request.reply(in: try message([0x11, 0xFF, 6, 0x11, 5])), "the battery reader's answer")
        XCTAssertNil(request.reply(in: try message([0x11, 0xFF, 6, 0x10, 5])), "the device's own event")
        XCTAssertNil(request.reply(in: try message([0x11, 0xFF, 7, 0x1B, 5])), "another feature")
        XCTAssertNil(request.reply(in: try message([0x11, 0x01, 6, 0x1B, 5])), "another device")
    }

    func testErrorFramesNameTheRequestTheyRefuse() throws {
        let request = HIDPPMessage(deviceIndex: 0xFF, featureIndex: 6, function: 1, softwareID: 0xB)
        XCTAssertEqual(request.reply(in: try message([0x11, 0xFF, 0xFF, 6, 0x1B, 5])), .error(.v2(5)))
        XCTAssertNil(request.reply(in: try message([0x11, 0xFF, 0xFF, 7, 0x1B, 5])), "another request's error")
        // A receiver refuses a HID++ 2.0 request to an empty slot with a short HID++ 1.0 error.
        let slot = HIDPPMessage(deviceIndex: 3, featureIndex: 0, function: 1, softwareID: 0xB)
        XCTAssertEqual(slot.reply(in: try message([0x10, 3, 0x8F, 0, 0x1B, 8, 0])), .error(.v1(8)))
        XCTAssertEqual(HIDPPError.v1(8).description, "HID++ 1.0 error 8 (unknown device)")
        XCTAssertEqual(HIDPPError.v2(200).description, "HID++ 2.0 error 200")
    }

    func testVersionFeaturesAndNameAreRead() throws {
        let link = ScriptedHIDPPLink([
            [0x11, 0xFF, 0x00, 0x1B]: [0x11, 0xFF, 0x00, 0x1B, 4, 5, 0x5A],
            [0x11, 0xFF, 0x00, 0x0B, 0x00, 0x01]: [0x11, 0xFF, 0x00, 0x0B, 1],
            [0x11, 0xFF, 0x01, 0x0B]: [0x11, 0xFF, 0x01, 0x0B, 2],
            [0x11, 0xFF, 0x01, 0x1B, 1]: [0x11, 0xFF, 0x01, 0x1B, 0x00, 0x01, 0, 2],
            [0x11, 0xFF, 0x01, 0x1B, 2]: [0x11, 0xFF, 0x01, 0x1B, 0x00, 0x05, 0, 1],
            [0x11, 0xFF, 0x02, 0x0B]: [0x11, 0xFF, 0x02, 0x0B, 18],
            [0x11, 0xFF, 0x02, 0x1B, 0]: [0x11, 0xFF, 0x02, 0x1B] + Array("MX Master 4 for ".utf8),
            [0x11, 0xFF, 0x02, 0x1B, 16]: [0x11, 0xFF, 0x02, 0x1B] + Array("M4".utf8),
            [0x11, 0xFF, 0x02, 0x2B]: [0x11, 0xFF, 0x02, 0x2B, 3],
        ])
        let device = device(link)
        let version = try device.protocolVersion()
        XCTAssertEqual([version.major, version.minor], [4, 5])
        XCTAssertEqual(try device.featureIndex(of: 0x0001), 1)
        XCTAssertEqual(try device.features(featureSetIndex: 1), [.init(id: 0, index: 0, version: 0), .init(id: 1, index: 1, version: 2),
                                                                 .init(id: 5, index: 2, version: 1)])
        XCTAssertEqual(try device.name(deviceNameIndex: 2), "MX Master 4 for M4")
        XCTAssertEqual(try device.kind(deviceNameIndex: 2), .mouse)
    }

    func testMissingRefusedAndStrangeAnswersAreToldApart() {
        let link = ScriptedHIDPPLink([
            [0x11, 0xFF, 0x00, 0x1B]: [0x11, 0xFF, 0x00, 0x1B, 4, 5, 0x11], // the ping byte did not come back
            [0x11, 0xFF, 0x00, 0x0B]: [0x11, 0xFF, 0x00, 0x0B, 0],
            [0x11, 0xFF, 0x01, 0x0B]: [0x11, 0xFF, 0xFF, 0x01, 0x0B, 8],
        ])
        let device = device(link)
        XCTAssertThrowsError(try device.protocolVersion()) { XCTAssertEqual($0 as? HIDPPFailure, .malformed) }
        XCTAssertNil(try device.featureIndex(of: 0x1B04), "index 0 means the device lacks the feature")
        XCTAssertThrowsError(try device.features(featureSetIndex: 1)) { XCTAssertEqual($0 as? HIDPPFailure, .refused(.v2(8))) }
        XCTAssertThrowsError(try device.name(deviceNameIndex: 9)) { XCTAssertEqual($0 as? HIDPPFailure, .noAnswer) }
    }

    /// A device that claims a long name but sends nothing must not be asked forever.
    func testANameThatNeverComesEnds() {
        let silent = ScriptedHIDPPLink([[0x11, 0xFF, 0x02, 0x0B]: [0x11, 0xFF, 0x02, 0x0B, 200]])
        XCTAssertThrowsError(try device(silent).name(deviceNameIndex: 2))
        XCTAssertEqual(silent.sent.count, 2)
    }
}
