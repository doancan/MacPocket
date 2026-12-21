import AppKit
import SwiftUI

private struct PocketScaledFont: ViewModifier {
    @ScaledMetric private var size: CGFloat
    let weight: Font.Weight
    let design: Font.Design

    init(size: CGFloat, weight: Font.Weight, design: Font.Design, relativeTo style: Font.TextStyle) {
        _size = ScaledMetric(wrappedValue: size, relativeTo: style)
        self.weight = weight
        self.design = design
    }

    func body(content: Content) -> some View {
        content.font(.system(size: size, weight: weight, design: design))
    }
}

extension View {
    /// A system font at a size no text style has (a 9 pt strip label, a 58 pt reading). It keeps `size` at the
    /// default text size and scales with `style` when the person changes it. Prefer a text style
    /// (`.font(.callout)`) whenever one matches the size.
    package func pocketScaledFont(size: CGFloat, weight: Font.Weight = .regular, design: Font.Design = .default,
                          relativeTo style: Font.TextStyle) -> some View {
        modifier(PocketScaledFont(size: size, weight: weight, design: design, relativeTo: style))
    }
}

// MARK: - Surfaces

private struct PocketCardModifier: ViewModifier {
    var padding: CGFloat
    var radius: CGFloat
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .padding(padding)
            // The shadow belongs to the background shape only: shadowing the whole card made every
            // text run and icon cast a shadow and forced an offscreen render pass per card.
            .background {
                shape.fill(PocketTheme.panel.shadow(.drop(color: .black.opacity(colorScheme == .dark ? 0.25 : 0.06),
                                                          radius: colorScheme == .dark ? 6 : 10, y: colorScheme == .dark ? 2 : 3)))
            }
            .overlay {
                // Dark mode: a faint top highlight reads as elevation; light mode relies on the shadow.
                shape.strokeBorder(LinearGradient(colors: colorScheme == .dark ? [.white.opacity(0.10), .white.opacity(0.04)]
                                                                               : [.black.opacity(0.06), .black.opacity(0.05)],
                                                  startPoint: .top, endPoint: .bottom), lineWidth: 0.75)
            }
    }
}

extension View {
    /// The standard grouped surface: control background, hairline border, continuous corners.
    package func pocketCard(padding: CGFloat = PocketSpacing.l, radius: CGFloat = PocketRadius.large) -> some View {
        modifier(PocketCardModifier(padding: padding, radius: radius))
    }

