import Foundation
import MacPocketCore
import os

/// What MacPocket diverted and has not given back, written before a device is told, so a MacPocket that was killed finds
/// its own diverts again and never takes another program's for its own. A record counts only until the Mac restarts:
/// device identifiers start over then, and the devices have forgotten their diverts.
///
/// A file rather than a preference: a preference written off the main thread waits for observers on the main thread,
/// which at quit is waiting for the devices.
final class LogitechDivertLedger: @unchecked Sendable {
    // Safe to share: `devices` is used only on the engine's queue; the rest never changes.
    private struct Record: Codable {
        var bootSession: String
        var devices: [String: LogitechDiverts]
    }

    private let file: URL?
    private let bootSession: String?
    private lazy var devices: [String: LogitechDiverts] = {
        guard let file, let bootSession, let data = try? Data(contentsOf: file), let record = try? JSONDecoder().decode(Record.self, from: data),
              record.bootSession == bootSession else { return [:] }
        return record.devices
    }()

    /// Without a file, or without the boot's identifier to tell an old record by, it lives in memory only.
    init(file: URL?, bootSession: String? = LogitechDivertLedger.currentBootSession()) {
        self.file = file
        self.bootSession = bootSession
    }

    func diverts(for device: String) -> LogitechDiverts { devices[device] ?? .init() }

    func set(_ diverts: LogitechDiverts, for device: String) {
        guard self.diverts(for: device) != diverts else { return }
        devices[device] = diverts == .init() ? nil : diverts
        guard let file, let bootSession else { return }
        do {
            if devices.isEmpty {
                try FileManager.default.removeItem(at: file)
            } else {
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try JSONEncoder().encode(Record(bootSession: bootSession, devices: devices)).write(to: file, options: .atomic)
            }
        } catch CocoaError.fileNoSuchFile {
            // Nothing to remove: writing it had failed before.
        } catch {
            // Only a crash would need the record; the buttons themselves work without it.
            Self.logger.error("Could not save the Logitech divert record: \(error.localizedDescription, privacy: .public)")
        }
    }

    private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "MacPocket", category: "Logitech")

    static func currentBootSession() -> String? {
        var buffer = [CChar](repeating: 0, count: 64)
        var size = buffer.count
        guard sysctlbyname("kern.bootsessionuuid", &buffer, &size, nil, 0) == 0 else { return nil }
        let session = String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        return session.isEmpty ? nil : session
    }
}
