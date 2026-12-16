import AppKit
import Combine
import MacPocketCore

/// The HID event behind a session event: which service sent it, and its own scroll values. Neither is public API;
/// the four functions are looked up at run time, and everything that uses them falls back to leaving events alone
/// when one is missing (ADR 0023).
final class HIDEventAccess: @unchecked Sendable {
    // Safe to share: every stored property is set once in `init` and only read afterwards.
    static let shared = HIDEventAccess()

    private typealias CopyHIDEvent = @convention(c) (UnsafeMutableRawPointer) -> UnsafeMutableRawPointer?
    private typealias SenderID = @convention(c) (UnsafeMutableRawPointer) -> UInt64
    private typealias GetFloat = @convention(c) (UnsafeMutableRawPointer, UInt32) -> Double
    private typealias SetFloat = @convention(c) (UnsafeMutableRawPointer, UInt32, Double) -> Void
    /// `kIOHIDEventTypeScroll` is 6; a field is its type shifted left by 16 plus the axis.
    private static let scrollX: UInt32 = 6 << 16, scrollY: UInt32 = 6 << 16 | 1

    private let copyHIDEvent: CopyHIDEvent?
    private let senderID: SenderID?
    private let getFloat: GetFloat?
    private let setFloat: SetFloat?

    init() {
        let graphics = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_NOW)
        let iokit = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW)
        func symbol<T>(_ handle: UnsafeMutableRawPointer?, _ name: String, as type: T.Type) -> T? {
            guard let handle, let pointer = dlsym(handle, name) else { return nil }
            return unsafeBitCast(pointer, to: type)
        }
        copyHIDEvent = symbol(graphics, "CGEventCopyIOHIDEvent", as: CopyHIDEvent.self)
        senderID = symbol(iokit, "IOHIDEventGetSenderID", as: SenderID.self)
        getFloat = symbol(iokit, "IOHIDEventGetFloatValue", as: GetFloat.self)
        setFloat = symbol(iokit, "IOHIDEventSetFloatValue", as: SetFloat.self)
    }

    /// Whether the sending service can be read on this system.
    var readsSender: Bool { copyHIDEvent != nil && senderID != nil }

    /// The registry ID of the HID service that sent `event`; 0 when no HID event is behind it (an app posted it);
    /// nil when it cannot be read.
    func sender(of event: CGEvent) -> UInt64? {
        guard let copyHIDEvent, let senderID else { return nil }
        guard let hidEvent = copyHIDEvent(Unmanaged.passUnretained(event).toOpaque()) else { return 0 }
        defer { Unmanaged<AnyObject>.fromOpaque(hidEvent).release() }
        return senderID(hidEvent)
    }

    /// Negates the HID event's own scroll values: WebKit reads them, not only the session fields, to scroll a page
    /// and to carry its glide on.
    func negateScroll(of event: CGEvent, vertical: Bool = true, horizontal: Bool = true) {
        guard let copyHIDEvent, let getFloat, let setFloat,
              let hidEvent = copyHIDEvent(Unmanaged.passUnretained(event).toOpaque()) else { return }
        defer { Unmanaged<AnyObject>.fromOpaque(hidEvent).release() }
        for (field, turned) in [(Self.scrollX, horizontal), (Self.scrollY, vertical)] where turned {
            setFloat(hidEvent, field, -getFloat(hidEvent, field))
        }
    }
}

/// Which connected pointing devices are trackpads and which are mice, keyed by the registry ID a HID event names
/// as its sender. Kept current by the main actor from `PointerDeviceMonitor`; read on event tap threads, so a
/// lookup never touches IOKit.
final class PointerSenderDirectory: @unchecked Sendable {
    // Safe to share: `kinds` is only touched under `lock`.
    static let shared = PointerSenderDirectory()

    private let lock = NSLock()
    private var kinds: [UInt64: PointerDevice.Kind] = [:]
    private let access: HIDEventAccess

    init(access: HIDEventAccess = .shared) { self.access = access }

    func update(_ devices: [PointerDevice]) {
        let next = Dictionary(devices.map { ($0.id, $0.kind) }, uniquingKeysWith: { first, _ in first })
        lock.lock()
        kinds = next
        lock.unlock()
    }

    var readsOrigin: Bool { access.readsSender }

    func origin(of event: CGEvent) -> PointerEventOrigin {
        guard let sender = access.sender(of: event) else { return .unreadable }
        guard sender != 0 else { return .posted }
        lock.lock()
        let kind = kinds[sender]
        lock.unlock()
        switch kind {
        case .trackpad: return .trackpad
        case .mouse: return .mouse
        case nil: return .unknownDevice
        }
    }
}

/// Keeps `PointerSenderDirectory.shared` current while at least one owner needs it.
@MainActor enum PointerSenderTracking {
    private static var owners: Set<ObjectIdentifier> = []
    private static var subscription: AnyCancellable?

    static func retain(_ owner: AnyObject, monitor: PointerDeviceMonitor = .shared) {
        guard owners.insert(ObjectIdentifier(owner)).inserted, owners.count == 1 else { return }
        monitor.retain(Self.token)
        subscription = monitor.$devices.sink { PointerSenderDirectory.shared.update($0) }
    }

    static func release(_ owner: AnyObject, monitor: PointerDeviceMonitor = .shared) {
        guard owners.remove(ObjectIdentifier(owner)) != nil, owners.isEmpty else { return }
        subscription = nil
        monitor.release(Self.token)
    }

    /// The monitor keys its owners by object identity.
    private static let token = Token()
    private final class Token {}
}