    /// Standard detail-page frame: fills the split view column and pins content to the top leading edge.
    package func pocketPage() -> some View {
        padding(PocketSpacing.page)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

extension View {
    /// A grouped settings form inside a page: macOS keeps such forms at a readable width, so it is pinned to
    /// the page's leading edge, under the heading, instead of floating in the middle of a wide window.
    package func pocketFormPage() -> some View {
        formStyle(.grouped)
            .contentMargins(.horizontal, 0)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension View {
    /// The app's one switch: the small, Settings-sized switch on every page, card and row, so on/off controls
    /// never mix sizes side by side.
    package func pocketSwitch() -> some View { toggleStyle(.switch).controlSize(.small) }

    /// A settings row in a card: the label (title and any detail) on the leading side, the switch on the
    /// trailing edge, as in System Settings. Use `pocketSwitch()` for a switch that sits inline next to other
    /// controls.
    package func pocketSwitchRow() -> some View { toggleStyle(PocketSwitchRowStyle()) }
}

private struct PocketSwitchRowStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View { PocketSwitchRow(configuration: configuration) }
}

private struct PocketSwitchRow: View {
    let configuration: ToggleStyleConfiguration
    /// Honours `labelsHidden()` like the built-in styles: a row that draws its own label shows only the
    /// switch.
    @Environment(\.labelsVisibility) private var labelsVisibility

    var body: some View {
        // Only the switch is small; the label keeps the row's text size.
        let toggle = Toggle(configuration).toggleStyle(.switch).controlSize(.small).labelsHidden()
        if labelsVisibility == .hidden {
            toggle
        } else {
            HStack(alignment: .center, spacing: PocketSpacing.m) {
                // VoiceOver reads the label once, from the switch itself.
                configuration.label.accessibilityHidden(true)
                Spacer(minLength: PocketSpacing.m)
                toggle
            }
        }
    }
}

extension View {
    /// The system keyboard focus ring around a custom text-field surface. A `.plain` text field draws no ring
    /// of its own, so without this a focused field looked the same as an idle one.
    package func pocketFocusRing<S: InsettableShape>(_ isFocused: Bool, in shape: S) -> some View {
        overlay {
            shape.strokeBorder(Color(nsColor: .keyboardFocusIndicatorColor), lineWidth: 3)
                .padding(-3)
                .opacity(isFocused ? 1 : 0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

// MARK: - Equal-height grid

/// Adaptive grid whose cells in one row share the tallest cell's height (LazyVGrid sizes each cell on its
/// own). Cells that declare `.frame(maxHeight: .infinity)` fill the row; use for short, non-lazy card lists.
/// Places items left to right and wraps to a new line when the width runs out, keeping every item at its
/// ideal size (chips and tags never squeeze their text).
package struct PocketFlowLayout: Layout {
    package var spacing: CGFloat = PocketSpacing.xs
    package var lineSpacing: CGFloat = PocketSpacing.xs

    package init(spacing: CGFloat = PocketSpacing.xs, lineSpacing: CGFloat = PocketSpacing.xs) {
        self.spacing = spacing
        self.lineSpacing = lineSpacing
    }

    package func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(width: proposal.width ?? .infinity, subviews: subviews).size
    }

    package func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = arrange(width: bounds.width, subviews: subviews)
        for (index, origin) in result.origins.enumerated() {
            subviews[index].place(at: CGPoint(x: bounds.minX + origin.x, y: bounds.minY + origin.y), proposal: .unspecified)
        }
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> (size: CGSize, origins: [CGPoint]) {
        var origins: [CGPoint] = [], x: CGFloat = 0, y: CGFloat = 0, lineHeight: CGFloat = 0, widest: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { x = 0; y += lineHeight + lineSpacing; lineHeight = 0 }
            origins.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            widest = max(widest, x - spacing)
            lineHeight = max(lineHeight, size.height)
        }
        return (CGSize(width: widest, height: y + lineHeight), origins)
    }
}

package struct PocketEqualHeightGrid: Layout {
    package var minimumWidth: CGFloat
    package var spacing: CGFloat = PocketSpacing.m

    package init(minimumWidth: CGFloat, spacing: CGFloat = PocketSpacing.m) {
        self.minimumWidth = minimumWidth
        self.spacing = spacing
    }

    package func columnCount(for width: CGFloat) -> Int {
        let columns = ((width + spacing) / (minimumWidth + spacing)).rounded(.down)
        // An unbounded proposal (a parent measuring the largest size) has no column count of its own.
        guard columns.isFinite else { return 1 }
        return max(1, Int(columns))
    }

    private func rowHeights(subviews: Subviews, columns: Int, columnWidth: CGFloat) -> [CGFloat] {
        var heights: [CGFloat] = []
        for start in stride(from: 0, to: subviews.count, by: columns) {
            let row = subviews[start ..< min(start + columns, subviews.count)]
            heights.append(row.map { $0.sizeThatFits(ProposedViewSize(width: columnWidth, height: nil)).height }.max() ?? 0)
        }
        return heights
    }

    package func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let proposed = proposal.width ?? minimumWidth
        let width = proposed.isFinite ? proposed : minimumWidth
        let columns = columnCount(for: width)
        let columnWidth = (width - spacing * CGFloat(columns - 1)) / CGFloat(columns)
        let heights = rowHeights(subviews: subviews, columns: columns, columnWidth: columnWidth)
        let total = heights.reduce(0, +) + spacing * CGFloat(max(0, heights.count - 1))
        return CGSize(width: width, height: total)
    }

    package func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let columns = columnCount(for: bounds.width)
        let columnWidth = (bounds.width - spacing * CGFloat(columns - 1)) / CGFloat(columns)
        let heights = rowHeights(subviews: subviews, columns: columns, columnWidth: columnWidth)
        var y = bounds.minY
        for (rowIndex, start) in stride(from: 0, to: subviews.count, by: columns).enumerated() {
            for offset in 0 ..< min(columns, subviews.count - start) {
                subviews[start + offset].place(at: CGPoint(x: bounds.minX + CGFloat(offset) * (columnWidth + spacing), y: y),
                                               anchor: .topLeading,
                                               proposal: ProposedViewSize(width: columnWidth, height: heights[rowIndex]))
            }
            y += heights[rowIndex] + spacing
        }
    }
}

/// Ambient page background: the canvas with a soft wash of the module color at the top.
package struct PocketBackdrop: View {
    package let tint: Color
    @Environment(\.colorScheme) private var colorScheme

    package init(tint: Color) { self.tint = tint }

    package var body: some View {
        let strength = colorScheme == .dark ? 0.22 : 0.14
        ZStack {
            PocketTheme.background
            RadialGradient(colors: [tint.opacity(strength), .clear], center: .topLeading, startRadius: 0, endRadius: 720)
            RadialGradient(colors: [PocketTheme.brandSecondary.opacity(strength * 0.45), .clear],
                           center: .topTrailing, startRadius: 0, endRadius: 560)
        }
        // Three full-window gradient layers flattened into one texture (~20 MB each on a 5K display).
        .drawingGroup()
        .modifier(PocketBackgroundExtension())
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

/// Mirrors the module wash under the floating glass sidebar so the window reads as one surface.
private struct PocketBackgroundExtension: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        content.backgroundExtensionEffect()
    }
}

// Note: never apply `.clipShape` to a container holding a Table/List/NSScrollView. It forces the whole
// scrolled content into an offscreen mask (measured: +230 MB GPU memory on the Applications table).
// Use a stroked overlay for the rounded frame instead.
