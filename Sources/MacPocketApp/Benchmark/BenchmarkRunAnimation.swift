import MacPocketBenchmark
import MacPocketCore
import MacPocketShared
import MacPocketUI
import SwiftUI

// MARK: - Small building blocks

/// A compact capsule with an icon: connection type, link speed, verdicts, device facts. Same look as
/// `PocketStatusBadge`: the tint is the pale fill, the text a darker (or lighter) mix of it.
struct MiniBadge: View {
    let text: String
    var systemImage: String?
    var tint: Color = .secondary

    var body: some View {
        HStack(spacing: 3) {
            // The text carries the meaning; the symbol is decoration and must not be read as "Disconnect" or "Speed".
            if let systemImage { Image(systemName: systemImage).imageScale(.small).accessibilityHidden(true) }
            Text(text).lineLimit(1)
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(tint.readableText)
        .padding(.horizontal, PocketSpacing.s)
        .padding(.vertical, PocketSpacing.xxs + 1)
        .background(tint.opacity(0.12), in: Capsule())
    }
}

/// A ring that fills with an angular gradient. The fill animates smoothly between values.
struct ProgressRing: View {
    let fraction: Double
    let tint: Color
    var lineWidth: CGFloat = 10

    var body: some View {
        ZStack {
            Circle().stroke(tint.opacity(0.14), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: max(0.001, min(1, fraction)))
                .stroke(AngularGradient(colors: [tint.opacity(0.55), tint, tint.opacity(0.9)], center: .center,
                                        startAngle: .degrees(0), endAngle: .degrees(360 * max(0.001, min(1, fraction)))),
                        style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .shadow(color: tint.opacity(0.45), radius: 6)
        }
        .animation(.smooth(duration: 0.6), value: fraction)
        .accessibilityHidden(true)
    }
}

/// Soft waves flowing behind a running test, drawn in one Canvas pass per frame. With Reduce Motion it is a
/// still gradient.
struct FlowingWave: View {
    let tint: Color
    @PocketReduceMotion private var reduceMotion

    var body: some View {
        if reduceMotion {
            LinearGradient(colors: [tint.opacity(0.10), .clear], startPoint: .bottom, endPoint: .top)
        } else {
            // A subtle background: 30 fps is plenty, and leaves the frame budget to the test animation.
            TimelineView(.animation(minimumInterval: 1 / 30)) { context in
                let time = context.date.timeIntervalSinceReferenceDate
                Canvas(rendersAsynchronously: true) { canvas, size in
                    for layer in 0..<3 {
                        let speed = 0.6 + Double(layer) * 0.35, amplitude = size.height * (0.10 - Double(layer) * 0.02)
                        let baseline = size.height * (0.62 + Double(layer) * 0.10)
                        var path = Path()
                        path.move(to: CGPoint(x: 0, y: size.height))
                        for x in stride(from: 0, through: size.width, by: 6) {
                            let phase = Double(x) / size.width * .pi * 2 * (1.2 + Double(layer) * 0.4)
                            let y = baseline + sin(phase + time * speed) * amplitude
                            path.addLine(to: CGPoint(x: x, y: y))
                        }
                        path.addLine(to: CGPoint(x: size.width, y: size.height))
                        path.closeSubpath()
                        canvas.fill(path, with: .color(tint.opacity(0.07 + Double(2 - layer) * 0.025)))
                    }
                }
            }
        }
    }
}

/// A thin gradient bar for the test in progress; the width animates between updates.
struct FillBar: View {
    let fraction: Double
    let tint: Color

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(tint.opacity(0.15))
                Capsule().fill(LinearGradient(colors: [tint.opacity(0.7), tint], startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(6, proxy.size.width * min(1, max(0, fraction))))
                    .shadow(color: tint.opacity(0.5), radius: 4)
            }
            .animation(.smooth(duration: 0.3), value: fraction)
        }
        .frame(height: 6)
        .accessibilityHidden(true)
    }
}

