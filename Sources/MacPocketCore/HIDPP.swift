import Foundation

// Logitech HID++ 2.0 framing and the features every device shares: Root, FeatureSet and DeviceName. One codec for
// the battery reader (`HIDPPBattery`) and the button layer (`LogitechDevice`). Written from the protocol as documented
// publicly: Logitech's HID++ 2.0 feature specifications, the Linux kernel driver (drivers/hid/hid-logitech-hidpp.c)
// and Solaar (lib/logitech_receiver). Nothing here touches IOKit: the app supplies an `HIDPPLink` over the device's
// vendor collection.

public enum HIDPP {
    public static let vendorID = 0x046D
    public static let shortReportID: UInt8 = 0x10
    public static let longReportID: UInt8 = 0x11
    public static let shortReportLength = 7
    public static let longReportLength = 20
    /// A device connected directly (Bluetooth, cable) answers as 0xFF; behind a Bolt or Unifying receiver it
    /// answers as its pairing slot.
    public static let directDevice: UInt8 = 0xFF
    public static let receiverSlots: ClosedRange<UInt8> = 1...6
    /// Usage page of the HID++ collection of a Bluetooth device (long reports only).
    public static let bluetoothUsagePage = 0xFF43
    /// Usage page of the HID++ collection of a receiver or a device on its cable.
    public static let usbUsagePage = 0xFF00
    /// HID++ 1.0 notification a receiver sends when a paired device connects or disconnects.
    static let receiverConnectionSubID: UInt8 = 0x41
    /// Software IDs, so each reader recognises its own answers among the others on the same device.
    public static let batterySoftwareID: UInt8 = 0x1
    public static let controlsSoftwareID: UInt8 = 0xB
}

/// One HID++ report: [report ID, device index, feature index (sub ID in HID++ 1.0), function << 4 | software ID,
/// parameters…]. A software ID of 0 marks the device's own event; requests carry the sender's ID so their answers
/// can be told apart from events and from other programs' answers.
public struct HIDPPMessage: Equatable, Sendable {
    public var deviceIndex: UInt8
    public var featureIndex: UInt8
    public var function: UInt8
    public var softwareID: UInt8
    public var parameters: [UInt8]
    /// Sent as a 7-byte report. Only receivers and devices on a cable accept those.
    public var isShort = false

    public init(deviceIndex: UInt8, featureIndex: UInt8, function: UInt8, softwareID: UInt8, parameters: [UInt8] = []) {
        self.deviceIndex = deviceIndex
        self.featureIndex = featureIndex
        self.function = function & 0x0F
        self.softwareID = softwareID & 0x0F
        self.parameters = Array(parameters.prefix(HIDPP.longReportLength - 4))
    }

    /// Reads a short (0x10) or long (0x11) report, report ID first; nil for any other report.
    public init?(report: [UInt8]) {
        guard let id = report.first else { return nil }
        let length = id == HIDPP.shortReportID ? HIDPP.shortReportLength : id == HIDPP.longReportID ? HIDPP.longReportLength : 0
        guard length > 0, report.count >= length else { return nil }
        self.init(deviceIndex: report[1], featureIndex: report[2], function: report[3] >> 4, softwareID: report[3] & 0x0F,
                  parameters: Array(report[4..<length]))
    }

    /// Requests go out as 20-byte long reports, which every device accepts, unless they ask for a short one.
    public var report: [UInt8] {
        let length = isShort ? HIDPP.shortReportLength : HIDPP.longReportLength
        let head = [isShort ? HIDPP.shortReportID : HIDPP.longReportID, deviceIndex, featureIndex, function << 4 | softwareID]
        return Array((head + parameters + [UInt8](repeating: 0, count: HIDPP.longReportLength)).prefix(length))
    }

    public var isEvent: Bool { softwareID == 0 }

    /// Whether the report shows that a device is there and awake: one of its own events, or a receiver's notice that a
    /// paired device's link is up. An answer that came too late, an error and a lost link do not count.
    public var showsDevicePresent: Bool {
        // The notice's byte 3 is the wireless protocol; bit 6 of the first parameter set means the link is down
        // (Solaar notifications.py, DJ_PAIRING).
        if featureIndex == HIDPP.receiverConnectionSubID {
            return (function != 0 || softwareID != 0) && parameters.first.map { $0 & 0x40 == 0 } == true
        }
        // From 0x40 up the byte is a HID++ 1.0 notification or an error, not the index of a feature.
        return isEvent && featureIndex < 0x40
    }

