import MacPocketCore
import MacPocketUI
import SwiftUI

/// A small drawing of a gesture's motion at the leading edge of its row on the Trackpad page: finger dots on a
/// trackpad outline, with the arc, arrows or rings of the motion. It plays the motion once when the pointer comes
/// over it and when the gesture gets an action; with Reduce Motion it stays still. Dimmed while the gesture does
/// nothing where it is being edited. Hidden from VoiceOver: the row's picker already says it all.
struct TrackpadGestureGlyph: View {
    /// The physical motion, which a reversed swipe keeps while its slot changes.
    enum Motion: Equatable {
        case tap(fingers: Int)
        case halfTap(TrackpadHalf)
        case press
        case rotate(clockwise: Bool)
        case pinch(TrackpadPinchDirection, fingers: Int)
        case swipe(TrackpadSwipeDirection)
    }

    static let size = CGSize(width: 40, height: 28)

    let motion: Motion
    let active: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.pocketTint) private var tint
    @State private var plays = 0

    init(motion: Motion, active: Bool) {
        self.motion = motion
        self.active = active
    }

    var body: some View {
        KeyframeAnimator(initialValue: GlyphPhase.rest, trigger: plays) { phase in
            // Off, the motion is drawn in grey rather than faded tint, so on and off differ without colour too.
            TrackpadGestureGlyphDrawing(motion: motion, phase: phase, tint: active ? tint : Color(nsColor: .secondaryLabelColor))
        } keyframes: { _ in
            // Fingers travel, fade where they arrived, and fade back in where they started: the motion reads one
            // way only and ends exactly at the rest pose.
            KeyframeTrack(\.travel) {
                CubicKeyframe(1, duration: 0.6)
                LinearKeyframe(1, duration: 0.2)
                LinearKeyframe(0, duration: 0.01)
                LinearKeyframe(0, duration: 0.25)
            }
            KeyframeTrack(\.presence) {
                LinearKeyframe(1, duration: 0.6)
                LinearKeyframe(0, duration: 0.2)
                LinearKeyframe(0, duration: 0.01)
                LinearKeyframe(1, duration: 0.25)
            }
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .opacity(active ? 1 : 0.6)
        .onHover { inside in if inside { play() } }
        .onChange(of: active) { _, now in if now { play() } }
        .accessibilityHidden(true)
    }

    private func play() {
        guard !reduceMotion else { return }
        plays += 1
    }
}

extension TrackpadGestureGlyph {
    /// The glyph for a slot as the page shows it now, dimmed when the slot does nothing in the edited scope: an
    /// app's profile inherits the global assignment where it has none of its own.
    init(gesture: TrackpadGesture, settings: TrackpadGestureSettings, application: String?) {
        let binding = settings.explicitBinding(for: gesture, application: application)
            ?? (application == nil ? nil : settings.explicitBinding(for: gesture, application: nil))
        self.init(motion: Motion(gesture, settings: settings), active: settings.isActive(gesture) && binding?.isExecutable == true)
    }
}

extension TrackpadGestureGlyph.Motion {
    init(_ gesture: TrackpadGesture, settings: TrackpadGestureSettings) {
        switch gesture {
        case .threeFingerTap: self = .tap(fingers: 3)
        case .fourFingerTap: self = .tap(fingers: 4)
        case .threeFingerClick: self = .press
        case .fourFingerTapLeftHalf: self = .halfTap(.left)
        case .fourFingerTapRightHalf: self = .halfTap(.right)
        case .rotateClockwise: self = .rotate(clockwise: true)
        case .rotateCounterClockwise: self = .rotate(clockwise: false)
        case .pinchClose: self = .pinch(.close, fingers: settings.pinchFingers)
        case .pinchOpen: self = .pinch(.open, fingers: settings.pinchFingers)
        case .swipeLeft, .swipeRight:
            // The direction the fingers move to run this slot: reversing swaps them.
            self = .swipe(settings.swipeGesture(for: .left) == gesture ? .left : .right)
        }
    }
}

extension View {
    /// Puts a gesture glyph before a row's title, centred on its first line.
    func leadingGestureGlyph(_ gesture: TrackpadGesture, settings: TrackpadGestureSettings, application: String?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: PocketSpacing.m) {
            TrackpadGestureGlyph(gesture: gesture, settings: settings, application: application)
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
            self
        }
    }
}

