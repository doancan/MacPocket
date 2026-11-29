import MacPocketCore
import SwiftUI

/// Hızlı: the Safe rows of Derin Tarama's model, with one button. It scans only what can be Safe, and removal
/// goes through the same confirmation (every command, administrator prompt, busy apps, Touch ID).
struct QuickCleanView: View {
    @State private var model: SystemDataViewModel
    @PocketReduceMotion private var reduceMotion

    init(model: SystemDataViewModel) { _model = State(initialValue: model) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PocketSpacing.l) {
                FullDiskAccessBanner(consequence: "Mail ekleri ve uygulama kapsayıcıları gibi korunan klasörler taranamaz ve silinemez.")
                if case .scanning(let text) = model.phase {
                    SystemDataScanStatus(text: text, progress: model.scanProgress, found: model.items.count) { model.cancelScan() }
                }
                if let message = model.statusMessage { PocketMessage(message) }
                if let error = model.errorMessage { PocketMessage(error, error: true) }
                if model.report == nil, !model.isScanning, model.items.isEmpty {
                    PocketEmptyState(title: "Önbellekleri ve artıkları saniyeler içinde bul", systemImage: "sparkles",
                                     detail: "Yalnız uygulamaların kendisinin yeniden oluşturduğu yerlere bakar; hiçbir şeyi onayın olmadan silmez.") {
                        Button("Tara") { model.startScan(scope: .quick) }.buttonStyle(.pocketPrimary)
                    }
                } else if !model.isScanning {
                    let cleanable = model.cleanableNow
                    QuickCleanSummary(model: model, cleanable: cleanable)
                    ForEach(model.safeGroups, id: \.group) { entry in
                        QuickCleanGroup(group: entry.group, items: entry.items, bytes: entry.bytes, cleanable: Set(cleanable.map(\.id)))
                    }
                    if let trash = model.trashItem { trashLine(trash) }
                }
            }
            .padding(.bottom, PocketSpacing.l)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let preview = model.pendingPreview {
                SystemDataConfirmation(preview: preview, problem: model.confirmationProblem, onCancel: { model.cancelRemoval() }) { Task { await model.confirmRemoval() } }
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.22), value: model.pendingPreview?.id)
        .task { await model.restoreLastReport() }
    }

    private func trashLine(_ trash: SystemDataItem) -> some View {
        HStack(spacing: PocketSpacing.m) {
            Image(systemName: SystemDataGroup.trash.symbol).foregroundStyle(Color.readableSecondary).frame(width: 22)
            Text("Çöp Kutusu").font(.body.weight(.medium))
            InfoButton(text: String(localized: "Çöp’tekiler geri gelmez, bu yüzden güvenli temizliğe hiç katılmaz; ayrıca ve her zaman kalıcı olarak boşaltılır."))
            Spacer()
            Text(verbatim: pocketDiskBytes(trash.sizeBytes)).monospacedDigit()
            Button("Boşalt…") { model.emptyTrash() }.disabled(model.removing)
        }
        .pocketCard(padding: PocketSpacing.m)
    }
}

/// "X güvenle temizlenebilir" and the one button. The number is what the button removes.
private struct QuickCleanSummary: View {
    let model: SystemDataViewModel
    let cleanable: [SystemDataItem]

    var body: some View {
        let bytes = cleanable.reduce(Int64(0)) { $0 + $1.sizeBytes }
        HStack(alignment: .firstTextBaseline, spacing: PocketSpacing.s) {
            Text(verbatim: pocketDiskBytes(bytes)).font(.title2.weight(.bold)).monospacedDigit()
            Text("güvenle temizlenebilir").font(.headline).lineLimit(1)
            Text("\(cleanable.count) kalem").font(.callout).foregroundStyle(Color.readableSecondary).monospacedDigit()
            SafetyLegendInfo()
            Spacer(minLength: PocketSpacing.m)
            if model.needsRescanBeforeCleaning {
                // The heading says how old the results are; one tap waits for fresh ones.
                Button { model.startScan(scope: .quick) } label: { Label("Yeniden Tara", systemImage: "arrow.clockwise") }
                    .buttonStyle(.pocketPrimary)
                    .disabled(model.removing)
                    .help("Sonuçlar bir günden eski; temizlemeden önce yeniden tara.")
            } else {
                Button { model.cleanSafeNow() } label: { Label("Güvenlileri Temizle…", systemImage: "sparkles") }
                    .buttonStyle(.pocketPrimary)
                    .disabled(cleanable.isEmpty || model.removing || model.pendingPreview != nil)
            }
        }
        .pocketCard(padding: PocketSpacing.m)
        .accessibilityElement(children: .contain)
    }
}

/// One group of Safe rows, folded to its total until opened.
private struct QuickCleanGroup: View {
    let group: SystemDataGroup
    let items: [SystemDataItem]
    let bytes: Int64
    /// Rows the button removes now; the others need a password or wait for their app.
    let cleanable: Set<String>
    @State private var expanded = false
    @PocketReduceMotion private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) { expanded.toggle() }
            } label: {
                HStack(spacing: PocketSpacing.m) {
                    Image(systemName: "chevron.right").font(.caption.weight(.bold)).rotationEffect(.degrees(expanded ? 90 : 0))
                        .foregroundStyle(Color.readableSecondary).frame(width: 12)
                    Image(systemName: group.symbol).foregroundStyle(PocketTheme.accent).frame(width: 22)
                    Text(group.localizedTitle).font(.headline)
                    Text("\(items.count)").font(.caption).foregroundStyle(Color.readableSecondary)
                    Spacer()
                    Text(verbatim: pocketDiskBytes(bytes)).font(.headline).monospacedDigit()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(verbatim: "\(group.localizedTitle), \(pocketDiskBytes(bytes))"))
            .accessibilityHint(Text(expanded ? "Daralt" : "Genişlet"))
            if expanded {
                Divider().padding(.vertical, PocketSpacing.s)
                ForEach(items) { item in
                    HStack(spacing: PocketSpacing.s) {
                        Text(verbatim: item.title).lineLimit(1).truncationMode(.middle)
                        InfoButton(text: item.detail)
                        if !cleanable.contains(item.id) {
                            MiniBadge(text: String(localized: "Atlanır"), systemImage: "pause.circle")
                                .help("Parola istiyor veya uygulaması açık; tek dokunuşa katılmaz. Derin Tarama’dan seçebilirsin.")
                        }
                        Spacer()
                        Text(verbatim: pocketDiskBytes(item.sizeBytes)).font(.callout).foregroundStyle(Color.readableSecondary).monospacedDigit()
                    }
                    .padding(.vertical, PocketSpacing.xxs)
                }
            }
        }
        .pocketCard(padding: PocketSpacing.m)
    }
}
