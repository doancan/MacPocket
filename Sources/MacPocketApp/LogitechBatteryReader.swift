import Foundation
import IOKit.hid
import MacPocketCore
import Synchronization

/// Reads the battery of Logitech Bluetooth mice and keyboards over HID++ 2.0. Opening a mouse or keyboard
/// needs Input Monitoring; without it `read()` reports `.notPermitted`. Runs on its own thread with its own
/// run loop, given up on after `deadline`.
enum LogitechBatteryReader {
    enum Outcome: Sendable {
        /// Every device found, with nil for one that did not answer in time.
        case readings([LogitechProbe])
        case notPermitted
        case none
        /// The read did not finish in time (a device stopped answering mid-write) or an earlier one is still stuck.
        case unavailable
    }

    /// Writing a report has no timeout of its own, so the whole read gets one; replies alone take at most a few
    /// seconds.
    static let deadline: TimeInterval = 8
    /// True while a read thread runs, so a stuck one is not joined by another on every refresh.
    private static let reading = Mutex(false)

    static var accessGranted: Bool { IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted }

    /// Shows macOS's Input Monitoring prompt (or opens the settings once it was denied).
    static func requestAccess() { _ = IOHIDRequestAccess(kIOHIDRequestTypeListenEvent) }

    static func read() async -> Outcome {
        guard reading.withLock({ busy in
            guard !busy else { return false }
            busy = true
            return true
        }) else { return .unavailable }
        return await ThreadDeadline.run(seconds: deadline, name: "MacPocket Logitech battery") {
            defer { reading.withLock { $0 = false } }
            return readOnThisThread()
        } ?? .unavailable
    }

    private final class Replies {
        var reports: [[UInt8]] = []
    }

    private static func readOnThisThread() -> Outcome {
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatching(manager, [kIOHIDVendorIDKey: 0x046D] as CFDictionary)
        guard let devices = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice>, !devices.isEmpty else { return .none }
        // Only Bluetooth devices with the HID++ collection; receivers (Unifying/Bolt) address devices by slot
        // instead.
        let candidates = devices.filter { device in
            let transport = (IOHIDDeviceGetProperty(device, kIOHIDTransportKey as CFString) as? String ?? "").lowercased()
            let pairs = IOHIDDeviceGetProperty(device, kIOHIDDeviceUsagePairsKey as CFString) as? [[String: Int]] ?? []
            return transport.contains("bluetooth") && pairs.contains { $0[kIOHIDDeviceUsagePageKey] == 0xFF43 }
        }
        guard !candidates.isEmpty else { return .none }
        guard accessGranted else { return .notPermitted }
        // Each device once (two mice of the same model are two devices), in a stable order.
        let ordered = candidates.sorted { locationID(of: $0) < locationID(of: $1) }
        return .readings(ordered.map { device in
            let name = IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String ?? "Logitech"
            let usage = IOHIDDeviceGetProperty(device, kIOHIDPrimaryUsageKey as CFString) as? Int
            return (name, usage == 6 ? .keyboard : .mouse, battery(of: device))
        })
    }

    private static func locationID(of device: IOHIDDevice) -> Int {
        IOHIDDeviceGetProperty(device, kIOHIDLocationIDKey as CFString) as? Int ?? 0
    }

    private static func battery(of device: IOHIDDevice) -> HIDPPBattery.Reading? {
        guard IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone)) == kIOReturnSuccess else { return nil }
        defer { IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone)) }
        let replies = Replies()
        let context = Unmanaged.passRetained(replies)
        defer { context.release() }
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 64)
        defer { buffer.deallocate() }
        let callback: IOHIDReportCallback = { context, _, _, _, reportID, report, length in
            guard let context, reportID == 0x11 || reportID == 0x10 else { return }
            Unmanaged<Replies>.fromOpaque(context).takeUnretainedValue().reports.append(Array(UnsafeBufferPointer(start: report, count: length)))
        }
        guard let runLoop = CFRunLoopGetCurrent() else { return nil }
        IOHIDDeviceRegisterInputReportCallback(device, buffer, 64, callback, context.toOpaque())
        IOHIDDeviceScheduleWithRunLoop(device, runLoop, CFRunLoopMode.defaultMode.rawValue)
        defer {
            IOHIDDeviceRegisterInputReportCallback(device, buffer, 64, nil, nil)
            IOHIDDeviceUnscheduleFromRunLoop(device, runLoop, CFRunLoopMode.defaultMode.rawValue)
        }

        /// Sends a request and waits up to `timeout` for a reply `match` accepts; a refusal ends the wait at once.
        func ask<T>(_ request: [UInt8], timeout: TimeInterval = 0.6, match: ([UInt8]) -> HIDPPBattery.Answer<T>?) -> T? {
            replies.reports.removeAll()
            var packet = request
            guard IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, CFIndex(packet[0]), &packet, packet.count) == kIOReturnSuccess else { return nil }
            let deadline = Date().addingTimeInterval(timeout)
            while Date() < deadline {
                CFRunLoopRunInMode(.defaultMode, 0.05, true)
                switch replies.reports.lazy.compactMap(match).first {
                case .value(let found): return found
                case .refused: return nil
                case nil: continue
                }
            }
            return nil
        }

        for feature in HIDPPBattery.Feature.allCases {
            guard let index = ask(HIDPPBattery.featureRequest(feature), match: { HIDPPBattery.featureAnswer(from: $0) }) else { continue }
            if let reading = ask(HIDPPBattery.levelRequest(feature, index: index),
                                 match: { HIDPPBattery.levelAnswer(from: $0, feature: feature, index: index) }) {
                return reading
            }
        }
        return nil
    }
}
