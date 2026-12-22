import MacPocketBenchmark
import MacPocketUI
import SwiftUI

/// Square cells for `count` cores, centred in a canvas. There is no layout for a canvas too small to hold the
/// cells (zero or negative size while the view is being laid out), so nothing is drawn then.
struct CoreGridLayout: Equatable {
    let columns: Int
    let rows: Int
    let cell: CGFloat
    let gap: CGFloat
    let origin: CGPoint

    init?(count: Int, size: CGSize, gap: CGFloat) {
        guard count > 0, size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else { return nil }
        let columns = max(1, Int(ceil(sqrt(Double(count) * size.width / size.height))))
        let rows = Int(ceil(Double(count) / Double(columns)))
        let cell = min((size.width - gap * CGFloat(columns - 1)) / CGFloat(columns), (size.height - gap * CGFloat(rows - 1)) / CGFloat(rows))
        guard cell > 0 else { return nil }
        self.columns = columns
        self.rows = rows
        self.cell = cell
        self.gap = gap
        origin = CGPoint(x: (size.width - (cell * CGFloat(columns) + gap * CGFloat(columns - 1))) / 2,
                         y: (size.height - (cell * CGFloat(rows) + gap * CGFloat(rows - 1))) / 2)
    }
}

/// What a running test looks like. Each kind has its own animation; a batch run cross-fades between them as
/// it moves from test to test.
enum TestActivityKind: Hashable {
    case cpuSingle, cpuMulti
    case gpuCompute, gpuBandwidth
    case memoryStream, memoryLatency
    case diskSequential(write: Bool), diskRandom(write: Bool)
    case stress
    case idle

    init(_ test: BenchmarkTestID?) {
        guard let test else { self = .idle; return }
        switch test {
        case .coreMarkSingle, .compressionSingle, .hashSingle: self = .cpuSingle
        case .coreMarkMulti, .compressionMulti, .hashMulti: self = .cpuMulti
        case .gpuFP32, .gpuFP16, .gpuMatrix: self = .gpuCompute
        case .gpuBandwidth: self = .gpuBandwidth
        case .memoryLatency: self = .memoryLatency
        case .memoryCopy, .memoryScale, .memoryAdd, .memoryTriad, .memoryTriadSingle: self = .memoryStream
        default:
            let profile = DiskTestProfile.profile(for: test)
            let write = profile?.write == test
            self = profile?.sequential == true ? .diskSequential(write: write) : .diskRandom(write: write)
        }
    }

    var caption: String {
        switch self {
        case .cpuSingle: String(localized: "Tek çekirdek çalışıyor")
        case .cpuMulti: String(localized: "Tüm çekirdekler çalışıyor")
        case .gpuCompute: String(localized: "GPU hesaplıyor")
        case .gpuBandwidth, .memoryStream: String(localized: "Veri akıyor")
        case .memoryLatency: String(localized: "Rastgele erişim")
        case let .diskSequential(write): write ? String(localized: "Sıralı yazma") : String(localized: "Sıralı okuma")
        case let .diskRandom(write): write ? String(localized: "Rastgele yazma") : String(localized: "Rastgele okuma")
        case .stress: String(localized: "Sürekli yük")
        case .idle: String(localized: "Hazırlanıyor")
        }
    }

    var staticSymbol: String {
        switch self {
        case .cpuSingle, .cpuMulti: "cpu"
        case .gpuCompute, .gpuBandwidth: "square.stack.3d.up.fill"
        case .memoryStream, .memoryLatency: "memorychip.fill"
        case let .diskSequential(write), let .diskRandom(write): write ? "square.and.arrow.down.fill" : "square.and.arrow.up.fill"
        case .stress: "flame.fill"
        case .idle: "gauge.with.dots.needle.67percent"
        }
    }
}

/// The animation for one activity, drawn in a single Canvas pass per frame (about a hundred shapes), so it
/// stays light even at 60 fps. Reduce Motion shows the activity's symbol instead.
struct TestActivityView: View {
    let kind: TestActivityKind
    let tint: Color
    var cores = ProcessInfo.processInfo.activeProcessorCount
    @PocketReduceMotion private var reduceMotion

    var body: some View {
        Group {
            if reduceMotion {
                Image(systemName: kind.staticSymbol).font(.system(size: 34, weight: .semibold)).foregroundStyle(tint)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                TimelineView(.animation(minimumInterval: 1 / 60)) { context in
                    let time = context.date.timeIntervalSinceReferenceDate
                    // Rendered off the main thread; the main thread only schedules frames.
                    Canvas(rendersAsynchronously: true) { canvas, size in draw(in: &canvas, size: size, time: time) }
                }
            }
        }
        .accessibilityLabel(Text(kind.caption))
    }