// MARK: - Benchmark run

extension BenchmarkTestID {
    /// Typical seconds on a current Mac, for the in-test fill; the real end replaces the estimate.
    var expectedSeconds: Double {
        switch self {
        case .coreMarkSingle: 15
        case .coreMarkMulti: 20
        case .compressionSingle, .compressionMulti, .hashSingle, .hashMulti: 4
        case .gpuFP32, .gpuFP16, .gpuMatrix: 2
        case .gpuBandwidth: 1
        case .memoryCopy: 4
        case .memoryScale, .memoryAdd, .memoryTriad, .memoryTriadSingle: 0.5
        case .memoryLatency: 2
        default: 8 // each disk profile: pause plus three passes
        }
    }

    /// What the test is doing, as an animated symbol.
    var activitySymbol: String {
        switch category {
        case .cpu: "cpu"
        case .gpu: "square.stack.3d.up.fill"
        case .memory: "memorychip.fill"
        case .disk: DiskTestProfile.profile(for: self)?.write == self ? "square.and.arrow.down.fill" : "square.and.arrow.up.fill"
        }
    }
}

/// The running benchmark at a glance: a filling ring with the current test's symbol, the category steps, the
/// current test's own fill, and the test's animation. Only the small time-driven pieces (ring, fill, clock)
/// re-render on a timer; the rest changes when the model publishes a new test.
struct BenchmarkRunHero: View {
    let benchmark: BenchmarkModel
    @PocketReduceMotion private var reduceMotion

