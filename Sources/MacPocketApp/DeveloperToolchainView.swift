import AppKit
import MacPocketCore
import MacPocketUI
import SwiftUI

/// Geliştirici › Araç Zinciri heading button.
struct DeveloperToolchainActions: View {
    let model: ToolchainModel

    var body: some View {
        HStack(spacing: PocketSpacing.s) {
            if model.refreshing, model.report != nil {
                ProgressView().controlSize(.small).accessibilityLabel("Yenileniyor")
            }
            Button { Task { await model.load() } } label: { Label("Yenile", systemImage: "arrow.clockwise") }
                .disabled(model.refreshing)
                .keyboardShortcut("r", modifiers: .command)
        }
    }
}

/// Geliştirici › Araç Zinciri: which Xcode and Swift a build uses, and what a new shell's PATH finds first. Read
/// only; switching Xcode needs an administrator, so the command is copied, never run.
struct DeveloperToolchainView: View {
    let model: ToolchainModel

    var body: some View {
        content
            .task { await model.load() }
            .onDisappear { model.stop() }
            .task(id: model.notice) {
                guard model.notice != nil else { return }
                try? await Task.sleep(for: .seconds(4))
                guard !Task.isCancelled else { return }
                model.notice = nil
            }
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .idle, .loading:
            HStack(spacing: PocketSpacing.s) {
                ProgressView().controlSize(.small)
                Text("Araç zinciri okunuyor…").foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .pocketCard(padding: PocketSpacing.m, radius: PocketRadius.medium)
        case .loaded(let report):
            ScrollView {
                VStack(alignment: .leading, spacing: PocketSpacing.l) {
                    if let notice = model.notice {
                        PocketMessage(notice, tone: .success).dismissible { model.notice = nil }
                    }
                    ToolchainXcodeCard(report: report, model: model)
                    ToolchainCompilerCard(report: report, model: model)
                    ToolchainCommandsCard(commands: report.commands)
                    ToolchainPathCard(path: report.path)
                    ToolchainManagersCard(managers: report.managers)
                }
                .padding(.bottom, PocketSpacing.l)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.automatic)
        }
    }
}

// MARK: - Xcode

private struct ToolchainXcodeCard: View {
    let report: ToolchainReport
    let model: ToolchainModel

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            PocketSectionHeader("Xcode", icon: "hammer") {
                if !report.xcodes.isEmpty { Text("Kurulu: \(report.xcodes.count)").monospacedDigit() }
            }
            if report.xcodes.isEmpty {
                Text("Uygulamalar klasöründe Xcode yok.").font(.callout).foregroundStyle(.secondary)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(report.xcodes.enumerated()), id: \.element.id) { index, xcode in
                        if index > 0 { Divider() }
                        ToolchainXcodeRow(xcode: xcode, isSelected: report.selectedXcode == xcode, size: model.xcodeSizes[xcode.path],
                                          model: model)
                    }
                }
                Text("Xcode değiştirmek yönetici izni ister. MacPocket komutu panoya kopyalar; Terminal’de sen çalıştırırsın.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .pocketCard()
    }
}

private struct ToolchainXcodeRow: View {
    let xcode: XcodeInstallation
    let isSelected: Bool
    let size: DeveloperStorageSize?
    let model: ToolchainModel

    var body: some View {
        HStack(alignment: .center, spacing: PocketSpacing.m) {
            Image(nsImage: PocketIconCache.icon(for: URL(fileURLWithPath: xcode.path), pointSize: PocketIconSize.compact))
                .resizable()
                .frame(width: PocketIconSize.compact, height: PocketIconSize.compact)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                HStack(spacing: PocketSpacing.s) {
                    Text(verbatim: "Xcode \(xcode.version)").font(.body.weight(.medium))
                    if let build = xcode.build { Text(verbatim: build).font(.caption.monospaced()).foregroundStyle(.secondary) }
                    if isSelected { PocketStatusBadge(text: "Seçili", systemImage: "checkmark", tone: .success) }
                }
                Text(verbatim: (xcode.path as NSString).abbreviatingWithTildeInPath)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    .help(xcode.path)
            }
            Spacer(minLength: PocketSpacing.m)
            sizeText
            Menu {
                Button("Finder’da Göster", systemImage: "folder") { model.reveal(xcode.path) }
                Button("Seçme Komutunu Kopyala", systemImage: "terminal") {
                    model.copy(xcode.selectCommand, confirmation: String(localized: "Komut kopyalandı. Terminal’e yapıştırıp çalıştır; parolanı sorar."))
                }
                .disabled(isSelected)
            } label: {
                Label("Diğer işlemler", systemImage: "ellipsis")
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .labelStyle(.iconOnly)
            .controlSize(.small)
            .fixedSize()
            .help("Diğer işlemler")
        }
        .padding(.vertical, PocketSpacing.s)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: "Xcode \(xcode.version)"))
    }

    @ViewBuilder private var sizeText: some View {
        Group {
            switch size {
            case .known(let bytes)?: Text(verbatim: pocketDiskBytes(bytes))
            case .partial(let bytes)?: Text("en az \(pocketDiskBytes(bytes))")
            case .unknown?: Text("Ölçülemedi").foregroundStyle(.tertiary)
            case nil: Text("Ölçülüyor…").foregroundStyle(.tertiary)
            }
        }
        .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
        .frame(minWidth: 72, alignment: .trailing)
    }
}