    private func draw(in canvas: inout GraphicsContext, size: CGSize, time: Double) {
        switch kind {
        case .cpuSingle: drawCores(in: &canvas, size: size, time: time, single: true)
        case .cpuMulti, .stress: drawCores(in: &canvas, size: size, time: time, single: false)
        case .gpuCompute: particles(in: &canvas, size: size, time: time)
        case .gpuBandwidth, .memoryStream: lanes(in: &canvas, size: size, time: time, speed: kind == .memoryStream ? 1.6 : 2.2)
        case .memoryLatency: pointerChase(in: &canvas, size: size, time: time)
        case let .diskSequential(write): stream(in: &canvas, size: size, time: time, write: write)
        case let .diskRandom(write): sectors(in: &canvas, size: size, time: time, write: write)
        case .idle: breathing(in: &canvas, size: size, time: time)
        }
    }

    // MARK: Animations

    /// A grid with one cell per core. All of them flicker under multi-core load; only one beats for a single core.
    private func drawCores(in canvas: inout GraphicsContext, size: CGSize, time: Double, single: Bool) {
        let count = max(1, cores)
        guard let grid = CoreGridLayout(count: count, size: size, gap: 6) else { return }
        let (columns, cell, gap) = (grid.columns, grid.cell, grid.gap)
        let (originX, originY) = (grid.origin.x, grid.origin.y)
        for index in 0..<count {
            let rect = CGRect(x: originX + CGFloat(index % columns) * (cell + gap), y: originY + CGFloat(index / columns) * (cell + gap),
                              width: cell, height: cell)
            let level: Double
            if single {
                level = index == 0 ? 0.65 + 0.35 * sin(time * 7) : 0.12
            } else {
                level = 0.55 + 0.45 * (0.5 + 0.5 * sin(time * (5 + Double(index % 3)) + Double(index) * 1.7))
            }
            canvas.fill(Path(roundedRect: rect, cornerRadius: cell * 0.22), with: .color(tint.opacity(level)))
        }
    }

    /// Particles orbiting in rings, the way shader cores stream through work.
    private func particles(in canvas: inout GraphicsContext, size: CGSize, time: Double) {
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let radius = min(size.width, size.height) / 2
        for ring in 0..<4 {
            let ringRadius = radius * (0.35 + Double(ring) * 0.2)
            let speed = (1.6 - Double(ring) * 0.25) * (ring.isMultiple(of: 2) ? 1 : -1)
            for index in 0..<24 {
                let angle = Double(index) / 24 * .pi * 2 + time * speed
                let point = CGPoint(x: center.x + cos(angle) * ringRadius * 1.25, y: center.y + sin(angle) * ringRadius * 0.7)
                let dot = 1.6 + 1.4 * (0.5 + 0.5 * sin(angle * 3 + time * 4))
                canvas.fill(Path(ellipseIn: CGRect(x: point.x - dot, y: point.y - dot, width: dot * 2, height: dot * 2)),
                            with: .color(tint.opacity(0.35 + 0.15 * Double(3 - ring))))
            }
        }
    }

    /// Lanes of blocks streaming across: memory or GPU bandwidth.
    private func lanes(in canvas: inout GraphicsContext, size: CGSize, time: Double, speed: Double) {
        let laneCount = 6
        let laneHeight = size.height / CGFloat(laneCount)
        for lane in 0..<laneCount {
            let y = CGFloat(lane) * laneHeight + laneHeight * 0.25
            let laneSpeed = speed * (0.8 + Double(lane % 3) * 0.25)
            for block in 0..<5 {
                let length = size.width * (0.10 + 0.05 * Double((lane + block) % 3))
                let travel = size.width + length
                let offset = (time * laneSpeed * 120 + Double(block) * travel / 5 + Double(lane) * 37).truncatingRemainder(dividingBy: travel)
                let rect = CGRect(x: offset - length, y: y, width: length, height: laneHeight * 0.5)
                canvas.fill(Path(roundedRect: rect, cornerRadius: laneHeight * 0.25), with: .color(tint.opacity(0.35 + 0.1 * Double(block % 3))))
            }
        }
    }

    /// A pointer hopping between random places with a fading trail: dependent, cache-missing loads.
    private func pointerChase(in canvas: inout GraphicsContext, size: CGSize, time: Double) {
        func point(_ step: Int) -> CGPoint {
            let x = Self.noise(step * 2), y = Self.noise(step * 2 + 1)
            return CGPoint(x: size.width * (0.08 + 0.84 * x), y: size.height * (0.12 + 0.76 * y))
        }
        let hops = 8.0, now = time * hops, step = Int(now)
        for back in (0..<6).reversed() {
            let from = point(step - back - 1), to = point(step - back)
            var line = Path()
            line.move(to: from)
            line.addLine(to: to)
            canvas.stroke(line, with: .color(tint.opacity(0.5 - Double(back) * 0.08)), lineWidth: 2)
            canvas.fill(Path(ellipseIn: CGRect(x: to.x - 3, y: to.y - 3, width: 6, height: 6)), with: .color(tint.opacity(0.4)))
        }
        let from = point(step), to = point(step + 1), progress = now - Double(step)
        let head = CGPoint(x: from.x + (to.x - from.x) * progress, y: from.y + (to.y - from.y) * progress)
        canvas.fill(Path(ellipseIn: CGRect(x: head.x - 6, y: head.y - 6, width: 12, height: 12)), with: .color(tint))
    }

