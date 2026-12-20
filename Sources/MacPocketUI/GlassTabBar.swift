import AppKit
import SwiftUI
import MacPocketShared

/// One tab of a `GlassTabBar`.
package struct GlassTab<ID: Hashable>: Identifiable {
    package let id: ID
    package let title: Text
    package var symbol: String?
    /// nil: the page's module color (`pocketTint`).
    package var tint: Color?

    package init(id: ID, title: LocalizedStringKey, symbol: String? = nil, tint: Color? = nil) {
        self.id = id
        self.title = Text(title)
        self.symbol = symbol
        self.tint = tint
    }

    package init(id: ID, text: Text, symbol: String? = nil, tint: Color? = nil) {
        self.id = id
        title = text
        self.symbol = symbol
        self.tint = tint
    }

    /// Already-localized or user data text, shown verbatim.
    @_disfavoredOverload
    package init<S: StringProtocol>(id: ID, title: S, symbol: String? = nil, tint: Color? = nil) {
        self.id = id
        self.title = Text(title)
        self.symbol = symbol
        self.tint = tint
    }
}

/// Segmented tab bar with a Liquid Glass selection lens.
///
/// - Click a tab, or press and drag: the lens lifts and grows, follows the pointer continuously, stretches
///   with the drag speed like a liquid drop, switches the selection (with a trackpad tick) as it crosses a
///   tab's midpoint, and on release springs onto the selected tab.
/// - The lens is the bar's only glass: regular glass, tinted with the selected tab's colour at rest (the tint
///   marks the selection) and untinted while held. It isn't hit-tested, so it isn't `.interactive()`; the lift
///   and stretch are its press feedback.
/// - Reduce Motion: no lens travel or scaling; the selection moves with a short, unbouncy animation.
/// - Reduce Transparency: the system frosts the glass lens; the translucent track becomes opaque.
/// - Liquid Glass off in Settings, or the bar on a glass surface (a popover or glass panel): an opaque lens and
///   track, so glass never sits on glass.
/// - Each tab is a real button (keyboard focus, VoiceOver "selected" trait); arrow keys and ⌘1… are
///   handled by the owner through `GlassTabKeyboardShortcuts`.
package struct GlassTabBar<ID: Hashable>: View {
    let tabs: [GlassTab<ID>]
    @Binding var selection: ID
    /// What VoiceOver calls the group ("Görünüm, sekme grubu"). Required, so no bar is announced with a wrong name.
    let label: Text
    /// false: clear, untinted glass lens and monochrome labels, like the system segmented control.
    var tinted = true

    package init(tabs: [GlassTab<ID>], selection: Binding<ID>, label: LocalizedStringKey, tinted: Bool = true) {
        self.init(tabs: tabs, selection: selection, label: Text(label), tinted: tinted)
    }

    package init(tabs: [GlassTab<ID>], selection: Binding<ID>, label: Text, tinted: Bool = true) {
        self.tabs = tabs
        _selection = selection
        self.label = label
        self.tinted = tinted
    }

    @State private var trackWidth: CGFloat = 0
    /// Pointer x while pressing; nil when idle.
    @State private var dragX: CGFloat?
    /// 0…maxStretch, from the horizontal drag speed; widens and flattens the held lens.
    @State private var stretch: CGFloat = 0

    private static var maxStretch: CGFloat { 0.22 }
    /// Points per second of pointer speed that produce the full stretch.
    private static var fullStretchSpeed: CGFloat { 2400 }
    @PocketReduceMotion private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.isOnGlassSurface) private var onGlassSurface
    @Environment(\.accessibilityShowBorders) private var showBorders
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.pocketTint) private var pageTint

    private let height: CGFloat = 34
    private let inset: CGFloat = 3

    private var selectedIndex: Int { tabs.firstIndex { $0.id == selection } ?? 0 }
    private var segmentWidth: CGFloat { tabs.isEmpty ? 0 : max(0, trackWidth - inset * 2) / CGFloat(tabs.count) }
    private var selectedTint: Color {
        guard tinted else { return .primary }
        return tabs.indices.contains(selectedIndex) ? tabs[selectedIndex].tint ?? pageTint : pageTint
    }
    private var snapAnimation: Animation { reduceMotion ? .easeInOut(duration: 0.15) : .spring(response: 0.34, dampingFraction: 0.78) }

    /// Lens center: under the pointer while dragging (clamped to the track), else on the selected tab.
    private var lensCenter: CGFloat {
        let resting = inset + segmentWidth * (CGFloat(selectedIndex) + 0.5)
        guard let dragX, !reduceMotion else { return resting }
        return min(max(dragX, inset + segmentWidth / 2), trackWidth - inset - segmentWidth / 2)
    }

    package var body: some View {
        content
            .frame(height: height)
            .background {
                GeometryReader { proxy in
                    Color.clear
                        .onAppear { trackWidth = proxy.size.width }
                        .onChange(of: proxy.size.width) { _, width in trackWidth = width }
                }
            }
            .contentShape(Capsule())
            .highPriorityGesture(dragGesture)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(label)
    }

    @ViewBuilder private var content: some View {
        if LiquidGlass.Preference.shared.isEnabled && !onGlassSurface {
            // One glass shape, so no container: the track is a quiet fill and only the selection lens is glass.
            ZStack(alignment: .leading) {
                lens
                    .glassEffect(lensGlass, in: .capsule)
                    .overlay { if showBorders { Capsule().strokeBorder(.primary.opacity(0.6), lineWidth: 1) } }
                    .scaleEffect(x: lensScale.width, y: lensScale.height)
                    .animation(snapAnimation, value: lifted)
                    .offset(x: lensCenter - lensWidth / 2 - inset)
                labels
            }
            .padding(.horizontal, inset)
            .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
            .background(reduceTransparency ? AnyShapeStyle(PocketTheme.raised)
                                           : AnyShapeStyle(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.055)),
                        in: Capsule())
            .overlay { Capsule().strokeBorder(PocketTheme.line, lineWidth: 0.5) }
        } else {
            ZStack(alignment: .leading) {
                lens
                    .background(PocketTheme.panel, in: Capsule())
                    .overlay { Capsule().strokeBorder(tinted ? selectedTint.opacity(0.35) : PocketTheme.line, lineWidth: 0.75) }
                    .shadow(color: .black.opacity(dragX == nil ? 0.12 : 0.22), radius: dragX == nil ? 2 : 6, y: 1)
                    .scaleEffect(x: lensScale.width, y: lensScale.height)
                    .animation(snapAnimation, value: lifted)
                    .offset(x: lensCenter - lensWidth / 2 - inset)
                labels
            }
            .padding(.horizontal, inset)
            .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
            .background(PocketTheme.raised, in: Capsule())
            .overlay { Capsule().strokeBorder(PocketTheme.line) }
        }
    }

    private var lensGlass: Glass {
        guard tinted, !lifted else { return .regular }
        return .regular.tint(selectedTint.opacity(colorScheme == .dark ? 0.32 : 0.2))
    }

    /// Held: grown, wider and flatter the faster it moves. At rest: its tab's exact size.
    private var lensScale: CGSize {
        guard lifted else { return CGSize(width: 1, height: 1) }
        return CGSize(width: 1.12 + stretch, height: 1.14 - stretch * 0.45)
    }

    private var lifted: Bool { dragX != nil && !reduceMotion }
    private var lensWidth: CGFloat { max(0, segmentWidth) }

    private var lens: some View {
        Color.clear
            .frame(width: lensWidth, height: height - inset * 2)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private var labels: some View {
        HStack(spacing: 0) {
            ForEach(Array(tabs.enumerated()), id: \.element.id) { index, tab in
                let isSelected = index == selectedIndex
                Button {
                    select(index)
                } label: {
                    // Narrow segments drop the symbol before the title, and truncate the title only as a last
                    // resort, so neighbouring labels never run into each other.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 4) {
                            if let symbol = tab.symbol {
                                Image(systemName: symbol)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(isSelected ? (tinted ? tab.tint ?? pageTint : .primary) : .secondary)
                            }
                            tabTitle(tab, selected: isSelected).fixedSize()
                        }
                        tabTitle(tab, selected: isSelected).fixedSize()
                        tabTitle(tab, selected: isSelected).truncationMode(.tail)
                    }
                    .padding(.horizontal, 6)
                    .frame(width: segmentWidth > 0 ? segmentWidth : nil, height: height - inset * 2)
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tab.title)
                .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
                .accessibilityHint("Sekmeyi göster")
                .help(tab.title)
            }
        }
    }

    private func tabTitle(_ tab: GlassTab<ID>, selected: Bool) -> some View {
        tab.title
            .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
            .foregroundStyle(selected ? .primary : .secondary)
            .lineLimit(1)
    }

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { value in
                guard segmentWidth > 0 else { return }
                if reduceMotion {
                    dragX = value.location.x
                } else if dragX == nil {
                    // First contact: the lens glides to the finger, then tracks it 1:1.
                    withAnimation(.interactiveSpring(response: 0.28, dampingFraction: 0.8)) { dragX = value.location.x }
                } else {
                    var transaction = Transaction()
                    transaction.animation = .interactiveSpring(response: 0.16, dampingFraction: 0.86)
                    withTransaction(transaction) {
                        dragX = value.location.x
                        stretch = min(Self.maxStretch, abs(value.velocity.width) / Self.fullStretchSpeed * Self.maxStretch)
                    }
                }
                let index = index(at: value.location.x)
                if index != selectedIndex {
                    select(index, animated: false)
                    NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                }
            }
            .onEnded { value in
                let index = index(at: value.location.x)
                withAnimation(snapAnimation) {
                    selection = tabs[index].id
                    dragX = nil
                    stretch = 0
                }
            }
    }

    private func index(at x: CGFloat) -> Int {
        guard segmentWidth > 0, !tabs.isEmpty else { return selectedIndex }
        return min(tabs.count - 1, max(0, Int((x - inset) / segmentWidth)))
    }

    private func select(_ index: Int, animated: Bool = true) {
        guard tabs.indices.contains(index) else { return }
        if animated {
            withAnimation(snapAnimation) { selection = tabs[index].id }
        } else {
            selection = tabs[index].id
        }
    }
}