    var body: some View {
        let running = runningTest
        // Between tests nothing is running for a moment; keep the last test's look instead of flashing idle.
        let shown = running?.test ?? benchmark.lastStartedTest
        let tint = shown?.category.tint ?? PocketPage.benchmark.tint
        HStack(alignment: .center, spacing: PocketSpacing.xl) {
            ZStack {
                TimelineView(.periodic(from: .now, by: 0.25)) { context in
                    let fraction = overallFraction(running, at: context.date)
                    ProgressRing(fraction: fraction, tint: tint, lineWidth: 11)
                        .overlay(alignment: .bottom) {
                            Text("%\(Int((fraction * 100).rounded()))")
                                .font(.callout.weight(.bold)).monospacedDigit()
                                .contentTransition(.numericText())
                                .animation(.smooth, value: Int(fraction * 100))
                                .padding(.bottom, 26)
                        }
                }
                Image(systemName: shown?.activitySymbol ?? "gauge.with.dots.needle.67percent")
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(tint)
                    .symbolEffect(.pulse, options: .repeating, isActive: !reduceMotion && running != nil)
                    .contentTransition(.symbolEffect(.replace))
                    .offset(y: -8)
            }
            .frame(width: 128, height: 128)
            VStack(alignment: .leading, spacing: PocketSpacing.m) {
                HStack(spacing: PocketSpacing.s) {
                    if let shown {
                        MiniBadge(text: shown.category.title, systemImage: shown.category.symbol, tint: tint)
                    }
                    Text(benchmark.isStopping ? String(localized: "Durduruluyor") : shown?.title ?? String(localized: "Hazırlanıyor"))
                        .font(.title3.weight(.semibold)).lineLimit(1)
                        .contentTransition(.opacity)
                }
                .animation(.smooth, value: shown)
                TimelineView(.periodic(from: .now, by: 0.25)) { context in
                    FillBar(fraction: currentFraction(running, at: context.date), tint: tint)
                }
                HStack(spacing: PocketSpacing.s) {
                    ForEach(BenchmarkCategory.allCases.filter { category in benchmark.plannedTests.contains { $0.category == category } }) { category in
                        StepChip(category: category, state: state(of: category))
                    }
                }
                if let start = benchmark.runStartedAt {
                    HStack(spacing: PocketSpacing.s) {
                        MiniBadge(text: "\(min(benchmark.completedTestCount, benchmark.totalTestCount))/\(benchmark.totalTestCount)",
                                  systemImage: "checklist")
                        TimelineView(.periodic(from: start, by: 1)) { context in
                            MiniBadge(text: BenchmarkFormat.duration(context.date.timeIntervalSince(start)), systemImage: "timer")
                        }
                        if let disk = benchmark.currentDisk, shown?.category == .disk {
                            MiniBadge(text: disk, systemImage: "internaldrive", tint: BenchmarkCategory.disk.tint)
                        }
                    }
                }
            }
            Spacer(minLength: 0)
            ActivityPanel(kind: TestActivityKind(shown), tint: tint)
        }
        .padding(PocketSpacing.l)
        .background { FlowingWave(tint: tint).clipShape(RoundedRectangle(cornerRadius: PocketRadius.large, style: .continuous)) }
        .animation(.smooth(duration: 0.6), value: tint)
        .pocketCard(padding: 0)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("Test sürüyor"))
        .accessibilityValue(Text(shown.map { "\($0.title), \(min(benchmark.completedTestCount, benchmark.totalTestCount))/\(benchmark.totalTestCount)" } ?? ""))
    }

    private var runningTest: (test: BenchmarkTestID, since: Date)? {
        for test in benchmark.plannedTests {
            if case let .running(since) = benchmark.testStatus[test] { return (test, since) }
        }
        return nil
    }

    private func currentFraction(_ running: (test: BenchmarkTestID, since: Date)?, at now: Date) -> Double {
        guard let running else { return 0 }
        // Approaches the end without reaching it, so a slow test never looks finished early.
        let ratio = now.timeIntervalSince(running.since) / running.test.expectedSeconds
        return 1 - exp(-1.6 * ratio)
    }

    private func overallFraction(_ running: (test: BenchmarkTestID, since: Date)?, at now: Date) -> Double {
        let total = Double(max(1, benchmark.totalTestCount))
        let partial = currentFraction(running, at: now) * 0.95
        return min(1, (Double(benchmark.completedTestCount) + partial) / total)
    }

    private func state(of category: BenchmarkCategory) -> StepChip.State {
        let tests = benchmark.plannedTests.filter { $0.category == category }
        let statuses = tests.map { benchmark.testStatus[$0] ?? .waiting }
        if statuses.contains(where: { if case .running = $0 { true } else { false } }) { return .active }
        if benchmark.categoryErrors[category] != nil { return .failed }
        if statuses.allSatisfy({ if case .done = $0 { true } else { false } }) { return .done }
        return .waiting
    }
}

struct StepChip: View {
    enum State { case waiting, active, done, failed }
    let category: BenchmarkCategory
    let state: State
    @PocketReduceMotion private var reduceMotion

    var body: some View {
        HStack(spacing: 4) {
            Group {
                switch state {
                case .done: Image(systemName: "checkmark.circle.fill")
                case .failed: Image(systemName: "exclamationmark.triangle.fill")
                case .active, .waiting: Image(systemName: category.symbol)
                }
            }
            .contentTransition(.symbolEffect(.replace))
            .symbolEffect(.bounce, value: !reduceMotion && state == .done)
            Text(category.title).lineLimit(1)
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(foreground)
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(background, in: Capsule())
        .overlay { if state == .active { Capsule().strokeBorder(category.tint.opacity(0.7), lineWidth: 1) } }
        .scaleEffect(state == .active && !reduceMotion ? 1.04 : 1)
        .animation(reduceMotion ? .default : .spring(duration: 0.45, bounce: 0.3), value: state)
    }

    private var foreground: Color {
        switch state {
        case .waiting: .secondary
        case .active: category.tint
        case .done: PocketTone.success.color
        case .failed: .orange
        }
    }

    private var background: Color {
        switch state {
        case .waiting: Color.primary.opacity(0.06)
        case .active: category.tint.opacity(0.16)
        case .done: PocketTone.success.color.opacity(0.14)
        case .failed: Color.orange.opacity(0.14)
        }
    }
}

// MARK: - Stress run

/// The stress animation follows the workloads: cores for CPU, particles for GPU alone, lanes for memory alone.
private func stressKind(_ plan: StressTestPlan) -> TestActivityKind {
    if plan.cpu { return .stress }
    if plan.gpu { return .gpuCompute }
    return .memoryStream
}

private func stressTint(_ plan: StressTestPlan) -> Color {
    plan.cpu ? BenchmarkCategory.cpu.tint : plan.gpu ? BenchmarkCategory.gpu.tint : BenchmarkCategory.memory.tint
}

/// The running stress test: a ring for the elapsed share of the duration, a pulsing flame, and live chips per
/// workload.
struct StressRunHero: View {
    let benchmark: BenchmarkModel
    @PocketReduceMotion private var reduceMotion

