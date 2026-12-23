import AppKit
import MacPocketCore
import MacPocketUI
import SwiftUI

struct UninstallPlanView: View {
    let plan: UninstallPlan
    var model: ApplicationWorkspaceModel
    @Environment(\.dismiss) private var dismiss
    @State private var selected: Set<String>
    @StateObject private var preparation: UninstallPreparationModel
    @State private var confirm = false
    /// Force-quitting and complete removal are never skippable: they use an alert without "Don't ask again".
    @State private var confirmForce = false
    @State private var forceConfirmation = false
    @State private var forceConsent = Set<ProcessIdentity>()
    @State private var confirmedSelection = Set<String>()
    @State private var pending = false
    @State private var operationError: String?
    @State private var work: Task<Void, Never>?
    @State private var processesExpanded = false
    @State private var removingEverything = false

    private var working: Bool { pending || model.busy || model.updatingToken != nil }
    private var includesApplication: Bool { selected.contains(plan.application.id) }
    private var removesHomebrewApplication: Bool { model.cask(for: plan.application) != nil && (includesApplication || removingEverything) }
    private var userDataSelected: Bool { plan.candidates.contains { $0.containsUserData && selected.contains($0.id) } }
    private var error: String? { preparation.failure ?? operationError }
    private var temporaryItems: [UninstallCandidate] { plan.candidates.filter { !$0.request.applicationBundle && !$0.containsUserData } }
    private var userDataItems: [UninstallCandidate] { plan.candidates.filter(\.containsUserData) }

