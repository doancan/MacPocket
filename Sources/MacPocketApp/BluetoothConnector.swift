import Foundation
import IOBluetooth
import MacPocketCore

/// Connects and disconnects a paired Bluetooth accessory with IOBluetooth. The first use shows macOS's Bluetooth
/// permission prompt, which is why nothing here runs until the person clicks Connect or Disconnect.
enum BluetoothConnector {
    enum Failure: Error, Equatable {
        /// The address is not a paired device any more (unpaired in System Settings meanwhile).
        case notPaired
        /// MacPocket may not use Bluetooth (permission denied in Privacy & Security).
        case notPermitted
        /// The accessory did not answer: out of range, switched off or connected to another device.
        case failed(IOReturn)
        /// IOBluetooth did not answer within `answerLimit`.
        case timedOut
    }

    /// IOBluetooth normally gives up after a few seconds; this bounds the wait if it never answers.
    static let answerLimit: Duration = .seconds(15)

    /// `setConnected` without blocking the caller for longer than `limit`.
    static func setConnected(_ connected: Bool, address: String, limit: Duration = answerLimit,
                             operation: @escaping @Sendable (Bool, String) -> Result<Void, Failure> = { setConnected($0, address: $1) })
        async -> Result<Void, Failure> {
        await BoundedWait.run(limit: limit) { operation(connected, address) } ?? .failure(.timedOut)
    }

    /// Blocks until the accessory answers or IOBluetooth gives up (a few seconds), so callers run it off the main
    /// actor.
    nonisolated static func setConnected(_ connected: Bool, address: String) -> Result<Void, Failure> {
        // IOBluetooth expects dashes between the bytes.
        guard let device = IOBluetoothDevice(addressString: address.replacingOccurrences(of: ":", with: "-")), device.isPaired() else {
            return .failure(.notPaired)
        }
        if device.isConnected() == connected { return .success(()) }
        let status = connected ? device.openConnection() : device.closeConnection()
        switch status {
        case kIOReturnSuccess: return .success(())
        case kIOReturnNotPermitted, kIOReturnNotPrivileged: return .failure(.notPermitted)
        default: return .failure(.failed(status))
        }
    }
}
