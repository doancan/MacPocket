import Darwin
import Foundation

public struct SystemDataShrinkProgress: Sendable, Equatable {
    public let filesDone: Int
    public let filesTotal: Int
    public let savedBytes: Int64
    public var fraction: Double { filesTotal > 0 ? min(1, Double(filesDone) / Double(filesTotal)) : 1 }
}

public struct SystemDataShrinkResult: Sendable, Equatable {
    public let beforeBytes: Int64
    public let afterBytes: Int64
    public let filesCompressed: Int
    /// Files left alone: shared with something outside the folder, cloned, too small, already compressed,
    /// fresh, not compressible.
    public let filesSkipped: Int
    public let cancelled: Bool
    /// Why the run stopped after some files were already compressed; those stay compressed and are counted here.
    public let stoppedBy: SystemDataShrinkError?
    public var savedBytes: Int64 { max(0, beforeBytes - afterBytes) }
}

public struct SystemDataShrinkEstimate: Sendable, Equatable {
    public let candidateFiles: Int
    public let candidateBytes: Int64
    public let sharedFiles: Int
    /// Extrapolated from compressing a sample of the real files, in a scratch folder.
    public let estimatedSavedBytes: Int64
    public let estimatedSeconds: Double
    public let sampleRatio: Double
}

public enum SystemDataShrinkError: Error, LocalizedError, Equatable {
    case notAFolder
    case busy([String])
    case notEnoughSpace
    case nothingToShrink
    case verificationFailed(String)
    case toolFailed(String)
    /// The compressed copy could not take the file's place and everything was put back.
    case notReplaced(path: String, reason: String)
    /// Some names of a hard-linked file kept the compressed copy: replacing the others failed, and so did undoing it.
    /// `savedMeanwhile` are files other programs saved under such a name at that moment, now under a name of their own.
    case split([String], savedMeanwhile: [String] = [])
    /// Files other programs saved under a name while it was being replaced, now under a name of their own.
    case savedMeanwhile([String])

    public var errorDescription: String? {
        switch self {
        case .notAFolder: String(localized: "Küçültülecek öğe bir klasör olmalı.")
        case .busy(let tools): String(localized: "\(tools.joined(separator: ", ")) bu klasörde çalışıyor; iş bitince tekrar dene.")
        case .notEnoughSpace: String(localized: "En büyük dosyanın sıkıştırılmış kopyası için bile yeterli boş alan yok.")
        case .savedMeanwhile(let paths): String(localized: "Küçültme sırasında başka bir uygulama dosyayı kaydetti; işlem durduruldu. Onun kaydettiği sürüm burada duruyor: \(paths.joined(separator: ", "))")
        case .nothingToShrink: String(localized: "Bu klasörde sıkıştırılabilecek uygun dosya bulunmadı (hepsi küçük, zaten sıkıştırılmış, başka yerlerle paylaşımlı veya çok yeni).")
        case .verificationFailed(let detail): String(localized: "Sıkıştırılmış kopya doğrulanamadı; işlem durduruldu ve o dosya olduğu gibi duruyor. \(detail)")
        case .toolFailed(let detail): String(localized: "Sıkıştırma aracı başarısız oldu: \(detail)")
        case .notReplaced(let path, let reason): String(localized: "Sıkıştırılmış kopya yerine konamadı; işlem durduruldu ve dosya olduğu gibi duruyor: \(path) (\(reason))")
        case .split(let paths, let savedMeanwhile):
            String(localized: "Birden fazla adı olan bir dosya yarıda kaldı ve geri alınamadı. İçeriği eksiksiz, ama şu adlar artık ayrı bir kopya: \(paths.joined(separator: ", "))")
                + (savedMeanwhile.isEmpty ? "" : " " + String(localized: "Bu sırada başka bir uygulamanın kaydettiği yeni sürüm burada duruyor: \(savedMeanwhile.joined(separator: ", "))"))
        }
    }
}

