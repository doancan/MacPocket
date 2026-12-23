import Foundation

// What MacPocket does with a Logitech device over HID++ beyond its battery: REPROG_CONTROLS_V4 (0x1B04) and THUMBWHEEL
// (0x2150), to learn which controls it has and to divert the ones with an action. Written from Logitech's published
// feature specifications and Solaar (special_keys.py, hidpp20.py); OpenLogi's documented device behaviour was used to
// check control IDs and the thumb wheel's units. A keyboard's profile is read like a mouse's; only mouse controls
// can be assigned today.

/// One control of REPROG_CONTROLS_V4 as `getCidInfo` describes it.
public struct LogitechControl: Equatable, Sendable, Identifiable {
    /// Control ID: the same physical button has the same ID on every Logitech device.
    public let cid: UInt16
    /// Task ID: what the control does by default.
    public let taskID: UInt16
    /// getCidInfo byte 4: bit 0 mouse button, 1 Fn key, 2 non-standard, 3 Fn-sensitive, 4 reprogrammable,
    /// 5 divertable, 6 persistently divertable, 7 virtual.
    public let flags: UInt8
    /// getCidInfo byte 8: bit 0 raw XY, 1 force raw XY, 2 analytics key events, 3 raw wheel.
    public let extendedFlags: UInt8
    public let position: UInt8
    public let group: UInt8
    public let groupMask: UInt8

    public init(cid: UInt16, taskID: UInt16, flags: UInt8, extendedFlags: UInt8 = 0, position: UInt8 = 0, group: UInt8 = 0,
                groupMask: UInt8 = 0) {
        self.cid = cid
        self.taskID = taskID
        self.flags = flags
        self.extendedFlags = extendedFlags
        self.position = position
        self.group = group
        self.groupMask = groupMask
    }

    public var id: UInt16 { cid }
    public var isMouseButton: Bool { flags & 0x01 != 0 }
    public var isReprogrammable: Bool { flags & 0x10 != 0 }
    public var isDivertable: Bool { flags & 0x20 != 0 }
    public var isPersistentlyDivertable: Bool { flags & 0x40 != 0 }
    public var isVirtual: Bool { flags & 0x80 != 0 }
    public var reportsRawXY: Bool { extendedFlags & 0x01 != 0 }

    /// Middle, back, forward and wheel tilt: macOS delivers these as ordinary mouse events, which the button tap
    /// already handles. Diverting them too would act twice on one press.
    public static let deliveredByMacOS: Set<UInt16> = [0x52, 0x53, 0x56, 0x5B, 0x5D]

    /// A physical control only HID++ reports, so MacPocket has to take it over to give it an action. Virtual controls
    /// (a gesture the firmware synthesises) are left out; left and right click are never divertable.
    public var isAssignable: Bool { isDivertable && !isVirtual && !Self.deliveredByMacOS.contains(cid) }
}

/// THUMBWHEEL getThumbwheelInfo: the side wheel of the MX mice.
public struct LogitechThumbWheel: Equatable, Sendable {
    /// Notches per turn as an ordinary scroll wheel, and increments per turn while diverted.
    public let nativeResolution: Int
    public let divertedResolution: Int
    /// Which way a positive rotation turns; it differs between models.
    public let positiveIsLeft: Bool
    public let reportsTap: Bool

    public init(nativeResolution: Int, divertedResolution: Int, positiveIsLeft: Bool, reportsTap: Bool) {
        self.nativeResolution = nativeResolution
        self.divertedResolution = divertedResolution
        self.positiveIsLeft = positiveIsLeft
        self.reportsTap = reportsTap
    }

    /// Diverted increments that make up one native notch; at least 1.
    public var incrementsPerNotch: Int {
        guard nativeResolution > 0, divertedResolution > nativeResolution else { return 1 }
        return divertedResolution / nativeResolution
    }
}

