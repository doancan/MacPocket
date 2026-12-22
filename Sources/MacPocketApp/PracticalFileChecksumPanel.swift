import AppKit
import MacPocketCore
import MacPocketUI
import SwiftUI

/// Hashes the file the person picks or drops, a megabyte at a time on a worker task, and compares it with a pasted value.
@MainActor
final class FileChecksumModel: ObservableObject {
    enum State {
        case idle
        case hashing(name: String, fraction: Double)
        case done(name: String, FileChecksumResult)
        case failed(String)
    }

    @Published private(set) var state = State.idle
    @Published var expectedText = ""
    private var task: Task<Void, Never>?
    private var generation = UUID()

    var isHashing: Bool { if case .hashing = state { true } else { false } }

    /// Starts over with a new file; whatever was still being read is stopped first.
    func hash(_ urls: [URL]) {
        guard let url = urls.first else { return }
        cancel()
        guard urls.count == 1 else {
            state = .failed(String(localized: "Tek bir dosya seç; aynı anda birden fazla dosya özetlenmez."))
            return
        }
        let token = UUID(), name = url.lastPathComponent
        generation = token
        state = .hashing(name: name, fraction: 0)
        task = Task { [weak self] in
            let worker = Task.detached(priority: .userInitiated) { [weak self] () throws -> FileChecksumResult in
                var reportedPercent = -1
                return try FileChecksum.digests(of: url) { read, total in
                    let percent = total > 0 ? Int(min(read * 100 / total, 100)) : 100
                    guard percent != reportedPercent else { return }
                    reportedPercent = percent
                    Task { @MainActor in self?.advance(token, to: Double(percent) / 100) }
                }
            }
            let outcome: Result<FileChecksumResult, Error>
            do { outcome = .success(try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }) }
            catch { outcome = .failure(error) }
            guard let self, self.generation == token, !Task.isCancelled else { return }
            self.task = nil
            switch outcome {
            case let .success(result): self.state = .done(name: name, result)
            case let .failure(error): self.state = .failed(error.localizedDescription)
            }
        }
    }

    func cancel() {
        generation = UUID()
        task?.cancel()
        task = nil
        if isHashing { state = .idle }
    }

    func clear() {
        cancel()
        state = .idle
        expectedText = ""
    }

    private func advance(_ token: UUID, to fraction: Double) {
        guard generation == token, case let .hashing(name, current) = state, fraction > current else { return }
        state = .hashing(name: name, fraction: fraction)
    }
}