    init(plan: UninstallPlan, model: ApplicationWorkspaceModel, preparation: UninstallPreparationModel? = nil) {
        self.plan = plan
        self.model = model
        _selected = State(initialValue: [plan.application.id])
        _preparation = StateObject(wrappedValue: preparation ?? model.uninstallPreparation(for: plan.application))
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: PocketSpacing.xl) {
                        processStatus.id("uninstall-status")
                        FullDiskAccessBanner(consequence: "Uygulama kapsayıcıları ve korunan klasörlerdeki veriler bulunamayabilir ve silinemeyebilir.")
                        candidateGroup(title: "Uygulama", subtitle: "Uygulama paketini kaldır.", items: plan.candidates.filter { $0.request.applicationBundle }, bulkSelection: false)
                        if !temporaryItems.isEmpty {
                            candidateGroup(title: "Önbellek ve günlükler", subtitle: "Bu uygulamaya ait geçici ve tanılama dosyaları.", items: temporaryItems)
                        }
                        if !userDataItems.isEmpty {
                            candidateGroup(title: "Kullanıcı verileri", subtitle: "Tercihler ve kişisel içerik. Bu öğeler varsayılan olarak seçilmez.", items: userDataItems)
                        }
                        DisclosureGroup("Kaldırma kapsamı") {
                            VStack(alignment: .leading, spacing: PocketSpacing.s) {
                                Text("Yalnız seçilen uygulama paketine ait süreçler kapatılır. Paylaşılan servisler ve paket dışındaki yardımcılar otomatik durdurulmaz.")
                                Text("Plan, bundle kimliğiyle ve uygulama adıyla birebir eşleşen klasörleri (uygulamaya ait App Group kapsayıcıları dahil) bulur. Yalnız üretici önekini paylaşan klasörler ve başka kurulu uygulamaların verileri eklenmez.")
                                if removesHomebrewApplication {
                                    Text("Homebrew, paketin kendi kaldırma yönergelerini de çalıştırır; bu yönergeler ek servisleri durdurabilir.")
                                }
                            }.font(.caption).foregroundStyle(.secondary).padding(.top, PocketSpacing.s)
                        }.font(.callout).foregroundStyle(.secondary)
                    }.padding(PocketSpacing.xl)
                }
                .onChange(of: error) {
                    if error != nil { processesExpanded = true; proxy.scrollTo("uninstall-status", anchor: .top) }
                }
            }
            Divider()
            footer
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .frame(minWidth: 700, idealWidth: 800, maxWidth: 1000, minHeight: 560, idealHeight: 680, maxHeight: 850)
        .interactiveDismissDisabled(working)
        .task {
            while !Task.isCancelled {
                if !pending { await preparation.refresh() }
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
            }
        }
        .onAppear { processesExpanded = error != nil }
        .onDisappear { work?.cancel(); preparation.cancel() }
        .pocketConfirmation(Text(confirmationTitle), isPresented: $confirm, skip: .removeApplicationItems) {
            Button("Vazgeç", role: .cancel) {}
            Button(confirmationAction, role: .destructive, action: execute)
        } message: { Text(confirmationMessage) }
        .alert(confirmationTitle, isPresented: $confirmForce) {
            Button("Vazgeç", role: .cancel) {}
            Button(confirmationAction, role: .destructive, action: execute)
        } message: { Text(confirmationMessage) }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: PocketSpacing.l) {
            PocketAppIcon(url: plan.application.url, size: 48)
            VStack(alignment: .leading, spacing: PocketSpacing.xs) {
                Text("Kaldırma Planı").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                Text(plan.application.name).font(.title2.weight(.semibold)).lineLimit(2)
                HStack(spacing: PocketSpacing.s) {
                    if plan.application.version != "—" { Text("Sürüm \(plan.application.version)") }
                    Text(model.cask(for: plan.application) == nil ? plan.application.channel.localizedTitle : "Homebrew")
                }.font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: PocketSpacing.m)
            if pending && !model.busy {
                Button("Beklemeyi Durdur") { work?.cancel(); preparation.cancel() }
            } else {
                Button { dismiss() } label: { Image(systemName: "xmark").frame(width: 20, height: 20) }
                    .buttonStyle(.borderless).accessibilityLabel("Kapat").help("Kapat").disabled(working)
            }
        }.padding(PocketSpacing.xl)
    }

    private var processStatus: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            HStack(alignment: .center, spacing: PocketSpacing.s) {
                if pending || !preparation.checked && error == nil { ProgressView().controlSize(.small) }
                else {
                    Image(systemName: preparation.processes.isEmpty ? "checkmark.circle" : "circle.fill")
                        .foregroundStyle(preparation.processes.isEmpty ? Color.secondary : .orange).accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 3) {
                    if pending { Text("Kapatma ve kaldırma işlemi sürüyor…").font(.callout.weight(.medium)) }
                    else if !preparation.checked { Text("Süreçler denetleniyor…").font(.callout) }
                    else if preparation.processes.isEmpty {
                        Text("Çalışan süreç bulunmadı").font(.callout.weight(.medium))
                        Text("Kaldırma başlamadan önce yeniden kontrol edilir.").font(.caption).foregroundStyle(.secondary)
                    } else {
                        Text("Önce uygulama kapatılacak").font(.callout.weight(.medium))
                        Text("Çalışan süreç sayısı: \(preparation.processes.count)").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button { Task { await preparation.refresh() } } label: { Image(systemName: "arrow.clockwise").frame(width: 24, height: 24) }
                    .buttonStyle(.borderless).help("Durumu Yenile").accessibilityLabel("Durumu Yenile").disabled(working)
            }
            if !preparation.processes.isEmpty {
                DisclosureGroup("Çalışan süreçler", isExpanded: $processesExpanded) {
                    VStack(spacing: PocketSpacing.s) {
                        ForEach(preparation.processes) { process in
                            HStack(spacing: PocketSpacing.s) {
                                Image(systemName: process.isMainApplication ? "app" : "gearshape.2").frame(width: 18).accessibilityHidden(true)
                                Text(process.name).lineLimit(1)
                                Spacer()
                                Text("PID \(String(process.pid))").monospacedDigit().foregroundStyle(.secondary)
                                if !process.canStop { Text("Elle kapatılmalı").foregroundStyle(.secondary) }
                            }.font(.caption).textSelection(.enabled)
                        }
                    }.padding(.top, PocketSpacing.s)
                }.font(.caption).foregroundStyle(.secondary)
            }
            if let error { PocketMessage(error, tone: .warning) }
            if preparation.canOfferForce {
                Button("Zorla Kapat ve Kaldır…", role: .destructive) { askForce() }
                    .buttonStyle(.borderless).disabled(working || selected.isEmpty)
            }
        }.padding(PocketSpacing.m)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: PocketRadius.medium))
    }

    private func candidateGroup(title: LocalizedStringKey, subtitle: LocalizedStringKey,
                                items: [UninstallCandidate], bulkSelection: Bool = true) -> some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                // Name matches and data another copy uses are ticked one by one, never in a group.
                let bulk = items.filter(\.isInCompleteRemoval)
                if bulkSelection, !bulk.isEmpty {
                    Button(bulk.allSatisfy { selected.contains($0.id) } ? String(localized: "Seçimi Kaldır") : String(localized: "Tümünü Seç")) {
                        let ids = Set(bulk.map(\.id))
                        if ids.isSubset(of: selected) { selected.subtract(ids) } else { selected.formUnion(ids) }
                    }.font(.caption).buttonStyle(.borderless).disabled(working)
                }
            }
            Text(subtitle).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, candidate in
                    if index > 0 { Divider().padding(.leading, 44) }
                    HStack(spacing: PocketSpacing.m) {
                        Toggle(isOn: Binding(get: { selected.contains(candidate.id) }, set: { value in
                            if value { selected.insert(candidate.id) } else { selected.remove(candidate.id) }
                        })) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(candidate.request.applicationBundle ? plan.application.name : candidate.title).font(.callout.weight(.medium))
                                Text(shortPath(candidate.request.url)).font(.caption).foregroundStyle(.secondary)
                                    .lineLimit(1).truncationMode(.middle).help(candidate.request.url.path)
                                if let ownership = ownershipNote(candidate) {
                                    Text(ownership).font(.caption).foregroundStyle(PocketTone.warning.readableTextColor)
                                        .lineLimit(2).truncationMode(.middle).fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }.toggleStyle(.checkbox).disabled(working)
                        Spacer(minLength: 0)
                        Button { NSWorkspace.shared.activateFileViewerSelecting([candidate.request.url]) } label: {
                            Image(systemName: "folder").frame(width: 28, height: 28)
                        }.buttonStyle(.borderless).help("Finder’da Göster")
                            .accessibilityLabel("\(candidate.title): Finder’da Göster").disabled(working)
                    }.padding(.horizontal, PocketSpacing.m).padding(.vertical, 10)
                }
            }.pocketCard(padding: 0, radius: PocketRadius.medium)
        }
    }

    private var footer: some View {
        HStack(alignment: .center, spacing: PocketSpacing.l) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Seçilen öğe sayısı: \(selected.count)").font(.callout.weight(.semibold)).monospacedDigit()
                Text(selectionSummary).font(.caption).foregroundStyle(userDataSelected ? PocketTone.warning.readableTextColor : .secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if plan.requiresAdministrator {
                    Text("Sistem dosyaları bulundu; silmek için yönetici parolası istenecek.").font(.caption).foregroundStyle(.secondary)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            Button("Vazgeç") { dismiss() }.keyboardShortcut(.cancelAction).disabled(working)
            Button(removalTitle, role: .destructive) { askConfirmation(force: false) }
                .disabled(selected.isEmpty || working || !preparation.checked)
            // Destructive, so not a prominent button (HIG, Buttons); the role draws it red.
            Button("Tamamen Kaldır…", role: .destructive) { askCompleteRemoval() }
                .disabled(working || !preparation.checked)
        }.controlSize(.large).padding(.horizontal, PocketSpacing.xl).padding(.vertical, PocketSpacing.l)
    }
    private var selectionSummary: String {
        if !includesApplication {
            return userDataSelected ? String(localized: "Uygulama kalacak; seçili kullanıcı verileri kaldırılacak.") : String(localized: "Uygulama yüklü kalacak.")
        }
        return userDataSelected ? String(localized: "Seçili kullanıcı verileri de kaldırılacak.") : String(localized: "Kullanıcı verisi seçilmedi.")
    }
    /// Why an item is left out of a complete removal; nil for items the bundle identifier proves are this app's.
    private func ownershipNote(_ candidate: UninstallCandidate) -> String? {
        if let copy = candidate.usedByOtherCopy {
            return String(localized: "Başka bir kopya da kullanıyor: \(shortPath(copy))")
        }
        return candidate.matchedByName ? String(localized: "Ada göre eşleşti; başka bir uygulamanın olabilir, sahibini doğrula.") : nil
    }
    private func shortPath(_ url: URL) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return url.path.hasPrefix(home + "/") ? "~" + url.path.dropFirst(home.count) : url.path
    }
    private var removalTitle: String {
        if !preparation.processes.isEmpty { return String(localized: "Kapat ve Kaldır…") }
        if removesHomebrewApplication { return String(localized: "Homebrew ile Kaldır…") }
        return String(localized: "Seçilenleri Kalıcı Sil…")
    }
    private var confirmationTitle: String {
        if forceConfirmation { return String(localized: "Zorla kapatıp kaldırmak istiyor musun?") }
        return removingEverything ? String(localized: "\(plan.application.name) tamamen kaldırılsın mı?") : String(localized: "Seçilen öğeler kaldırılsın mı?")
    }
    private var confirmationAction: String {
        if forceConfirmation { return String(localized: "Zorla Kapat ve Kaldır") }
        if removingEverything { return String(localized: "Tamamen Kaldır") }
        if !preparation.processes.isEmpty { return String(localized: "Kapat ve Devam Et") }
        if removesHomebrewApplication { return String(localized: "Homebrew ile Kaldır") }
        return String(localized: "Kalıcı Olarak Sil")
    }
    private var confirmationMessage: String {
        var files: String
        if removingEverything {
            files = String(localized: "\(plan.application.name) ve bulunan \(confirmedSelection.count - 1) ilişkili öğe, kullanıcı verileri dahil, kalıcı olarak silinecek. Bu işlem geri alınamaz.")
            let kept = plan.candidates.count - plan.completeCandidates.count
            if kept > 0 {
                files += "\n\n" + String(localized: "Ada göre eşleşen ya da başka bir kopyanın kullandığı \(kept) öğe silinmez.")
            }
        } else if removesHomebrewApplication {
            files = String(localized: "\(plan.application.name) ve paket kaydı Homebrew tarafından kaldırılır. Uygulamanın kendisi Çöp Sepeti’ne gitmeyebilir; geri almak için yeniden kurman gerekir. Seçili ilişkili dosyalar \(String(localized: "kalıcı olarak silinir")).")
        } else {
            files = String(localized: "\(plan.application.name) için \(confirmedSelection.count) öğe seçildi. Seçili kullanıcı verileri de dahil kalıcı olarak silinir; geri alınamaz.")
        }
        let closing = forceConfirmation ? String(localized: "Listelenen süreçler zorla kapatılacak. Kaydedilmemiş çalışmalar kaybolabilir. Süreç listesi değişirse yeniden onay gerekir.") :
            String(localized: "Çalışan uygulamaya önce normal çıkış isteği gönderilir. Kaydetme penceresi açılırsa yanıtla; uygulama ve yardımcıları kapanmadan dosyalar kaldırılmaz.")
        let administrator = plan.requiresAdministrator && (removingEverything || plan.candidates.contains { $0.isSystemLevel && confirmedSelection.contains($0.id) })
            ? "\n\n" + String(localized: "Sistem dosyaları için yönetici parolası istenecek.") : ""
        return closing + "\n\n" + files + administrator
    }
    private func askForce() {
        let everything = removingEverything
        askConfirmation(force: true)
        removingEverything = everything
    }
    private func askConfirmation(force: Bool) {
        removingEverything = false
        forceConfirmation = force
        confirmedSelection = selected
        forceConsent = force ? preparation.forceIdentities : []
        present(force: force)
    }
    /// One click, nothing to pick: the app and everything found for it, user data included.
    private func askCompleteRemoval() {
        removingEverything = true
        forceConfirmation = false
        confirmedSelection = plan.completeSelection
        forceConsent = []
        present(force: false)
    }
    enum Confirmation: Equatable { case alert, skippable, none }
    /// "Don't ask again" covers removing hand-picked items only. Removing the app with all of its data and
    /// force-quitting always ask, in an alert without that option.
    static func confirmation(force: Bool, everything: Bool, skipped: Bool) -> Confirmation {
        if force || everything { return .alert }
        return skipped ? .none : .skippable
    }
    private func present(force: Bool) {
        switch Self.confirmation(force: force, everything: removingEverything, skipped: PocketConfirmation.removeApplicationItems.isSkipped) {
        case .alert: confirmForce = true
        case .skippable: confirm = true
        case .none: execute()
        }
    }
    private func execute() {
        let selection = confirmedSelection, consent = forceConfirmation ? forceConsent : nil
        let everything = removingEverything
        pending = true
        operationError = nil
        work = Task { @MainActor in
            defer { pending = false; work = nil }
            guard await preparation.prepare(forceConsent: consent), !Task.isCancelled else { return }
            if await model.uninstall(plan, selected: selection, everything: everything) { dismiss() }
            else {
                operationError = [model.resultMessage, model.failure ?? String(localized: "Kaldırma tamamlanamadı.")]
                    .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n")
            }
        }
    }
}
