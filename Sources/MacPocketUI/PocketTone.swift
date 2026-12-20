/// Semantic tones shared by badges, banners and metric colors. The colors and symbols live with the app's theme
/// (`PocketDesign.swift`), so a feature module can name a tone without the design system.
package enum PocketTone: Sendable {
    case neutral, accent, success, warning, critical
}