/// Invisible buttons that give a tab bar ←/→ and ⌘1…⌘9 shortcuts inside its window.
package struct GlassTabKeyboardShortcuts<ID: Hashable>: View {
    let tabs: [GlassTab<ID>]
    @Binding var selection: ID
    @PocketReduceMotion private var reduceMotion

    package init(tabs: [GlassTab<ID>], selection: Binding<ID>) {
        self.tabs = tabs
        _selection = selection
    }

    package var body: some View {
        let index = tabs.firstIndex { $0.id == selection } ?? 0
        ZStack {
            Button("") { move(to: index - 1) }.keyboardShortcut(.leftArrow, modifiers: [])
            Button("") { move(to: index + 1) }.keyboardShortcut(.rightArrow, modifiers: [])
            ForEach(Array(tabs.prefix(9).enumerated()), id: \.element.id) { offset, _ in
                Button("") { move(to: offset) }
                    .keyboardShortcut(KeyEquivalent(Character(String(offset + 1))), modifiers: .command)
            }
        }
        .opacity(0)
        .frame(width: 0, height: 0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func move(to index: Int) {
        guard tabs.indices.contains(index) else { return }
        withAnimation(reduceMotion ? .easeInOut(duration: 0.15) : .spring(response: 0.34, dampingFraction: 0.78)) { selection = tabs[index].id }
    }
}
