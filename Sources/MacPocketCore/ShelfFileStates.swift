import Foundation

/// Where a shelf file is now, from its bookmark, and whether it is a folder.
public struct ShelfFileState: Equatable, Sendable {
    /// Nil when the file was moved, replaced or cannot be reached.
    public let url: URL?
    public let isDirectory: Bool

    public init(url: URL?, isDirectory: Bool) {
        self.url = url
        self.isDirectory = isDirectory
    }

    /// Resolves the bookmark and reads the file's identity: slow on a sleeping or network disk.
    public static func read(_ file: ShelfFileReference) -> ShelfFileState {
        guard let url = file.resolvedURL() else { return ShelfFileState(url: nil, isDirectory: false) }
        return ShelfFileState(url: url, isDirectory: (try? FileIdentity.read(url))?.isDirectory == true)
    }
}

/// The last resolved state of each shelf file, so adding, removing or pinning resolves only files the shelf has
/// not seen; every file is resolved again only when asked (opening the shelf, refreshing file states).
public struct ShelfFileStates: Equatable, Sendable {
    private var states: [UUID: ShelfFileState] = [:]

    public init() {}

    public subscript(id: UUID) -> ShelfFileState? { states[id] }

    /// Drops items no longer on the shelf and resolves the files it has no state for.
    public mutating func update(for items: [ShelfItem], resolve: (ShelfFileReference) -> ShelfFileState = ShelfFileState.read) {
        var next: [UUID: ShelfFileState] = [:]
        for item in items {
            guard case .file(let file) = item.content else { continue }
            next[item.id] = states[item.id] ?? resolve(file)
        }
        states = next
    }

    /// Resolves the given items again, whatever state they had.
    public mutating func refresh(_ ids: Set<UUID>, in items: [ShelfItem], resolve: (ShelfFileReference) -> ShelfFileState = ShelfFileState.read) {
        for item in items where ids.contains(item.id) {
            guard case .file(let file) = item.content else { continue }
            states[item.id] = resolve(file)
        }
    }

    /// Takes states resolved elsewhere (off the main thread) for items that are still on the shelf.
    public mutating func merge(_ fresh: [UUID: ShelfFileState], items: [ShelfItem]) {
        for item in items {
            guard case .file = item.content, let state = fresh[item.id] else { continue }
            states[item.id] = state
        }
    }

    /// Every file item's current state; call it off the main thread.
    public static func resolveAll(_ items: [ShelfItem], resolve: (ShelfFileReference) -> ShelfFileState = ShelfFileState.read) -> [UUID: ShelfFileState] {
        var states: [UUID: ShelfFileState] = [:]
        for item in items {
            guard case .file(let file) = item.content else { continue }
            states[item.id] = resolve(file)
        }
        return states
    }
}