/// Where the motion is: `travel` from the start (0) to the end (1) of the motion, `presence` of the moving parts.
struct GlyphPhase {
    var travel: Double
    var presence: Double
    static let rest = GlyphPhase(travel: 0, presence: 1)
}

/// The drawing itself, for one phase of the motion.
private struct TrackpadGestureGlyphDrawing: View {
    let motion: TrackpadGestureGlyph.Motion
    let phase: GlyphPhase
    let tint: Color

    var body: some View {
        Canvas { context, size in
            let pad = CGRect(origin: .zero, size: size).insetBy(dx: 0.75, dy: 0.75)
            let outline = Path(roundedRect: pad, cornerRadius: 6, style: .continuous)
            let pressed = motion == .press ? sin(.pi * phase.travel) : 0
            context.fill(outline, with: .color(.primary.opacity(0.04 + 0.08 * pressed)))
            context.stroke(outline, with: .color(.primary.opacity(0.32)), lineWidth: 1)
            GlyphPainter(context: context, inner: pad.insetBy(dx: 5, dy: 4), tint: tint, phase: phase).paint(motion)
        }
    }
}

/// Draws a motion inside the trackpad's inner area. Horizontal positions are fractions of its width; radial
/// distances are fractions of its height, so circles stay round.
private struct GlyphPainter {
    let context: GraphicsContext
    let inner: CGRect
    let tint: Color
    let phase: GlyphPhase
    private let dotRadius: CGFloat = 2.3
    private let line: CGFloat = 1.25

    init(context: GraphicsContext, inner: CGRect, tint: Color, phase: GlyphPhase) {
        self.context = context
        self.inner = inner
        self.tint = tint
        self.phase = phase
    }

    private var travel: CGFloat { CGFloat(phase.travel) }
    private var center: CGPoint { CGPoint(x: inner.midX, y: inner.midY) }

    func paint(_ motion: TrackpadGestureGlyph.Motion) {
        switch motion {
        case .tap(let fingers):
            let spacing: CGFloat = fingers == 4 ? 0.2 : 0.25
            dots(row(fingers, around: 0.5, spacing: spacing).map { ($0, dotRadius) }, presence: 1)
            tapRing(around: point(0.5, 0.45), radius: inner.width * spacing * CGFloat(fingers) / 2 + 1)
        case .halfTap(let half):
            let left = half == .left
            var divider = Path()
            divider.move(to: CGPoint(x: inner.midX, y: inner.minY - 1))
            divider.addLine(to: CGPoint(x: inner.midX, y: inner.maxY + 1))
            context.stroke(divider, with: .style(.tertiary), style: StrokeStyle(lineWidth: 1, dash: [2, 2]))
            let side = CGRect(x: left ? inner.minX - 2 : inner.midX, y: inner.minY - 1, width: inner.width / 2 + 2, height: inner.height + 2)
            context.fill(Path(roundedRect: side, cornerRadius: 3), with: .color(tint.opacity(0.14)))
            dots(row(4, around: left ? 0.25 : 0.75, spacing: 0.11).map { ($0, dotRadius * 0.75) }, presence: 1)
            tapRing(around: point(left ? 0.25 : 0.75, 0.45), radius: inner.width * 0.22, height: 0.3)
        case .press:
            let scale = 1 - 0.25 * sin(.pi * travel)
            dots(row(3, around: 0.5, spacing: 0.25, y: 0.68).map { ($0, dotRadius * scale) }, presence: 1)
            arrow(from: point(0.5, 0.0), to: point(0.5, 0.36))
        case .rotate(let clockwise):
            rotate(clockwise: clockwise)
        case .pinch(let direction, let fingers):
            pinch(direction, fingers: fingers)
        case .swipe(let direction):
            let sign: CGFloat = direction == .right ? 1 : -1
            let start = 0.5 - sign * 0.14, shift = sign * 0.28 * travel
            dots(row(4, around: start + shift, spacing: 0.1, y: 0.34).map { ($0, dotRadius * 0.8) }, presence: phase.presence)
            arrow(from: point(0.5 - sign * 0.3, 0.86), to: point(0.5 + sign * 0.3, 0.86))
        }
    }

    // MARK: Motions

