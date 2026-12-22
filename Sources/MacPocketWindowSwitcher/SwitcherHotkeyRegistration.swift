import AppKit
@preconcurrency import Carbon
import MacPocketCore

@MainActor package protocol SwitcherNativeKeyOwning: AnyObject {
    var isActive: Bool { get }
    var isRunning: Bool { get }
    func pulse() -> Bool
    /// Waits for the guardian's acknowledgement on the calling thread, bounded; used when the module stops or quits.
    @discardableResult func stop() -> Bool
    /// The same stop with the wait on a background thread, for the switches that happen while MacPocket runs.
    func stopInBackground() async -> Bool
}

extension SwitcherNativeKeyLease: SwitcherNativeKeyOwning {}

/// The OS boundary is injectable so registration rollback can be exercised without taking keys
/// from another application. The controller retains the production registration policy.
@MainActor package struct SwitcherHotkeyRegistration {
    package var register: (UInt16,UInt32,EventHotKeyID) -> (status: OSStatus,reference: EventHotKeyRef?)
    package var unregister: (EventHotKeyRef) -> Void
    /// Starts a guardian. The real one waits for the helper off the main thread; the registrar runs one at a time.
    package var acquireNative: @MainActor () async throws -> any SwitcherNativeKeyOwning

    package static var system: Self {
        .init(register: { key,flags,id in
            var reference: EventHotKeyRef?
            let status = RegisterEventHotKey(UInt32(key),flags,id,GetEventDispatcherTarget(),0,&reference)
            return (status,reference)
        },unregister: { _ = UnregisterEventHotKey($0) },acquireNative: {
            guard let executable = Bundle.main.executableURL else { throw SwitcherNativeKeyError.unavailable }
            return try await SwitcherNativeKeyLease.acquire(executable: executable)
        })
    }
}
