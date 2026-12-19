@preconcurrency import ApplicationServices
import CoreGraphics
import Foundation

/// The attributes a catalog scan shows for one window, read in a single Accessibility round trip.
/// A failed attribute arrives as an error value in its slot and reads as missing, as a failed single read did.
struct WindowAXAttributes {
    static let names = [kAXRoleAttribute, kAXSubroleAttribute, kAXPositionAttribute, kAXSizeAttribute,
                        kAXCloseButtonAttribute, kAXTitleAttribute, kAXMinimizedAttribute, "AXFullScreen"]
    let role: String?
    let subrole: String?
    let frame: CGRect?
    let closeButton: AXUIElement?
    let title: String?
    let minimized: Bool
    let fullScreen: Bool

    static func read(_ window: AXUIElement) -> WindowAXAttributes {
        var values: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(window, names as CFArray, [], &values) == .success else { return .init(values: nil) }
        return .init(values: values as [CFTypeRef]?)
    }

    /// `values` holds one entry per name, in order; nil or a short array leaves every attribute missing.
    init(values: [CFTypeRef]?) {
        let slots: [CFTypeRef?] = values?.count == Self.names.count ? values! : Array(repeating: nil, count: Self.names.count)
        role = slots[0] as? String
        subrole = slots[1] as? String
        frame = Self.frame(position: slots[2], size: slots[3])
        closeButton = slots[4].flatMap { CFGetTypeID($0) == AXUIElementGetTypeID() ? unsafeDowncast($0, to: AXUIElement.self) : nil }
        title = slots[5] as? String
        minimized = (slots[6] as? NSNumber)?.boolValue ?? false
        fullScreen = (slots[7] as? NSNumber)?.boolValue ?? false
    }

    static func frame(position: CFTypeRef?, size: CFTypeRef?) -> CGRect? {
        guard let position, let size, CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero, extent = CGSize.zero
        guard AXValueGetValue(unsafeDowncast(position, to: AXValue.self), .cgPoint, &point),
              AXValueGetValue(unsafeDowncast(size, to: AXValue.self), .cgSize, &extent) else { return nil }
        return CGRect(origin: point, size: extent)
    }
}