/// "Shrink instead of delete": stores files compressed, the way macOS stores its own (transparent APFS
/// compression). Nothing is deleted and every path keeps working.
///
/// Works in place, one file at a time, so it needs room for one compressed copy, not for the whole folder.
/// Each file is compressed to a hidden sibling with `ditto --hfsCompression --noclone` (`--noclone`: without
/// it ditto clones on APFS and nothing is compressed), compared with the original (content, attributes and the
/// names of its extended attributes, all of which the copy must have), checked for changes made meanwhile and only then put in place. Hard links inside the folder are kept: every name of the file is
/// repointed at the one compressed copy, or none is. Files with a link or clone outside the folder are left alone,
/// because compressing them would only duplicate their blocks.
public actor SystemDataShrinker {
    public typealias CommandRunner = @Sendable (_ executable: String, _ arguments: [String]) async -> (status: Int32, message: String)

    /// Exchanges what two names on one volume point to, in one step; returns 0 or an `errno` code.
    public typealias NameSwapper = @Sendable (_ first: String, _ second: String) -> Int32

    public static let minimumFileBytes: Int64 = 65_536
    public static let spaceMargin: Int64 = 200_000_000
    /// Files modified more recently than this are skipped: they are probably being written.
    public static let quietSeconds: TimeInterval = 600
    static let temporaryMarker = ".mpshrink-"
    static let temporaryTokenLength = 8
    /// The longest name the hidden copy adds to a file's name: "." before it, then the marker, "l" (for a hard
    /// link's copy; "x" for a name set aside) and the token after it.
    static let temporaryNameOverhead = 1 + temporaryMarker.utf8.count + 1 + temporaryTokenLength
    /// `--norsrc` with `--extattr --acl --qtn`: by default ditto takes a file named `._name` for an AppleDouble
    /// companion and writes nothing, so such files could never be compressed. A resource fork is not copied in
    /// this mode; a file that has one fails the extended-attribute check and is left alone.
    static let dittoArguments = ["--hfsCompression", "--noclone", "--norsrc", "--extattr", "--acl", "--qtn"]

    private let run: CommandRunner
    private let availableBytes: @Sendable (URL) -> Int64?
    private let busyTools: @Sendable (String) -> [String]
    private let now: @Sendable () -> Date
    private let concurrency: Int
    private let swapNames: NameSwapper

    public init(run: @escaping CommandRunner = SystemDataShrinker.liveRunner,
                availableBytes: @escaping @Sendable (URL) -> Int64? = { url in
                    (try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage
                },
                busyTools: @escaping @Sendable (String) -> [String] = { BuildActivity.runningTools(under: $0) },
                now: @escaping @Sendable () -> Date = { Date() }, concurrency: Int = 4,
                swapNames: @escaping NameSwapper = SystemDataShrinker.liveSwap) {
        self.run = run
        self.availableBytes = availableBytes
        self.busyTools = busyTools
        self.now = now
        self.concurrency = max(1, concurrency)
        self.swapNames = swapNames
    }

    public static let liveSwap: NameSwapper = { first, second in
        exchangeNames(first, second) { renamex_np($0, $1, UInt32(RENAME_SWAP)) == 0 ? 0 : errno }
    }

    /// Swaps with `swap`, or on a volume that cannot (Mac OS Extended) with a link and renames. `second` always
    /// exists there too, and what it held comes out under `first`; only a file saved under `second` between the link
    /// and the rename right after it is replaced unseen.
    static func exchangeNames(_ first: String, _ second: String, swap: NameSwapper) -> Int32 {
        let code = swap(first, second)
        guard code == ENOTSUP else { return code }
        let folder = (first as NSString).deletingLastPathComponent
        let aside = "\(folder)/.\((second as NSString).lastPathComponent)\(temporaryMarker)x\(UUID().uuidString.prefix(temporaryTokenLength))"
        guard link(second, aside) == 0 else { return errno }
        guard rename(first, second) == 0 else {
            let code = errno
            unlink(aside)
            return code
        }
        guard rename(aside, first) == 0 else {
            let code = errno
            // Back as it was; if that fails too, both files are still on disk.
            _ = rename(aside, second)
            return code
        }
        return 0
    }

    public static let liveRunner: CommandRunner = { executable, arguments in
        do {
            let result = try await BoundedProcess.run(executable, arguments, timeout: 600)
            return (result.status, result.errorOutput.trimmingCharacters(in: .whitespacesAndNewlines))
        } catch { return (1, error.localizedDescription) }
    }

    // MARK: Planning

    struct Candidate: Sendable {
        let paths: [String]
        let inode: UInt64
        let size: Int64
        let blocksBytes: Int64
        let modified: Int64
    }

    struct Plan: Sendable {
        var candidates: [Candidate] = []
        var totalAllocated: Int64 = 0
        var skipped = 0
        var shared = 0
        var leftovers: [String] = []
    }

    /// Walks the folder once and decides, per file (per inode), whether it can be compressed.
    func plan(for root: String) async -> Plan {
        let cutoff = now().timeIntervalSince1970 - Self.quietSeconds
        return await Task.detached(priority: .utility) { Self.planSync(root: root, quietCutoff: cutoff) }.value
    }

    private struct Group { var paths: [String] = []; var links: UInt16 = 0; var size: Int64 = 0; var blocks: Int64 = 0; var modified: Int64 = 0 }

    private static func planSync(root: String, quietCutoff: TimeInterval) -> Plan {
        var groups: [FileObjectKey: Group] = [:]
        var plan = Plan()
        TreeWalker.walk(root) { entry in
            guard entry.kind == .file else { return .proceed }
            if let name = entry.path.split(separator: "/").last, name.hasPrefix("."), name.contains(temporaryMarker),
               Double(entry.modified) < quietCutoff - 3_000 { plan.leftovers.append(entry.path); return .proceed }
            let key = FileObjectKey(device: entry.device, inode: entry.inode)
            var group = groups[key] ?? Group()
            group.paths.append(entry.path)
            group.links = entry.links
            group.size = entry.logicalBytes
            group.blocks = entry.allocatedBytes
            group.modified = entry.modified
            groups[key] = group
            return .proceed
        }
        for (key, group) in groups {
            plan.totalAllocated += group.blocks
            guard group.size >= minimumFileBytes else { plan.skipped += 1; continue }
            guard group.paths.count == Int(group.links) else { plan.shared += group.paths.count; plan.skipped += 1; continue }
            guard Double(group.modified) < quietCutoff else { plan.skipped += 1; continue }
            // No room for the hidden copy's longer name next to the file.
            guard group.paths.allSatisfy(leavesRoomForCopyName) else { plan.skipped += 1; continue }
            var info = stat()
            guard lstat(group.paths[0], &info) == 0,
                  info.st_flags & (UInt32(UF_COMPRESSED) | UInt32(UF_IMMUTABLE) | UInt32(SF_IMMUTABLE)) == 0 else { plan.skipped += 1; continue }
            if (cloneReferenceCount(group.paths[0]) ?? 1) > 1 { plan.shared += group.paths.count; plan.skipped += 1; continue }
            plan.candidates.append(Candidate(paths: group.paths.sorted(), inode: key.inode, size: group.size, blocksBytes: group.blocks, modified: group.modified))
        }
        plan.candidates.sort { $0.blocksBytes != $1.blocksBytes ? $0.blocksBytes > $1.blocksBytes : $0.paths[0] < $1.paths[0] }
        return plan
    }

    /// APFS and ditto take a name of at most 255 UTF-16 units, counted in the form the name is stored in (a
    /// decomposed "ş" is two), not in bytes.
    static func leavesRoomForCopyName(_ path: String) -> Bool {
        (path as NSString).lastPathComponent.utf16.count + temporaryNameOverhead <= Int(NAME_MAX)
    }

    /// How many files share this file's data blocks through APFS cloning (1 means only this one).
    static func cloneReferenceCount(_ path: String) -> UInt32? {
        struct Reply { var length: UInt32 = 0; var count: UInt32 = 0 }
        var list = attrlist()
        list.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
        list.forkattr = attrgroup_t(ATTR_CMNEXT_CLONE_REFCNT)
        var reply = Reply()
        let status = getattrlist(path, &list, &reply, MemoryLayout<Reply>.size, UInt32(FSOPT_ATTR_CMN_EXTENDED | FSOPT_NOFOLLOW))
        return status == 0 ? reply.count : nil
    }

    // MARK: Estimate

    /// Compresses a sample of the real files in a scratch folder and extrapolates; changes nothing in the
    /// folder.
    public func estimate(folder path: String) async throws -> SystemDataShrinkEstimate {
        try validate(folder: path)
        let plan = await self.plan(for: path)
        guard !plan.candidates.isEmpty else { throw SystemDataShrinkError.nothingToShrink }
        var sample: [Candidate] = []
        var sampled: Int64 = 0
        var generator = SeededGenerator(seed: UInt64(plan.candidates.count) &* 2_654_435_761)
        for candidate in plan.candidates.shuffled(using: &generator) where sampled < 192_000_000 && sample.count < 64 {
            guard candidate.size <= 64_000_000 else { continue }
            sample.append(candidate)
            sampled += candidate.blocksBytes
        }
        if sample.isEmpty, let smallest = plan.candidates.min(by: { $0.size < $1.size }) { sample = [smallest]; sampled = smallest.blocksBytes }
        let scratch = FileManager.default.temporaryDirectory.appending(path: "mp-shrink-estimate-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let started = Date()
        var savedSample: Int64 = 0
        for (index, candidate) in sample.enumerated() {
            let destination = scratch.appending(path: "s\(index)").path
            guard await run("/usr/bin/ditto", Self.dittoArguments + [candidate.paths[0], destination]).status == 0 else { continue }
            var after = stat()
            if lstat(destination, &after) == 0 { savedSample += max(0, candidate.blocksBytes - Int64(after.st_blocks) * 512) }
        }
        let elapsed = max(0.05, Date().timeIntervalSince(started))
        let ratio = sampled > 0 ? Double(savedSample) / Double(sampled) : 0
        let candidateBytes = plan.candidates.reduce(Int64(0)) { $0 + $1.blocksBytes }
        let throughput = Double(sampled) / elapsed * Double(concurrency)
        return SystemDataShrinkEstimate(candidateFiles: plan.candidates.count, candidateBytes: candidateBytes, sharedFiles: plan.shared,
                                        estimatedSavedBytes: Int64(Double(candidateBytes) * ratio),
                                        estimatedSeconds: throughput > 0 ? Double(candidateBytes) / throughput : 0, sampleRatio: ratio)
    }

    // MARK: Shrink

    private func validate(folder path: String) throws {
        let folder = URL(fileURLWithPath: path, isDirectory: true)
        guard let identity = try? FileIdentity.read(folder), identity.isDirectory, !identity.isSymbolicLink,
              existingCanonicalPath(folder) == path else { throw SystemDataShrinkError.notAFolder }
    }

    /// - Parameter guardRoot: where build tools are looked for (the project); defaults to the folder's parent.
    public func shrink(folder path: String, guardRoot: String? = nil,
                       progress: @escaping @Sendable (SystemDataShrinkProgress) -> Void = { _ in }) async throws -> SystemDataShrinkResult {
        try validate(folder: path)
        let busy = busyTools(guardRoot ?? URL(fileURLWithPath: path).deletingLastPathComponent().path)
        guard busy.isEmpty else { throw SystemDataShrinkError.busy(busy) }

        let plan = await self.plan(for: path)
        for leftover in plan.leftovers { try? FileManager.default.removeItem(atPath: leftover) }
        guard !plan.candidates.isEmpty else { throw SystemDataShrinkError.nothingToShrink }
        let largest = plan.candidates.map(\.blocksBytes).max() ?? 0
        if let available = availableBytes(URL(fileURLWithPath: path)), available < largest * 2 + Self.spaceMargin { throw SystemDataShrinkError.notEnoughSpace }

        let total = plan.candidates.count
        let concurrency = self.concurrency
        let tally = await withTaskGroup(of: Outcome.self, returning: Tally.self) { group in
            var tally = Tally(skipped: plan.skipped)
            var iterator = plan.candidates.makeIterator()
            func addNext() {
                guard !Task.isCancelled, tally.problem == nil, let next = iterator.next() else { return }
                group.addTask { await self.compress(next) }
            }
            for _ in 0..<concurrency { addNext() }
            while let outcome = await group.next() {
                tally.done += 1
                switch outcome {
                case .saved(let bytes): tally.saved += bytes
                tally.compressed += 1
                case .skipped: tally.skipped += 1
                case .failed(let error): tally.note(error)
                }
                progress(SystemDataShrinkProgress(filesDone: tally.done, filesTotal: total, savedBytes: tally.saved))
                addNext()
            }
            tally.cancelled = Task.isCancelled
            return tally
        }
        // Nothing was saved, so the failure is the whole answer.
        if let problem = tally.problem, tally.compressed == 0 { throw problem }
        return SystemDataShrinkResult(beforeBytes: plan.totalAllocated, afterBytes: max(0, plan.totalAllocated - tally.saved), filesCompressed: tally.compressed,
                                      filesSkipped: tally.skipped, cancelled: tally.cancelled, stoppedBy: tally.problem)
    }

    private struct Tally: Sendable {
        var saved: Int64 = 0
        var compressed = 0
        var skipped = 0
        var done = 0
        var problem: SystemDataShrinkError?
        var cancelled = false

        /// The first problem is the one reported, except that files left split or saved meanwhile are never hidden.
        mutating func note(_ error: SystemDataShrinkError) {
            switch (problem, error) {
            case (.split(let names, let files), .split(let moreNames, let moreFiles)):
                problem = .split(names + moreNames, savedMeanwhile: files + moreFiles)
            case (.split(let names, let files), .savedMeanwhile(let more)): problem = .split(names, savedMeanwhile: files + more)
            case (.savedMeanwhile(let files), .split(let names, let more)): problem = .split(names, savedMeanwhile: files + more)
            case (.savedMeanwhile(let files), .savedMeanwhile(let more)): problem = .savedMeanwhile(files + more)
            case (_, .split), (_, .savedMeanwhile), (nil, _): problem = error
            default: break
            }
        }
    }

    enum Outcome: Sendable {
        case saved(Int64)
        case skipped
        case failed(SystemDataShrinkError)
    }

    /// One file (all the names of one inode): compress, verify, replace. Never leaves a partial file behind.
    func compress(_ candidate: Candidate) async -> Outcome {
        let source = candidate.paths[0]
        let directory = (source as NSString).deletingLastPathComponent
        let name = (source as NSString).lastPathComponent
        let token = UUID().uuidString.prefix(Self.temporaryTokenLength)
        let temporary = directory + "/." + name + Self.temporaryMarker + token
        // Hidden names that hold the copy; `discardHiddenNames` takes over once a name was swapped.
        var staged = [StagedName(hidden: temporary, name: source)]
        defer { for entry in staged { unlink(entry.hidden) } }

        var before = stat()
        guard lstat(source, &before) == 0, before.st_ino == candidate.inode, Int64(before.st_size) == candidate.size,
              Int64(before.st_mtimespec.tv_sec) == candidate.modified, Int(before.st_nlink) == candidate.paths.count else { return .skipped }

        let copied = await run("/usr/bin/ditto", Self.dittoArguments + [source, temporary])
        // Stopping ends the tool as well; that is not a failure of the tool.
        guard !Task.isCancelled else { return .skipped }
        guard copied.status == 0 else { return FileManager.default.fileExists(atPath: source) ? .failed(.toolFailed(copied.message)) : .skipped }
        var after = stat()
        guard lstat(temporary, &after) == 0, after.st_flags & UInt32(UF_COMPRESSED) != 0 else { return .skipped }   // not compressible
        let saved = Int64(before.st_blocks - after.st_blocks) * 512
        guard saved >= max(Self.minimumFileBytes, candidate.blocksBytes / 10) else { return .skipped }

        guard after.st_size == before.st_size, after.st_mode == before.st_mode, after.st_mtimespec.tv_sec == before.st_mtimespec.tv_sec else {
            return .failed(.verificationFailed("attributes of \(source)"))
        }
        do {
            guard try Self.contentsMatch(source, temporary, size: candidate.size) else { return .failed(.verificationFailed("content of \(source)")) }
        } catch { return .skipped }   // stopped while comparing: the original stays
        // A file whose resource fork or other attribute the copy did not get stays as it is. The copy may carry
        // more (macOS adds com.apple.provenance to files the app writes), never less.
        guard Self.copyKeepsAttributes(original: Self.attributeNames(source), copy: Self.attributeNames(temporary)) else { return .skipped }

        var recheck = stat()
        guard lstat(source, &recheck) == 0, recheck.st_ino == before.st_ino, recheck.st_size == before.st_size,
              recheck.st_mtimespec.tv_sec == before.st_mtimespec.tv_sec, recheck.st_mtimespec.tv_nsec == before.st_mtimespec.tv_nsec,
              recheck.st_nlink == before.st_nlink else { return .skipped }   // changed while compressing: keep the original

        // Every other name of the same file has to point at the new copy, so hard links inside the folder survive.
        // The links are made before anything is replaced: where one cannot be made, the file stays as it is.
        for other in candidate.paths.dropFirst() {
            let link = (other as NSString).deletingLastPathComponent + "/." + (other as NSString).lastPathComponent + Self.temporaryMarker + "l" + token
            guard Darwin.link(temporary, link) == 0 else { return .skipped }
            staged.append(StagedName(hidden: link, name: other))
        }
        let original = FileState(before), copy = FileState(after)
        let problem = replaceAll(staged, original: original, copy: copy)
        let savedMeanwhile = discardHiddenNames(staged, original: original, copy: copy)
        staged = []
        guard savedMeanwhile.isEmpty else {
            guard case .split(let names, _) = problem else { return .failed(.savedMeanwhile(savedMeanwhile)) }
            return .failed(.split(names, savedMeanwhile: savedMeanwhile))
        }
        return problem.map(Outcome.failed) ?? .saved(saved)
    }

    /// A name of the file and the hidden name beside it that holds the compressed copy.
    private struct StagedName {
        let hidden: String
        let name: String
    }

    /// Tells one file from another, and from itself after its content was changed in place.
    private struct FileState: Equatable {
        let inode: ino_t, size: off_t, seconds: Int, nanoseconds: Int

        init(_ info: stat) {
            inode = info.st_ino
            size = info.st_size
            seconds = info.st_mtimespec.tv_sec
            nanoseconds = info.st_mtimespec.tv_nsec
        }

        init?(at path: String) {
            var info = stat()
            guard lstat(path, &info) == 0 else { return nil }
            self.init(info)
        }
    }

    /// Puts the copy in place under every name, or under none. Each step swaps a name with its hidden one, so the
    /// original stays on disk until all names are done and a step is undone by the same swap.
    private func replaceAll(_ staged: [StagedName], original: FileState, copy: FileState) -> SystemDataShrinkError? {
        for (index, entry) in staged.enumerated() {
            let code = swapNames(entry.hidden, entry.name)
            // What came out has to be the original; anything else was saved there by another program meanwhile.
            let replacedMeanwhile = code == 0 && FileState(at: entry.hidden) != original
            guard code != 0 || replacedMeanwhile else { continue }
            var separate: [String] = []
            for changed in staged[..<(replacedMeanwhile ? index + 1 : index)].reversed() {
                // A name another program saved anew, or changed in place, is left to it.
                guard let held = FileState(at: changed.name), held.inode == copy.inode else { continue }
                if held != copy || swapNames(changed.hidden, changed.name) != 0 { separate.append(changed.name) }
            }
            guard separate.isEmpty else { return .split(separate.sorted()) }
            return .notReplaced(path: entry.name, reason: String(cString: strerror(replacedMeanwhile ? EBUSY : code)))
        }
        return nil
    }

    /// Deletes the hidden names that hold the original or the copy. Anything else came from another program: unless
    /// it is still there under a name of its own, it gets one. Returns those files.
    private func discardHiddenNames(_ staged: [StagedName], original: FileState, copy: FileState) -> [String] {
        var named = Set(staged.compactMap { FileState(at: $0.name)?.inode })
        var kept: [String] = []
        for entry in staged {
            guard let held = FileState(at: entry.hidden) else { continue }
            if held == original || held == copy || named.contains(held.inode) {
                unlink(entry.hidden)
            } else {
                kept.append(giveOwnName(entry))
                named.insert(held.inode)
            }
        }
        return kept
    }

    /// Moves another program's file from the hidden name to a visible free one beside its place. Returns where it is.
    private func giveOwnName(_ entry: StagedName) -> String {
        let place = URL(fileURLWithPath: entry.name)
        let base = place.deletingPathExtension().path, suffix = place.pathExtension.isEmpty ? "" : "." + place.pathExtension
        for number in 2...99 {
            let target = "\(base) (\(number))\(suffix)"
            if renamex_np(entry.hidden, target, UInt32(RENAME_EXCL)) == 0 { return target }
            guard errno == EEXIST else { return entry.hidden }
        }
        // A later run takes an old hidden name for a leftover of its own.
        let target = "\(base) (\(UUID().uuidString.prefix(Self.temporaryTokenLength)))\(suffix)"
        return renamex_np(entry.hidden, target, UInt32(RENAME_EXCL)) == 0 ? target : entry.hidden
    }

    // MARK: Comparison

    /// True when the copy has every extended attribute the original has; unreadable names count as a mismatch.
    static func copyKeepsAttributes(original: Set<String>?, copy: Set<String>?) -> Bool {
        guard let original, let copy else { return false }
        return original.isSubset(of: copy)
    }

    /// The names of a file's extended attributes (not following a link), or nil when they cannot be read.
    static func attributeNames(_ path: String) -> Set<String>? {
        let length = listxattr(path, nil, 0, XATTR_NOFOLLOW)
        guard length >= 0 else { return nil }
        guard length > 0 else { return [] }
        var buffer = [CChar](repeating: 0, count: length)
        let read = listxattr(path, &buffer, length, XATTR_NOFOLLOW)
        guard read >= 0 else { return nil }
        return Set(buffer.prefix(read).split(separator: 0).map { String(decoding: $0.map { UInt8(bitPattern: $0) }, as: UTF8.self) })
    }

    /// Whether the two files hold the same bytes. A large file takes a while to read, so it can be stopped.
    /// - Throws: `CancellationError` when the task is cancelled before the end.
    static func contentsMatch(_ a: String, _ b: String, size: Int64) throws(CancellationError) -> Bool {
        guard let left = FileHandle(forReadingAtPath: a), let right = FileHandle(forReadingAtPath: b) else { return false }
        defer { try? left.close(); try? right.close() }
        func read(_ handle: FileHandle, offset: UInt64, count: Int) -> Data? {
            guard (try? handle.seek(toOffset: offset)) != nil, let data = try? handle.read(upToCount: count), data.count == count else { return nil }
            return data
        }
        /// A part that cannot be read completely on either side is not the same.
        func same(at offset: Int64, count: Int) -> Bool {
            guard let original = read(left, offset: UInt64(offset), count: count) else { return false }
            return original == read(right, offset: UInt64(offset), count: count)
        }
        // The whole file, however large: the original is gone once the copy takes its place.
        var offset: Int64 = 0
        let chunk: Int64 = 4_194_304
        while offset < size {
            guard !Task.isCancelled else { throw CancellationError() }
            let count = Int(min(chunk, size - offset))
            guard autoreleasepool(invoking: { same(at: offset, count: count) }) else { return false }
            offset += Int64(count)
        }
        return true
    }
}

/// A tiny deterministic generator so the estimate's sample is repeatable for the same folder.
struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed == 0 ? 0x9E3779B97F4A7C15 : seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}