extension HIDPPDevice {
    /// REPROG_CONTROLS_V4 getCount and getCidInfo for each control.
    public func controls(reprogIndex: UInt8) throws(HIDPPFailure) -> [LogitechControl] {
        let count = try call(featureIndex: reprogIndex, function: 0, minimumLength: 1)[0]
        var controls: [LogitechControl] = []
        for index in 0..<count {
            let info = try call(featureIndex: reprogIndex, function: 1, [index], minimumLength: 8)
            controls.append(LogitechControl(cid: UInt16(info[0]) << 8 | UInt16(info[1]), taskID: UInt16(info[2]) << 8 | UInt16(info[3]),
                                            flags: info[4], extendedFlags: info.count > 8 ? info[8] : 0, position: info[5],
                                            group: info[6], groupMask: info[7]))
        }
        return controls
    }

    /// REPROG_CONTROLS_V4 getCidReporting: whether the control is diverted now (by anyone).
    public func isDiverted(_ cid: UInt16, reprogIndex: UInt8) throws(HIDPPFailure) -> Bool {
        let answer = try call(featureIndex: reprogIndex, function: 2, [UInt8(cid >> 8), UInt8(cid & 0xFF)], minimumLength: 3)
        guard UInt16(answer[0]) << 8 | UInt16(answer[1]) == cid else { throw .malformed }
        return answer[2] & LogitechDivert.divertedBit != 0
    }

    /// REPROG_CONTROLS_V4 setCidReporting: diverts the control to MacPocket or gives it back. Only the divert bit
    /// is marked valid, so persistence, raw XY and any remap stay as they are; the divert is temporary and the
    /// device forgets it when it powers off or reconnects.
    public func setDiverted(_ diverted: Bool, cid: UInt16, reprogIndex: UInt8) throws(HIDPPFailure) {
        _ = try call(featureIndex: reprogIndex, function: 3, LogitechDivert.request(cid: cid, diverted: diverted))
    }

    public func thumbWheel(index: UInt8) throws(HIDPPFailure) -> LogitechThumbWheel {
        let info = try call(featureIndex: index, function: 0, minimumLength: 6)
        return LogitechThumbWheel(nativeResolution: Int(info[0]) << 8 | Int(info[1]), divertedResolution: Int(info[2]) << 8 | Int(info[3]),
                                  positiveIsLeft: info[4] & 0x01 == 0, reportsTap: info[5] & 0x08 != 0)
    }

    /// THUMBWHEEL getThumbwheelStatus: whether the wheel is diverted now (by anyone).
    public func isThumbWheelDiverted(index: UInt8) throws(HIDPPFailure) -> Bool {
        try call(featureIndex: index, function: 1, minimumLength: 1)[0] == 1
    }

    /// THUMBWHEEL setThumbwheelReporting: diverted rotation arrives as events instead of scrolling. The sign is always
    /// the wheel's own (byte 1 zero).
    public func setThumbWheelDiverted(_ diverted: Bool, index: UInt8) throws(HIDPPFailure) {
        _ = try call(featureIndex: index, function: 2, [diverted ? 1 : 0, 0])
    }
}

public enum LogitechDivert {
    static let divertedBit: UInt8 = 0x01
    static let divertValidBit: UInt8 = 0x02

    /// setCidReporting parameters: [cid hi, cid lo, flags, remap hi, remap lo]; a remap of 0 keeps the current one.
    public static func request(cid: UInt16, diverted: Bool) -> [UInt8] {
        [UInt8(cid >> 8), UInt8(cid & 0xFF), divertValidBit | (diverted ? divertedBit : 0), 0, 0]
    }
}

/// A set of diverted controls: what MacPocket wants, or what a device has.
public struct LogitechDiverts: Codable, Equatable, Sendable {
    public var controls: Set<UInt16>
    public var thumbWheel: Bool

    public init(controls: Set<UInt16> = [], thumbWheel: Bool = false) {
        self.controls = controls
        self.thumbWheel = thumbWheel
    }
}

/// What MacPocket wants from every connected device now.
public enum LogitechDivertRequest: Equatable, Sendable {
    /// The controls with an action in the app in front.
    case only(LogitechDiverts)
    /// Every assignable control and the thumb wheel, while the person is asked to press a button.
    case everything