/// The Hash tool's file mode: a drop zone with Choose File…, progress while reading, the four digests and the
/// comparison with the value a download page publishes.
struct PracticalFileChecksumPanel: View {
    let copy: (String) -> Void
    @StateObject private var model = FileChecksumModel()
    @State private var dropTargeted = false

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            dropZone
            if case let .hashing(name, fraction) = model.state { progress(name: name, fraction: fraction) }
            if case let .failed(message) = model.state { PocketMessage(message, tone: .warning) }
            expectedField
            if case let .done(name, result) = model.state { report(name: name, result) }
            else if case .idle = model.state {
                Label("Dosyayı seçtiğinde özetleri burada görünür.", systemImage: "arrow.down.doc")
                    .font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 60)
            }
        }
        .onDisappear { model.cancel() }
    }

    // MARK: Input

    private var dropZone: some View {
        let shape = RoundedRectangle(cornerRadius: PocketRadius.large, style: .continuous)
        return VStack(spacing: PocketSpacing.s) {
            Image(systemName: "doc.badge.arrow.up").font(.title).foregroundStyle(.secondary).accessibilityHidden(true)
            Text("Özetini hesaplamak istediğin dosyayı buraya bırak").font(.callout).multilineTextAlignment(.center)
            Button("Dosya Seç…") { choose() }.disabled(model.isHashing)
        }
        .frame(maxWidth: .infinity, minHeight: 120).padding(PocketSpacing.m)
        .background(dropTargeted ? Color.accentColor.opacity(0.08) : Color.clear, in: shape)
        .overlay { shape.strokeBorder(dropTargeted ? Color.accentColor : Color.secondary.opacity(0.45), style: StrokeStyle(lineWidth: dropTargeted ? 2 : 1, dash: [6, 4])) }
        .dropDestination(for: URL.self) { dropped, _ in
            let urls = dropped.filter(\.isFileURL)
            model.hash(urls)
            return !urls.isEmpty
        } isTargeted: { dropTargeted = $0 }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.message = String(localized: "Özetini hesaplamak istediğin dosyayı seç")
        guard panel.runModal() == .OK else { return }
        model.hash(panel.urls)
    }

    private func progress(name: String, fraction: Double) -> some View {
        VStack(alignment: .leading, spacing: PocketSpacing.xs) {
            HStack {
                Text(verbatim: name).font(.callout).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: PocketSpacing.s)
                Text(fraction, format: .percent.precision(.fractionLength(0))).font(.callout).foregroundStyle(.secondary).monospacedDigit()
                Button("İptal Et", role: .cancel) { model.cancel() }.controlSize(.small)
            }
            ProgressView(value: fraction)
        }
        .pocketCard(padding: PocketSpacing.m)
        .accessibilityElement(children: .contain)
    }

    // MARK: Expected value

    private var expected: Result<ExpectedChecksum?, FileChecksumError> {
        do { return .success(try FileChecksum.expected(from: model.expectedText)) }
        catch let error as FileChecksumError { return .failure(error) }
        catch { return .failure(.expectedNotHex) }
    }

    private var expectedField: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.xs) {
            HStack {
                Text("Beklenen değer").font(.callout.weight(.semibold))
                Spacer(minLength: 2)
                Button { paste() } label: { Label("Panodan Al", systemImage: "clipboard") }.controlSize(.small)
            }
            TextField("Sayfada yayımlanan özeti yapıştır", text: $model.expectedText)
                .font(.system(.callout, design: .monospaced)).pocketRoundedTextField()
                .accessibilityLabel("Beklenen değer")
            if case let .failure(error) = expected { PocketMessage(error.localizedDescription, tone: .warning) }
            else if case let .done(_, result) = model.state, case let .success(.some(value)) = expected { verdict(value, result) }
            else {
                Text("SHA-256 değeri olduğu gibi yapıştırılabilir; “özet  dosya adı” satırı da olur. Büyük küçük harf fark etmez.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder private func verdict(_ value: ExpectedChecksum, _ result: FileChecksumResult) -> some View {
        if result.changedWhileReading {
            PocketMessage("Dosya okunurken değiştiği için karşılaştırma yapılmadı. Dosyayı yeniden seç.", tone: .warning)
        } else {
            switch FileChecksum.verdict(value, for: result) {
            case let .match(algorithm):
                PocketMessage("Eşleşiyor: dosyanın \(algorithm.title) özeti yapıştırdığın değerle aynı.", tone: .success)
            case let .mismatch(algorithm):
                PocketMessage("Eşleşmiyor: dosyanın \(algorithm.title) özeti yapıştırdığın değerden farklı. Dosya eksik inmiş veya değiştirilmiş olabilir.", tone: .critical)
            }
        }
    }

    private func paste() {
        guard let text = NSPasteboard.general.string(forType: .string) else {
            PocketToast.show(String(localized: "Panoda metin yok."), symbol: "clipboard")
            return
        }
        model.expectedText = String(text.prefix(1_000))
    }

    // MARK: Digests

    @ViewBuilder private func report(name: String, _ result: FileChecksumResult) -> some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            Text("Sonuç").font(.headline).accessibilityAddTraits(.isHeader)
            Text(verbatim: name + " · " + ByteCountFormatter.string(fromByteCount: result.byteCount, countStyle: .file))
                .font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            if result.followedSymlink {
                Text("Bu bir sembolik bağlantı; hedef dosyanın özeti hesaplandı.").font(.callout).foregroundStyle(.secondary)
            }
            if result.changedWhileReading {
                PocketMessage("Dosya okunurken değişti; aşağıdaki değerler güvenilir değil. Dosya sabitlendikten sonra yeniden seç.", tone: .warning)
            }
            VStack(alignment: .leading, spacing: PocketSpacing.m) {
                ForEach(ChecksumAlgorithm.allCases.filter { !$0.isLegacy }.reversed()) { digestRow($0, result) }
                Divider()
                Text("Eski (doğrulama için)").font(.callout.weight(.semibold))
                Text("MD5 ve SHA-1 güvenli değildir; yalnız sayfa başka değer yayımlamıyorsa karşılaştırmak için kullan.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                ForEach(ChecksumAlgorithm.allCases.filter(\.isLegacy).reversed()) { digestRow($0, result) }
            }
            .pocketCard(padding: PocketSpacing.m)
        }
    }

    private func digestRow(_ algorithm: ChecksumAlgorithm, _ result: FileChecksumResult) -> some View {
        let digest = result.digests[algorithm] ?? ""
        return VStack(alignment: .leading, spacing: PocketSpacing.xs) {
            HStack {
                Text(verbatim: algorithm.title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Spacer(minLength: 2)
                Button { copy(digest) } label: { Label("Kopyala", systemImage: "doc.on.doc") }
                    .controlSize(.small).accessibilityLabel(Text("\(algorithm.title) özetini kopyala"))
            }
            Text(verbatim: digest).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .contain)
    }
}