    /// A continuous column of blocks flowing into the drive (write) or out of it (read).
    private func stream(in canvas: inout GraphicsContext, size: CGSize, time: Double, write: Bool) {
        let drive = CGRect(x: size.width * 0.2, y: size.height * 0.78, width: size.width * 0.6, height: size.height * 0.16)
        canvas.fill(Path(roundedRect: drive, cornerRadius: 6), with: .color(tint.opacity(0.55)))
        canvas.fill(Path(ellipseIn: CGRect(x: drive.maxX - 14, y: drive.midY - 3, width: 6, height: 6)), with: .color(.white.opacity(0.8)))
        for column in 0..<3 {
            let x = size.width * (0.32 + Double(column) * 0.18)
            for block in 0..<6 {
                let travel = drive.minY
                var progress = (time * 1.4 + Double(block) / 6 + Double(column) * 0.13).truncatingRemainder(dividingBy: 1)
                if !write { progress = 1 - progress }
                let y = travel * progress - 8
                let opacity = 0.2 + 0.6 * (write ? progress : 1 - progress)
                canvas.fill(Path(roundedRect: CGRect(x: x - 10, y: y, width: 20, height: 9), cornerRadius: 2.5), with: .color(tint.opacity(opacity)))
            }
        }
    }

    /// A sector map where random blocks light up: small scattered reads or writes.
    private func sectors(in canvas: inout GraphicsContext, size: CGSize, time: Double, write: Bool) {
        let columns = 12, rows = 6, gap: CGFloat = 3
        let cellWidth = (size.width - gap * CGFloat(columns - 1)) / CGFloat(columns)
        let cellHeight = (size.height - gap * CGFloat(rows - 1)) / CGFloat(rows)
        let frame = Int(time * 14)
        for index in 0..<(columns * rows) {
            let rect = CGRect(x: CGFloat(index % columns) * (cellWidth + gap), y: CGFloat(index / columns) * (cellHeight + gap),
                              width: cellWidth, height: cellHeight)
            // Each cell lights when the frame's random pick lands on it, then fades over a few frames.
            var glow = 0.0
            for age in 0..<5 where Int(Self.noise((frame - age) * 7 + (write ? 3 : 0)) * Double(columns * rows)) == index
                || Int(Self.noise((frame - age) * 11 + 5) * Double(columns * rows)) == index {
                glow = max(glow, 1 - Double(age) / 5)
            }
            canvas.fill(Path(roundedRect: rect, cornerRadius: 2), with: .color(tint.opacity(0.10 + 0.75 * glow)))
        }
    }

    private func breathing(in canvas: inout GraphicsContext, size: CGSize, time: Double) {
        let scale = 0.6 + 0.08 * sin(time * 2)
        let side = min(size.width, size.height) * scale
        canvas.fill(Path(ellipseIn: CGRect(x: (size.width - side) / 2, y: (size.height - side) / 2, width: side, height: side)),
                    with: .color(tint.opacity(0.18)))
    }

    /// A repeatable pseudo-random value in 0..<1 for an integer seed.
    static func noise(_ seed: Int) -> Double {
        var value = UInt64(bitPattern: Int64(seed)) &* 0x9E3779B97F4A7C15
        value ^= value >> 29
        value &*= 0xBF58476D1CE4E5B9
        value ^= value >> 32
        return Double(value % 10_000) / 10_000
    }
}

/// The activity panel in the run cards: the animation in a dark well with its caption, cross-fading when the
/// activity changes.
struct ActivityPanel: View {
    let kind: TestActivityKind
    let tint: Color
    @PocketReduceMotion private var reduceMotion

    var body: some View {
        VStack(spacing: PocketSpacing.xs) {
            ZStack {
                TestActivityView(kind: kind, tint: tint)
                    .id(kind)
                    .transition(reduceMotion ? .opacity : .asymmetric(insertion: .opacity.combined(with: .scale(scale: 0.9)),
                                                                     removal: .opacity.combined(with: .scale(scale: 1.08))))
            }
            .padding(PocketSpacing.m)
            .frame(width: 220, height: 112)
            .background(Color.black.opacity(0.18), in: RoundedRectangle(cornerRadius: PocketRadius.medium, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: PocketRadius.medium, style: .continuous))
            Text(kind.caption).font(.caption.weight(.medium)).foregroundStyle(tint)
                .contentTransition(.opacity)
        }
        .animation(.smooth(duration: 0.6), value: kind)
    }
}