    /// One flat ring around the touching fingers that widens and fades: the touch, then the lift.
    private func tapRing(around center: CGPoint, radius: CGFloat, height: CGFloat = 0.42) {
        let width = radius + 3 * travel, height = height * inner.height + 2 * travel
        let alpha = 0.6 * (1 - travel) * phase.presence
        let rect = CGRect(x: center.x - width, y: center.y - height, width: width * 2, height: height * 2)
        context.stroke(Path(roundedRect: rect, cornerRadius: height, style: .continuous), with: .color(tint.opacity(alpha)), lineWidth: 1)
    }

    private func rotate(clockwise: Bool) {
        // y grows downwards, so a growing angle turns clockwise on screen.
        let sign: Double = clockwise ? 1 : -1, radius = 0.36 * inner.height
        let start = -150.0 * .pi / 180, turned = start + sign * 70 * .pi / 180 * Double(travel)
        for offset in [0, Double.pi] {
            var arc = Path()
            let from = start + offset + sign * 0.35, to = start + offset + sign * 1.55
            arc.addArc(center: center, radius: radius + 4.5, startAngle: .radians(from), endAngle: .radians(to), clockwise: !clockwise)
            context.stroke(arc, with: .color(tint.opacity(0.9)), style: StrokeStyle(lineWidth: line, lineCap: .round))
            let tip = polar(to, radius + 4.5), tangent = to + sign * .pi / 2
            arrowHead(at: tip, direction: tangent)
        }
        dots([0, Double.pi].map { (polar(turned + $0, radius), dotRadius) }, presence: phase.presence)
    }

    private func pinch(_ direction: TrackpadPinchDirection, fingers: Int) {
        let angles = (fingers == 3 ? [-90.0, 30, 150] : [-150.0, 30]).map { $0 * .pi / 180 }
        let far = 0.5, near = fingers == 3 ? 0.24 : 0.16
        let (from, to) = direction == .close ? (far, near) : (near, far)
        let distance = from + (to - from) * Double(travel)
        for angle in angles {
            // Arrows sit between the fingers' two positions, pointing the way they move.
            let (tail, tip) = direction == .close ? (0.34, 0.1) : (0.3, 0.54)
            arrow(from: polar(angle, tail * inner.height), to: polar(angle, tip * inner.height), head: 2.6)
        }
        dots(angles.map { (polar($0, distance * inner.height), dotRadius) }, presence: phase.presence)
    }

    // MARK: Primitives

    private func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        CGPoint(x: inner.minX + x * inner.width, y: inner.minY + y * inner.height)
    }

    private func polar(_ angle: Double, _ distance: CGFloat) -> CGPoint {
        CGPoint(x: center.x + CGFloat(cos(angle)) * distance, y: center.y + CGFloat(sin(angle)) * distance)
    }

    /// Fingers side by side, the middle ones a little higher, like a resting hand.
    private func row(_ count: Int, around x: CGFloat, spacing: CGFloat, y: CGFloat = 0.5) -> [CGPoint] {
        (0..<count).map { index in
            let offset = CGFloat(index) - CGFloat(count - 1) / 2
            let lift = count > 2 && abs(offset) < 1 ? 0.12 : 0
            return point(x + offset * spacing, y - lift)
        }
    }

    private func dots(_ dots: [(CGPoint, CGFloat)], presence: Double) {
        for (center, radius) in dots {
            let rect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
            context.fill(Path(ellipseIn: rect), with: .color(tint.opacity(presence)))
        }
    }

    private func arrow(from start: CGPoint, to end: CGPoint, head: CGFloat = 3) {
        var shaft = Path()
        shaft.move(to: start)
        shaft.addLine(to: end)
        context.stroke(shaft, with: .color(tint.opacity(0.9)), style: StrokeStyle(lineWidth: line, lineCap: .round))
        arrowHead(at: end, direction: atan2(Double(end.y - start.y), Double(end.x - start.x)), size: head)
    }

    private func arrowHead(at tip: CGPoint, direction: Double, size: CGFloat = 3) {
        var head = Path()
        for side in [-1.0, 1.0] {
            let angle = direction + .pi - side * .pi / 4
            head.move(to: tip)
            head.addLine(to: CGPoint(x: tip.x + CGFloat(cos(angle)) * size, y: tip.y + CGFloat(sin(angle)) * size))
        }
        context.stroke(head, with: .color(tint.opacity(0.9)), style: StrokeStyle(lineWidth: line, lineCap: .round, lineJoin: .round))
    }
}
