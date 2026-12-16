import AppKit
import Observation
import SwiftUI

/// Ayarlar › Görünüm › Liquid Glass: whether MacPocket's own controls use Liquid Glass.
///
/// System chrome (sidebar, toolbar, sheets, menus) is always glass on macOS 26 and later and isn't affected. This
/// governs the custom glass the app draws itself; tab lenses, search fields, glass buttons, floating panels
/// and HUDs. Off, those get an opaque fill in the same shape. Reduce Transparency needs no special case: the
/// system frosts glass itself.
public enum LiquidGlass {
    public static let preferenceKey = "MacPocket.liquidGlass"
    public static let enabledByDefault = true

    /// Corner radius of floating glass panels and HUDs (Clipboard, Quick Connect, confirmations, the
    /// screenshot mode bar and editor rail). One value so every floating surface reads as one family.
    public static let panelRadius: CGFloat = 22
    /// Corner radius of compact floating glass cards (the AI usage strip, the screenshot thumbnail).
    public static let compactRadius: CGFloat = 16

    public static func isEnabled(in defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: preferenceKey) as? Bool ?? enabledByDefault
    }

    /// The setting as one observable value shared by every view in every window.
    ///
    /// Floating panels and HUDs are separate `NSHostingView`s that don't inherit the main window's environment,
    /// so the value is global rather than injected. One notification observer serves the whole app instead of
    /// an `@AppStorage` subscription per glass view and glass button; views that read `isEnabled` in `body`
    /// re-render only when the value flips.
    @MainActor @Observable
    public final class Preference {
        public static let shared = Preference()

        public private(set) var isEnabled: Bool

        @ObservationIgnored private let defaults: UserDefaults
        @ObservationIgnored nonisolated(unsafe) private var observer: (any NSObjectProtocol)?

        init(defaults: UserDefaults = .standard) {
            self.defaults = defaults
            isEnabled = LiquidGlass.isEnabled(in: defaults)
            // The key contains a dot, so key-value observing would read it as a key path; the change
            // notification covers every in-process write (the Settings toggle is an @AppStorage).
            observer = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: defaults,
                                                              queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
        }

        deinit {
            if let observer { NotificationCenter.default.removeObserver(observer) }
        }

        /// Re-reads the preference; assigns only on a change, so unrelated defaults writes invalidate nothing.
        func refresh() {
            let value = LiquidGlass.isEnabled(in: defaults)
            if value != isEnabled { isEnabled = value }
        }
    }
}

public extension EnvironmentValues {
    /// True inside a glass surface: an `adaptiveGlass` view, or a system glass container marked with
    /// `onGlassSurface()` (a popover). Adaptive glass and the adaptive glass button styles then draw fills and
    /// bordered buttons instead, because glass can't sit on glass (HIG, Materials).
    @Entry var isOnGlassSurface = false
}

public extension View {
    /// Secondary text that stays legible on glass: `.primary` on a glass surface, where `.secondary` measures as
    /// low as 2.3 : 1, and `.secondary` on the opaque fallback when Liquid Glass is off. Carry the hierarchy
    /// with size and weight.
    func glassLegibleSecondary() -> some View {
        modifier(GlassLegibleSecondary())
    }

    /// Marks content that sits on system glass (a popover, for example), so adaptive glass inside it uses
    /// fills instead of a second layer of glass.
    func onGlassSurface() -> some View {
        environment(\.isOnGlassSurface, true)
    }
}

private struct GlassLegibleSecondary: ViewModifier {
    @Environment(\.isOnGlassSurface) private var onGlass

    func body(content: Content) -> some View {
        content.foregroundStyle(onGlass ? HierarchicalShapeStyle.primary : .secondary)
    }
}

/// Custom glass that follows the Liquid Glass setting. On a glass surface it is a quiet fill instead.
private struct AdaptiveGlass<S: Shape, Fallback: ShapeStyle>: ViewModifier {
    @Environment(\.isOnGlassSurface) private var onGlass
    let glass: Glass
    let shape: S
    let fallback: Fallback

    func body(content: Content) -> some View {
        if onGlass {
            content.background(Color(nsColor: .quaternarySystemFill), in: shape)
        } else if LiquidGlass.Preference.shared.isEnabled {
            content
                .glassEffect(glass, in: shape)
                .environment(\.isOnGlassSurface, true)
        } else {
            content
                .background(fallback, in: shape)
                .overlay { shape.stroke(Color(nsColor: .separatorColor), lineWidth: 0.5) }
        }
    }
}

public extension View {
    /// `glassEffect(_:in:)` when Liquid Glass is on; otherwise the control background colour in the same
    /// shape.
    func adaptiveGlass<S: Shape>(_ glass: Glass = .regular, in shape: S) -> some View {
        modifier(AdaptiveGlass(glass: glass, shape: shape, fallback: Color(nsColor: .controlBackgroundColor)))
    }

    /// `glassEffect(_:in:)` when Liquid Glass is on; otherwise `fallback` in the same shape.
    func adaptiveGlass<S: Shape, F: ShapeStyle>(_ glass: Glass = .regular, in shape: S, fallback: F) -> some View {
        modifier(AdaptiveGlass(glass: glass, shape: shape, fallback: fallback))
    }
}

/// The system glass button styles when Liquid Glass is on (`.glassProminent` for the primary action, `.glass`
/// otherwise), and the bordered styles when it's off or the button sits on a glass surface.
///
/// Secondary buttons drop the inherited tint: the app tints its whole window with the brand colour for
/// toggles, progress and links, and a tint turns `.glass` into a filled, prominent-looking button; every
/// action would then look primary. A tint belongs to the one primary action (HIG), which keeps it.
public struct AdaptiveGlassButtonStyle: PrimitiveButtonStyle {
    let prominent: Bool

    public func makeBody(configuration: Configuration) -> some View {
        AdaptiveGlassButton(configuration: configuration, prominent: prominent)
    }
}

/// A view of its own so the preference is read in a `body`, where observation tracks it.
private struct AdaptiveGlassButton: View {
    let configuration: PrimitiveButtonStyleConfiguration
    let prominent: Bool
    @Environment(\.isOnGlassSurface) private var onGlass

    var body: some View {
        switch (LiquidGlass.Preference.shared.isEnabled && !onGlass, prominent) {
        case (true, true): Button(configuration).buttonStyle(.glassProminent)
        case (true, false): Button(configuration).buttonStyle(.glass).tint(nil)
        case (false, true): Button(configuration).buttonStyle(.borderedProminent)
        case (false, false): Button(configuration).buttonStyle(.bordered).tint(nil)
        }
    }
}

public extension PrimitiveButtonStyle where Self == AdaptiveGlassButtonStyle {
    static var adaptiveGlass: AdaptiveGlassButtonStyle { AdaptiveGlassButtonStyle(prominent: false) }
    static var adaptiveGlassProminent: AdaptiveGlassButtonStyle { AdaptiveGlassButtonStyle(prominent: true) }
}
