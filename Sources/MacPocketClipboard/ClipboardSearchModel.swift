import Combine
import Foundation
import MacPocketCore

/// Shared asynchronous search and selection for the browser and the floating panel.
@MainActor package final class ClipboardSearchModel: ObservableObject {
    @Published package var query = "" { didSet { if query != oldValue { restart(.query) } } }
    @Published package var kind: ClipboardContent.Kind? { didSet { if kind != oldValue { restart(.kind) } } }
    @Published package var selectedIndex = 0
    /// The panel shows the selected item in full instead of the list (⌘Y).
    @Published package var previewing = false
    @Published package private(set) var items: [ClipboardItem] = []
    @Published package private(set) var isSearching = false
    package let service: ClipboardService
    private let delay: Duration
    private let search: @MainActor (String, ClipboardContent.Kind?) async throws -> [ClipboardItem]
    private var subscription: AnyCancellable?
    private var active = false
    private var task: Task<Void, Never>?
    private var request: UInt64 = 0
    private var snapshot: ClipboardHistory
    /// The list and the selected row from before a history change, held until the search for the new list is done.
    private var selectionToKeep: (ids: [ClipboardItem.ID], index: Int)?

    private enum Change { case query, kind, history }

    package init(service: ClipboardService, delay: Duration = .milliseconds(120),
                 search: (@MainActor (String, ClipboardContent.Kind?) async throws -> [ClipboardItem])? = nil) {
        self.service = service
        self.delay = delay
        self.snapshot = service.history
        self.search = search ?? { query, kind in try await service.search(query, kind: kind) }
        start()
    }

    package func start() {
        guard !active else { return }
        active = true
        subscription = service.$history.sink { [weak self] history in
            guard let self else { return }
            self.snapshot = history
            self.restart(.history)
        }
    }

    package func stop() {
        active = false
        request &+= 1
        task?.cancel()
        task = nil
        subscription?.cancel()
        subscription = nil
        items = []
        selectedIndex = 0
        selectionToKeep = nil
        isSearching = false
    }

    /// A new query or kind starts at the first row; a history change (a delete, a pin, a new copy) keeps the selection.
    private func restart(_ change: Change) {
        guard active else { return }
        if change != .history {
            selectionToKeep = nil
        } else if !items.isEmpty {
            // Empty while a search is pending: the selection of the list it replaces is already held.
            selectionToKeep = (items.map(\.id), selectedIndex)
        }
        request &+= 1
        let current = request, query = query, kind = kind
        task?.cancel()
        task = nil
        if query.trimmingCharacters(in: .whitespaces).isEmpty {
            show(snapshot.search("", kind: kind))
            return
        }
        // Never let Enter, digit shortcuts or a stale row paste a result from the previous request.
        items = []
        selectedIndex = 0
        isSearching = true
        task = Task { [weak self, search, delay] in
            do {
                if change == .query { try await Task.sleep(for: delay) }
                try Task.checkCancellation()
                let result = try await search(query, kind)
                try Task.checkCancellation()
                guard let self, self.request == current else { return }
                self.show(result)
                self.task = nil
            } catch {
                guard let self, self.request == current else { return }
                self.isSearching = false
                self.task = nil
            }
        }
    }

    private func show(_ result: [ClipboardItem]) {
        let index = indexToSelect(in: result)
        items = result
        selectedIndex = index
        selectionToKeep = nil
        isSearching = false
    }

    /// The row of the item that was selected; when it is gone, of the nearest item after it, else before it.
    private func indexToSelect(in result: [ClipboardItem]) -> Int {
        guard let (ids, index) = selectionToKeep else { return 0 }
        let rows = Dictionary(result.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { first, _ in first })
        return ids.dropFirst(index).lazy.compactMap { rows[$0] }.first
            ?? ids.prefix(index).reversed().lazy.compactMap { rows[$0] }.first ?? 0
    }

    package var selectedItem: ClipboardItem? {
        guard !isSearching else { return nil }
        return items.indices.contains(selectedIndex) ? items[selectedIndex] : items.first
    }

    /// Back to the whole history: no query and every kind.
    package func clearSearch() {
        query = ""
        kind = nil
    }

    package func move(by offset: Int) {
        guard !items.isEmpty, !isSearching else { return }
        selectedIndex = min(max(0, selectedIndex + offset), items.count - 1)
    }

    isolated deinit { stop() }
}