    /// What `report` says about this request: its answer, an error frame for it, or nil when it is about something
    /// else. Error frames are [ID, device, 0xFF (HID++ 2.0) or 0x8F (HID++ 1.0), request's feature index, request's
    /// function and software ID, error code].
    public func reply(in report: HIDPPMessage) -> HIDPPReply? {
        // Some Bluetooth devices answer as 0 where 0xFF was asked (Solaar base.py, request).
        guard report.deviceIndex == deviceIndex || (deviceIndex == HIDPP.directDevice && report.deviceIndex == 0) else { return nil }
        let functionByte = function << 4 | softwareID
        if report.featureIndex == HIDPPError.v2Marker || report.featureIndex == HIDPPError.v1Marker {
            let echoed = report.function << 4 | report.softwareID
            guard echoed == featureIndex, report.parameters.count >= 2, report.parameters[0] == functionByte else { return nil }
            let code = report.parameters[1]
            return .error(report.featureIndex == HIDPPError.v2Marker ? .v2(code) : .v1(code))
        }
        guard report.featureIndex == featureIndex, report.function == function, report.softwareID == softwareID else { return nil }
        return .answer(report.parameters)
    }
}

/// An error a device sent instead of an answer.
public enum HIDPPError: Equatable, Sendable, CustomStringConvertible {
    case v2(UInt8)
    case v1(UInt8)

    static let v2Marker: UInt8 = 0xFF
    static let v1Marker: UInt8 = 0x8F

    public var description: String {
        switch self {
        case .v2(let code):
            let names = ["no error", "unknown", "invalid argument", "out of range", "hardware error", "internal",
                         "invalid feature index", "invalid function", "busy", "unsupported"]
            return "HID++ 2.0 error \(code)" + (Int(code) < names.count ? " (\(names[Int(code)]))" : "")
        case .v1(let code):
            let names = ["no error", "invalid sub ID", "invalid address", "invalid value", "connection failed",
                         "too many devices", "already exists", "busy", "unknown device", "resource error"]
            return "HID++ 1.0 error \(code)" + (Int(code) < names.count ? " (\(names[Int(code)]))" : "")
        }
    }
}

public enum HIDPPReply: Equatable, Sendable {
    /// The answer's parameters.
    case answer([UInt8])
    case error(HIDPPError)
}

/// The app's connection to one HID++ device collection.
public protocol HIDPPLink: AnyObject {
    /// Sends `request` and returns what the device said about it, or nil when nothing came within `timeout` (or
    /// the report could not be sent).
    func exchange(_ request: HIDPPMessage, timeout: TimeInterval) -> HIDPPReply?
}

public enum HIDPPFailure: Error, Equatable, Sendable {
    case noAnswer
    case refused(HIDPPError)
    /// The answer was shorter or stranger than the feature defines.
    case malformed
}

/// A feature the device lists, with the index requests use for it.
public struct HIDPPFeature: Equatable, Sendable {
    public let id: UInt16
    public let index: UInt8
    public let version: UInt8

    public init(id: UInt16, index: UInt8, version: UInt8) {
        self.id = id
        self.index = index
        self.version = version
    }

    public static let root: UInt16 = 0x0000
    public static let featureSet: UInt16 = 0x0001
    public static let deviceName: UInt16 = 0x0005
    public static let wirelessStatus: UInt16 = 0x1D4B
    public static let reprogControls: UInt16 = 0x1B04
    public static let thumbWheel: UInt16 = 0x2150

    /// Names of the features worth recognising in the device information; the rest show as their number.
    public static let knownNames: [UInt16: String] = [
        0x0000: "Root", 0x0001: "FeatureSet", 0x0003: "DeviceInformation", 0x0005: "DeviceName",
        0x0007: "DeviceFriendlyName", 0x1000: "BatteryStatus", 0x1001: "BatteryVoltage", 0x1004: "UnifiedBattery",
        0x1814: "ChangeHost", 0x1815: "HostsInfo", 0x19B0: "HapticFeedback", 0x1B04: "ReprogControlsV4",
        0x1D4B: "WirelessDeviceStatus", 0x2110: "SmartShift", 0x2111: "SmartShiftV2", 0x2121: "HiResWheel",
        0x2150: "Thumbwheel", 0x2201: "AdjustableDPI", 0x2202: "ExtendedDPI", 0x6501: "Gestures2",
    ]

    public var name: String { Self.knownNames[id] ?? "Unknown" }
}

/// Requests to one device: `deviceIndex` is 0xFF for a direct connection or a receiver slot.
public struct HIDPPDevice {
    public let link: any HIDPPLink
    public let deviceIndex: UInt8
    public let softwareID: UInt8
    public let timeout: TimeInterval

    public init(link: any HIDPPLink, deviceIndex: UInt8, softwareID: UInt8, timeout: TimeInterval = 1) {
        self.link = link
        self.deviceIndex = deviceIndex
        self.softwareID = softwareID
        self.timeout = timeout
    }