    var body: some View {
        let plan = benchmark.stressRunPlan ?? benchmark.stressPlan
        let last = benchmark.stressSamples.last
        let elapsed = last?.workload.elapsed ?? 0
        let tint = PocketPage.benchmark.tint
        HStack(spacing: PocketSpacing.xl) {
            ZStack {
                ProgressRing(fraction: elapsed / plan.durationSeconds, tint: tint, lineWidth: 11)
                VStack(spacing: 2) {
                    Image(systemName: "flame.fill").font(.system(size: 30, weight: .semibold))
                        .foregroundStyle(LinearGradient(colors: [.orange, tint], startPoint: .top, endPoint: .bottom))
                        .symbolEffect(.pulse, options: .repeating, isActive: !reduceMotion && benchmark.stressRunning)
                    Text(BenchmarkFormat.duration(elapsed)).font(.title3.weight(.bold)).monospacedDigit()
                        .contentTransition(.numericText())
                }
            }
            .frame(width: 128, height: 128)
            .animation(.smooth, value: elapsed)
            VStack(alignment: .leading, spacing: PocketSpacing.m) {
                Text(benchmark.stressStopping ? "Durduruluyor…" : "Stres testi sürüyor").font(.title3.weight(.semibold))
                HStack(spacing: PocketSpacing.s) {
                    MiniBadge(text: String(localized: "Süre \(BenchmarkFormat.duration(plan.durationSeconds))"), systemImage: "timer")
                    if let celsius = last?.hottestCelsius {
                        MiniBadge(text: "\(MenuBarFormatter.number(celsius, fractionDigits: 0)) °C", systemImage: "thermometer.medium", tint: .orange)
                    }
                    if let watts = last?.powerWatts {
                        MiniBadge(text: "\(MenuBarFormatter.number(watts, fractionDigits: 0)) W", systemImage: "bolt.fill", tint: PocketTheme.power)
                    }
                    if let rpm = last?.fanRPM {
                        MiniBadge(text: "\(MenuBarFormatter.number(rpm, fractionDigits: 0)) RPM", systemImage: "fan", tint: PocketTheme.accent)
                    }
                }
                HStack(spacing: PocketSpacing.s) {
                    if plan.cpu { StepChip(category: .cpu, state: .active) }
                    if plan.gpu { StepChip(category: .gpu, state: .active) }
                    if plan.memory { StepChip(category: .memory, state: (last?.workload.memoryErrors ?? 0) > 0 ? .failed : .active) }
                }
            }
            Spacer(minLength: 0)
            ActivityPanel(kind: stressKind(plan), tint: stressTint(plan))
        }
        .padding(PocketSpacing.l)
        .background { FlowingWave(tint: tint).clipShape(RoundedRectangle(cornerRadius: PocketRadius.large, style: .continuous)) }
        .pocketCard(padding: 0)
        .accessibilityElement(children: .combine)
    }
}