    /// What to divert on one device. Controls another program holds are left to it.
    public func diverts(for profile: LogitechDeviceProfile, heldByOthers: LogitechDiverts) -> LogitechDiverts {
        let available = Set(profile.assignableControls.map(\.cid)).subtracting(heldByOthers.controls)
        let wheel = profile.isMouse && profile.thumbWheel != nil && !heldByOthers.thumbWheel
        return switch self {
        case .only(let wanted): LogitechDiverts(controls: wanted.controls.intersection(available), thumbWheel: wanted.thumbWheel && wheel)
        case .everything: LogitechDiverts(controls: available, thumbWheel: wheel)
        }
    }
}

/// What MacPocket learned about one Logitech device; also the device information the person can copy.
public struct LogitechDeviceProfile: Equatable, Sendable {
    public var name: String
    public var productID: Int
    public var transport: LogitechTransport
    public var deviceIndex: UInt8
    /// nil when the device does not say.
    public var kind: HIDPPDeviceKind?
    public var protocolVersion: String
    public var features: [HIDPPFeature]
    public var controls: [LogitechControl]
    public var thumbWheel: LogitechThumbWheel?
    /// What was already diverted when MacPocket looked: by another program (Logi Options+), or by a MacPocket that
    /// did not quit cleanly.
    public var foundDiverted = LogitechDiverts()

    public init(name: String, productID: Int, transport: LogitechTransport, deviceIndex: UInt8, kind: HIDPPDeviceKind? = nil,
                protocolVersion: String, features: [HIDPPFeature], controls: [LogitechControl], thumbWheel: LogitechThumbWheel? = nil,
                foundDiverted: LogitechDiverts = .init()) {
        self.name = name
        self.productID = productID
        self.transport = transport
        self.deviceIndex = deviceIndex
        self.kind = kind
        self.protocolVersion = protocolVersion
        self.features = features
        self.controls = controls
        self.thumbWheel = thumbWheel
        self.foundDiverted = foundDiverted
    }

    public func featureIndex(_ id: UInt16) -> UInt8? { features.first { $0.id == id }?.index }
    public var reprogIndex: UInt8? { featureIndex(HIDPPFeature.reprogControls) }
    public var thumbWheelIndex: UInt8? { featureIndex(HIDPPFeature.thumbWheel) }
    public var isMouse: Bool { kind.map { $0 == .mouse } ?? controls.contains(where: \.isMouseButton) }
    /// Whether MacPocket can do anything with the device beyond listing it.
    public var hasAssignableInput: Bool { !assignableControls.isEmpty || (isMouse && thumbWheel != nil) }
    /// Controls that can be given an action; none on a keyboard for now.
    public var assignableControls: [LogitechControl] { isMouse ? controls.filter(\.isAssignable) : [] }

    /// Reads a device's name, features and controls. Throws when the device does not speak HID++ 2.0 (or an empty
    /// receiver slot did not answer). `productName` is the HID product name, used when the device has no
    /// DeviceName feature.
    /// `wakeTimeout` is how long the first answer may take: a sleeping device wakes on the question.
    public static func read(_ device: HIDPPDevice, productName: String, productID: Int, transport: LogitechTransport,
                            wakeTimeout: TimeInterval? = nil) throws(HIDPPFailure) -> LogitechDeviceProfile {
        let version = try device.protocolVersion(timeout: wakeTimeout)
        guard version.major >= 2 else { throw .malformed }
        var features = [HIDPPFeature(id: HIDPPFeature.root, index: 0, version: 0)]
        if let setIndex = try device.featureIndex(of: HIDPPFeature.featureSet) {
            features = try device.features(featureSetIndex: setIndex)
        } else {
            for id in [HIDPPFeature.deviceName, HIDPPFeature.reprogControls, HIDPPFeature.thumbWheel,
                       HIDPPFeature.wirelessStatus] {
                if let index = try device.featureIndex(of: id) { features.append(HIDPPFeature(id: id, index: index, version: 0)) }
            }
        }
        var profile = LogitechDeviceProfile(name: productName, productID: productID, transport: transport,
                                            deviceIndex: device.deviceIndex, protocolVersion: "\(version.major).\(version.minor)",
                                            features: features, controls: [])
        if let nameIndex = profile.featureIndex(HIDPPFeature.deviceName) {
            if let name = try? device.name(deviceNameIndex: nameIndex), !name.isEmpty { profile.name = name }
            profile.kind = try? device.kind(deviceNameIndex: nameIndex)
        }
        if let reprog = profile.reprogIndex {
            profile.controls = try device.controls(reprogIndex: reprog)
            for control in profile.assignableControls where (try? device.isDiverted(control.cid, reprogIndex: reprog)) == true {
                profile.foundDiverted.controls.insert(control.cid)
            }
        }
        if let wheel = profile.thumbWheelIndex {
            profile.thumbWheel = try? device.thumbWheel(index: wheel)
            profile.foundDiverted.thumbWheel = (try? device.isThumbWheelDiverted(index: wheel)) == true
        }
        return profile
    }