// MARK: - Compiler

private struct ToolchainCompilerCard: View {
    let report: ToolchainReport
    let model: ToolchainModel

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            PocketSectionHeader("Derleyici", icon: "swift")
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: PocketSpacing.l, verticalSpacing: PocketSpacing.s) {
                GridRow {
                    Text("Geliştirici klasörü").foregroundStyle(.secondary)
                    if let directory = report.selectedDeveloperDirectory {
                        Text(verbatim: directory).font(.callout.monospaced()).textSelection(.enabled)
                    } else {
                        Text("xcode-select ile seçilmemiş").foregroundStyle(PocketTone.warning.readableTextColor)
                    }
                }
                GridRow {
                    Text("Komut satırı araçları").foregroundStyle(.secondary)
                    commandLineTools
                }
                GridRow {
                    Text("Swift").foregroundStyle(.secondary)
                    swift
                }
            }
            .font(.callout)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .pocketCard()
    }

    @ViewBuilder private var commandLineTools: some View {
        if let tools = report.commandLineTools {
            HStack(spacing: PocketSpacing.s) {
                PocketStatusBadge(text: "Kurulu", systemImage: "checkmark", tone: .success)
                if let version = tools.version { Text(verbatim: version).font(.callout.monospaced()).foregroundStyle(.secondary) }
            }
        } else {
            HStack(spacing: PocketSpacing.s) {
                PocketStatusBadge(text: "Kurulu değil", tone: .neutral)
                Button("Kurulum Komutunu Kopyala") {
                    model.copy("xcode-select --install", confirmation: String(localized: "Komut kopyalandı. Terminal’e yapıştırıp çalıştır."))
                }
                .buttonStyle(.link)
            }
        }
    }

    @ViewBuilder private var swift: some View {
        switch report.swift {
        case .success(let version):
            HStack(spacing: PocketSpacing.s) {
                Text(verbatim: version.version).font(.callout.monospacedDigit().weight(.medium))
                if let detail = [version.build, version.target].compactMap({ $0 }).nilIfEmpty?.joined(separator: " · ") {
                    Text(verbatim: detail).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
            }
        case .failure(let problem):
            Text(verbatim: problem.localizedDescription).foregroundStyle(PocketTone.warning.readableTextColor)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private extension Array {
    var nilIfEmpty: Self? { isEmpty ? nil : self }
}

// MARK: - Commands

private struct ToolchainCommandsCard: View {
    let commands: [CommandResolution]

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            PocketSectionHeader("Komutlar", icon: "terminal")
            Text("Yeni bir kabukta bu komutların çalıştıracağı dosya, PATH sırasına göre.")
                .font(.caption).foregroundStyle(.secondary)
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: PocketSpacing.l, verticalSpacing: PocketSpacing.s) {
                ForEach(commands) { command in
                    GridRow {
                        Text(verbatim: command.command).font(.callout.monospaced().weight(.medium))
                        resolution(command)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .pocketCard()
    }

    @ViewBuilder private func resolution(_ command: CommandResolution) -> some View {
        if let path = command.path {
            HStack(spacing: PocketSpacing.s) {
                VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                    Text(verbatim: (path as NSString).abbreviatingWithTildeInPath).font(.callout.monospaced()).textSelection(.enabled)
                    if let target = command.target {
                        Text(verbatim: "→ " + (target as NSString).abbreviatingWithTildeInPath)
                            .font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                            .help(target)
                    }
                }
                if command.isSystemStub {
                    PocketStatusBadge(text: "macOS yönlendiricisi", tone: .neutral)
                        .help("Bu dosya seçili geliştirici araçlarına yönlendirir; araçlar kurulu değilse kurmayı önerir.")
                }
            }
        } else {
            Text("PATH’te bulunamadı").font(.callout).foregroundStyle(.secondary)
        }
    }
}

// MARK: - PATH

private struct ToolchainPathCard: View {
    let path: ShellPath.Analysis

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            PocketSectionHeader("PATH", icon: "list.number") {
                Text(summary).monospacedDigit()
            }
            Text("\(path.shell.rawValue) başlangıç dosyaların çalıştırılmadan okundu. Açık bir terminaldeki PATH, sonradan çalışan araçlar yüzünden farklı olabilir.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if !path.unreadableFiles.isEmpty {
                PocketMessage(String(localized: "Okunamayan başlangıç dosyaları: \(path.unreadableFiles.formatted(.list(type: .and)))"), tone: .warning)
            }
            VStack(spacing: 0) {
                ForEach(path.entries) { entry in
                    if entry.index > 0 { Divider() }
                    ToolchainPathRow(entry: entry)
                }
            }
            if !path.unread.isEmpty {
                VStack(alignment: .leading, spacing: PocketSpacing.xs) {
                    Text("Çalıştırılmadan anlaşılamayan satırlar").font(.subheadline.weight(.semibold))
                    Text("Bu satırlar PATH’i kabuk çalışırken değiştirebilir; listeye eklenmedi.")
                        .font(.caption).foregroundStyle(.secondary)
                    ForEach(path.unread) { line in
                        HStack(alignment: .firstTextBaseline, spacing: PocketSpacing.s) {
                            Text(verbatim: "\(line.file):\(line.line)").font(.caption.monospaced()).foregroundStyle(.secondary)
                            Text(verbatim: line.text).font(.caption.monospaced()).lineLimit(1).truncationMode(.tail)
                                .textSelection(.enabled)
                                .help(line.text)
                        }
                    }
                }
                .padding(.top, PocketSpacing.s)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .pocketCard()
    }

    private var summary: String {
        var parts = [String(localized: "Klasör: \(path.entries.count)")]
        if !path.duplicates.isEmpty { parts.append(String(localized: "Tekrar: \(path.duplicates.count)")) }
        if !path.missing.isEmpty { parts.append(String(localized: "Eksik: \(path.missing.count)")) }
        return parts.joined(separator: " · ")
    }
}

private struct ToolchainPathRow: View {
    let entry: ShellPath.Entry

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: PocketSpacing.m) {
            Text(verbatim: "\(entry.index + 1)").font(.caption.monospacedDigit()).foregroundStyle(.tertiary)
                .frame(minWidth: 20, alignment: .trailing)
                .accessibilityHidden(true)
            Text(verbatim: (entry.path as NSString).abbreviatingWithTildeInPath)
                .font(.callout.monospaced())
                .foregroundStyle(entry.exists && entry.duplicateOf == nil ? .primary : .secondary)
                .lineLimit(1).truncationMode(.middle)
                .textSelection(.enabled)
                .help(entry.path)
            Spacer(minLength: PocketSpacing.m)
            if let first = entry.duplicateOf {
                PocketStatusBadge(text: String(localized: "\(first + 1). sıranın tekrarı"), tone: .neutral)
                    .help("Aynı klasör PATH’te daha önce geçiyor; bu satır hiçbir şeyi değiştirmez.")
            }
            if !entry.exists {
                PocketStatusBadge(text: "Klasör yok", systemImage: "exclamationmark.triangle", tone: .warning)
            }
            Text(verbatim: source).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .padding(.vertical, PocketSpacing.xs)
        .accessibilityElement(children: .combine)
    }

    private var source: String {
        switch entry.source {
        case .system(let file): file
        case .shellFile(let file, let line): "\(file):\(line)"
        }
    }
}

// MARK: - Version managers

private struct ToolchainManagersCard: View {
    let managers: [VersionManager]

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            PocketSectionHeader("Sürüm yöneticileri", icon: "square.stack.3d.up")
            if managers.isEmpty {
                Text("Homebrew, nvm, asdf, mise, pyenv ya da rbenv bulunamadı.").font(.callout).foregroundStyle(.secondary)
            } else {
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: PocketSpacing.l, verticalSpacing: PocketSpacing.s) {
                    ForEach(managers) { manager in
                        GridRow {
                            Text(verbatim: manager.kind.name).font(.callout.weight(.medium))
                            Text(verbatim: (manager.location as NSString).abbreviatingWithTildeInPath)
                                .font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                            if manager.isInPath {
                                PocketStatusBadge(text: "PATH’te", systemImage: "checkmark", tone: .success)
                            } else {
                                PocketStatusBadge(text: "Başlangıç dosyalarında yok", tone: .neutral)
                                    .help("Kurulu ama başlangıç dosyaların klasörünü PATH’e eklemiyor ya da araç bunu kabuk çalışırken yapıyor.")
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .pocketCard()
    }
}