    /// Sends one request and returns its answer's parameters.
    public func call(featureIndex: UInt8, function: UInt8, _ parameters: [UInt8] = [], minimumLength: Int = 0, short: Bool = false,
                     timeout: TimeInterval? = nil) throws(HIDPPFailure) -> [UInt8] {
        var request = HIDPPMessage(deviceIndex: deviceIndex, featureIndex: featureIndex, function: function, softwareID: softwareID,
                                   parameters: parameters)
        request.isShort = short
        switch link.exchange(request, timeout: timeout ?? self.timeout) {
        case nil: throw .noAnswer
        case .error(let error): throw .refused(error)
        case .answer(let answer):
            guard answer.count >= minimumLength else { throw .malformed }
            return answer
        }
    }

    /// Root function 1 (ping): the HID++ version. A HID++ 1.0 device refuses it; an empty receiver slot refuses it
    /// or stays silent.
    public func protocolVersion(short: Bool = false, timeout: TimeInterval? = nil) throws(HIDPPFailure) -> (major: UInt8, minor: UInt8) {
        let ping: UInt8 = 0x5A
        let answer = try call(featureIndex: 0, function: 1, [0, 0, ping], minimumLength: 3, short: short, timeout: timeout)
        guard answer[2] == ping else { throw .malformed }
        return (answer[0], answer[1])
    }

    /// Root function 0 (getFeature): the index of `feature`, nil when the device does not have it.
    public func featureIndex(of feature: UInt16) throws(HIDPPFailure) -> UInt8? {
        let answer = try call(featureIndex: 0, function: 0, [UInt8(feature >> 8), UInt8(feature & 0xFF)], minimumLength: 1)
        return answer[0] == 0 ? nil : answer[0]
    }

    /// Every feature through FeatureSet (getCount, then getFeatureID per index); Root itself is index 0 and not
    /// counted.
    public func features(featureSetIndex: UInt8) throws(HIDPPFailure) -> [HIDPPFeature] {
        let count = try call(featureIndex: featureSetIndex, function: 0, minimumLength: 1)[0]
        var features = [HIDPPFeature(id: HIDPPFeature.root, index: 0, version: 0)]
        guard count > 0 else { return features }
        for index in 1...count {
            let answer = try call(featureIndex: featureSetIndex, function: 1, [index], minimumLength: 4)
            features.append(HIDPPFeature(id: UInt16(answer[0]) << 8 | UInt16(answer[1]), index: index, version: answer[3]))
        }
        return features
    }

    /// DeviceName (0x0005): getCount gives the length, getDeviceName returns it in pieces from an offset.
    public func name(deviceNameIndex: UInt8) throws(HIDPPFailure) -> String {
        let length = Int(try call(featureIndex: deviceNameIndex, function: 0, minimumLength: 1)[0])
        var bytes: [UInt8] = []
        while bytes.count < length {
            let piece = try call(featureIndex: deviceNameIndex, function: 1, [UInt8(bytes.count)])
            let useful = piece.prefix(length - bytes.count)
            guard !useful.isEmpty else { throw .malformed }
            bytes += useful
        }
        guard let name = String(bytes: bytes.prefix { $0 != 0 }, encoding: .utf8) else { throw .malformed }
        return name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// DeviceName getDeviceType: what the device calls itself.
    public func kind(deviceNameIndex: UInt8) throws(HIDPPFailure) -> HIDPPDeviceKind {
        HIDPPDeviceKind(typeCode: try call(featureIndex: deviceNameIndex, function: 2, minimumLength: 1)[0])
    }
}

/// DeviceName's device type, as far as MacPocket tells devices apart.
public enum HIDPPDeviceKind: String, Sendable {
    case keyboard, mouse, other

    public init(typeCode: UInt8) {
        switch typeCode {
        case 0, 2: self = .keyboard // keyboard, numeric keypad
        case 3, 5: self = .mouse // mouse, trackball
        default: self = .other
        }
    }
}

/// How a Logitech device is connected, from the HID++ collection it was found through.
public enum LogitechTransport: String, Sendable {
    case bluetooth
    /// A receiver, or a device on its cable.
    case usb

    /// nil for a device whose HID++ side MacPocket does not speak. The Bluetooth page alone is not enough: Logitech's
    /// Litra lights use it over USB for a protocol of their own.
    public init?(transportName: String, usagePages: [Int]) {
        if transportName.lowercased().contains("bluetooth") {
            guard usagePages.contains(HIDPP.bluetoothUsagePage) else { return nil }
            self = .bluetooth
        } else {
            guard usagePages.contains(HIDPP.usbUsagePage) else { return nil }
            self = .usb
        }
    }
}