    /// Plain-text device information for a support request.
    public var diagnosticText: String {
        func hex(_ value: Int, _ digits: Int) -> String { "0x" + String(value, radix: 16, uppercase: true).leftPadded(to: digits) }
        var lines = ["\(name)",
                     "Product ID: \(hex(productID, 4)), transport: \(transport.rawValue), device index: \(hex(Int(deviceIndex), 2)), "
                        + "kind: \(kind?.rawValue ?? "unknown")",
                     "HID++ \(protocolVersion)",
                     "Features:"]
        lines += features.map { "  [\($0.index)] \(hex(Int($0.id), 4)) \($0.name) v\($0.version)" }
        lines.append("Controls:")
        lines += controls.map { control in
            var traits: [String] = []
            if control.isMouseButton { traits.append("mouse") }
            if control.isReprogrammable { traits.append("reprogrammable") }
            if control.isDivertable { traits.append("divertable") }
            if control.isPersistentlyDivertable { traits.append("persist") }
            if control.isVirtual { traits.append("virtual") }
            if control.reportsRawXY { traits.append("rawXY") }
            if foundDiverted.controls.contains(control.cid) { traits.append("already diverted") }
            return "  \(hex(Int(control.cid), 4)) task \(hex(Int(control.taskID), 4)) flags \(hex(Int(control.flags), 2))/"
                + "\(hex(Int(control.extendedFlags), 2)) group \(control.group) — \(traits.joined(separator: ", "))"
        }
        if let thumbWheel {
            lines.append("Thumb wheel: \(thumbWheel.nativeResolution) native / \(thumbWheel.divertedResolution) diverted per turn, positive = "
                + (thumbWheel.positiveIsLeft ? "left" : "right") + (thumbWheel.reportsTap ? ", tap" : "")
                + (foundDiverted.thumbWheel ? ", already diverted" : ""))
        }
        return lines.joined(separator: "\n")
    }
}

private extension String {
    func leftPadded(to length: Int) -> String { String(repeating: "0", count: max(0, length - count)) + self }
}

/// Reports a device sends on its own.
public enum LogitechDeviceEvent: Equatable, Sendable {
    /// The diverted controls held down now (REPROG_CONTROLS_V4 event 0: up to four CIDs, zero-padded).
    case divertedButtons(Set<UInt16>)
    /// The diverted thumb wheel turned by `rotation` increments; `ended` closes the turn.
    case thumbWheel(rotation: Int, ended: Bool)
    /// The device (re)connected: diverts were lost and must be sent again. HID++ 2.0 devices say so through
    /// WirelessDeviceStatus; a receiver announces a slot's link with the HID++ 1.0 notification 0x41.
    case reconnected

    public static func parse(_ message: HIDPPMessage, profile: LogitechDeviceProfile) -> Self? {
        guard message.deviceIndex == profile.deviceIndex else { return nil }
        if message.deviceIndex != HIDPP.directDevice, message.featureIndex == HIDPP.receiverConnectionSubID {
            return message.showsDevicePresent ? .reconnected : nil
        }
        guard message.isEvent else { return nil }
        if let reprog = profile.reprogIndex, message.featureIndex == reprog, message.function == 0 {
            let pairs = stride(from: 0, to: min(8, message.parameters.count - 1), by: 2)
            return .divertedButtons(Set(pairs.map { UInt16(message.parameters[$0]) << 8 | UInt16(message.parameters[$0 + 1]) }
                .filter { $0 != 0 }))
        }
        if let wheel = profile.thumbWheelIndex, message.featureIndex == wheel, message.function == 0, message.parameters.count >= 5 {
            // [rotation hi, lo, time stamp hi, lo, status (0 at rest, 1 start, 2 turning, 3 stop)]
            let rotation = Int16(bitPattern: UInt16(message.parameters[0]) << 8 | UInt16(message.parameters[1]))
            return .thumbWheel(rotation: Int(rotation), ended: message.parameters[4] == 0 || message.parameters[4] == 3)
        }
        if let status = profile.featureIndex(HIDPPFeature.wirelessStatus), message.featureIndex == status, message.function == 0 {
            return .reconnected
        }
        return nil
    }
}

/// Turns the device's "held now" lists into presses and releases.
public struct LogitechPressTracker: Sendable {
    public private(set) var held: Set<UInt16> = []
    public init() {}

    public mutating func update(_ now: Set<UInt16>) -> (pressed: [UInt16], released: [UInt16]) {
        defer { held = now }
        return (now.subtracting(held).sorted(), held.subtracting(now).sorted())
    }

    /// Drops a control that is no longer diverted: its release will not be reported.
    public mutating func forget(_ cid: UInt16) { held.remove(cid) }
}

/// Turns diverted thumb wheel increments into the notches the wheel would have scrolled, so a touch of the wheel does
/// not count as a turn.
public struct LogitechThumbWheelTracker: Sendable {
    private var travelled = 0
    public init() {}

    /// The direction of a completed notch: true for left, nil while there is none.
    public mutating func turned(rotation: Int, ended: Bool, wheel: LogitechThumbWheel) -> Bool? {
        if rotation.signum() != 0, rotation.signum() == -travelled.signum() { travelled = 0 }
        travelled += rotation
        let positive = travelled > 0
        let complete = abs(travelled) >= wheel.incrementsPerNotch
        if complete { travelled %= wheel.incrementsPerNotch }
        if ended { travelled = 0 }
        return complete ? positive == wheel.positiveIsLeft : nil
    }
}

extension MouseButtonInput {
    /// Logitech controls take the raw values from here, plus their control ID. The ID names the same button on every
    /// model, so an assignment holds for the next mouse too. Stored: never change it.
    static let logitechBase = 0x10000

    public init?(logitechControl cid: UInt16) {
        guard cid != 0 else { return nil }
        self.init(rawValue: Self.logitechBase + Int(cid))
    }

    /// The HID++ control ID; nil for the buttons and wheel directions macOS reports itself.
    public var logitechControl: UInt16? {
        rawValue > Self.logitechBase ? UInt16(exactly: rawValue - Self.logitechBase) : nil
    }

    /// The side wheel direction a thumb wheel notch counts as: the same one its ordinary scroll events would, which macOS
    /// turns around when natural scrolling is on.
    public static func thumbWheel(left: Bool, naturalScrolling: Bool) -> Self? {
        Self(rawValue: left != naturalScrolling ? 100 : 101)
    }
}

/// Names of the assignable controls people meet on Logitech mice; the IDs are the same on every model.
public enum LogitechControlName {
    /// One control ID for each name, for the Settings search: it finds a button before a mouse that has it is connected.
    public static let named: [UInt16] = [0xBD, 0xCF, 0xC3, 0xC4, 0xED, 0x1A0]

    public static func title(for cid: UInt16) -> String { String(localized: titleResource(for: cid)) }

    /// The title before it is resolved, so a search can also find it in the other language.
    public static func titleResource(for cid: UInt16) -> LocalizedStringResource {
        switch cid {
        case 0xBD, 0xCE, 0xDB: "Geri tuşu"
        case 0xCF: "İleri tuşu"
        case 0xC3, 0xD0: "Hareket tuşu"
        case 0xC4: "Kaydırma modu tuşu"
        case 0xED, 0xFD: "DPI tuşu"
        case 0x1A0: "Dokunsal panel"
        default: "Tuş \("0x" + String(cid, radix: 16, uppercase: true))"
        }
    }
}
