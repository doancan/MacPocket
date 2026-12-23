import MacPocketCore
import XCTest
@testable import MacPocketApp

/// "Kapatılanı aç, yoksa yeni sekme" against a fake menu tree: the reopen item's enabled state picks ⇧⌘T or ⌘T.
final class AppCommandReopenTabTests: XCTestCase {
    private typealias FakeItem = AppCommandPerformerTests.FakeItem
    private typealias FakeMenus = AppCommandPerformerTests.FakeMenus
    private let pid: pid_t = 4242
    private var target: AppCommandTarget { .init(processID: pid, bundleID: "com.example.browser") }
    private let reopenKeys = KeyPost(combo: .init(keyCode: 17, modifiers: [.command, .shift]), character: "t")
    private let newTabKeys = KeyPost(combo: .init(keyCode: 17, modifiers: .command), character: "t")

    /// Bar > [Apple, File > (New Tab, reopen item), History > Show All History].
    private func menus(reopen: FakeItem?) -> FakeMenus {
        let menu = { (title: String, items: [FakeItem]) in FakeItem(title, [FakeItem("", items)]) }
        let menus = FakeMenus()
        menus.bars[pid] = FakeItem("", [
            menu("Apple", [FakeItem("Reopen Closed Tab")]),
            menu("File", [FakeItem("New Tab")] + (reopen.map { [$0] } ?? [])),
            menu("History", [FakeItem("Show All History")]),
        ])
        return menus
    }

    private final class Posts { var keys: [KeyPost] = []; var frontmost: pid_t? = 4242 }

    private func executor(_ menus: FakeMenus, _ posts: Posts, now: @escaping () -> TimeInterval = { 0 }) -> AppCommandExecutor<FakeMenus> {
        AppCommandExecutor(access: menus, environment: .init(frontmostProcessID: { posts.frontmost }, focusedElement: { nil },
                                                             secureInputEnabled: { false }, post: { posts.keys.append($0) },
                                                             postMouseButton: { _ in }), now: now)
    }

    func testTheActionFollowsWhatTheMenuSays() {
        XCTAssertEqual(AppCommandCatalog.reopenOrNewTabAction(reopenAvailable: true), .reopenTab)
        XCTAssertEqual(AppCommandCatalog.reopenOrNewTabAction(reopenAvailable: false), .newTab)
        XCTAssertEqual(AppCommandCatalog.reopenOrNewTabAction(reopenAvailable: nil), .reopenTab, "unknown is not 'nothing to reopen'")
    }

    func testAnEnabledReopenItemSendsShiftCommandT() {
        let posts = Posts()
        let item = FakeItem("Reopen Closed Tab")
        executor(menus(reopen: item), posts).execute(.reopenOrNewTab(target))
        XCTAssertEqual(posts.keys, [reopenKeys])
        XCTAssertEqual(item.presses, 0, "the item is read, never pressed")
    }

    func testADisabledReopenItemSendsCommandT() {
        let posts = Posts()
        executor(menus(reopen: FakeItem("Kapatılan Sekmeyi Tekrar Aç", enabled: false)), posts).execute(.reopenOrNewTab(target))
        XCTAssertEqual(posts.keys, [newTabKeys])
    }

    func testNoReopenItemSendsCommandTAndTheAppleMenuIsNotSearched() {
        let posts = Posts()
        executor(menus(reopen: nil), posts).execute(.reopenOrNewTab(target))
        XCTAssertEqual(posts.keys, [newTabKeys])
    }

    func testRetitledVariantsAndTrailingEllipsisCount() {
        for title in ["Reopen Last Closed Window", "Son Kapatılan Sekmeyi Yeniden Aç", "Reopen Closed Group…"] {
            let posts = Posts()
            executor(menus(reopen: FakeItem(title)), posts).execute(.reopenOrNewTab(target))
            XCTAssertEqual(posts.keys, [reopenKeys], title)
        }
    }

    func testAnAlternateItemDoesNotCount() {
        let posts = Posts()
        let alternate = FakeItem("Reopen Closed Tab")
        alternate.alternate = true
        executor(menus(reopen: alternate), posts).execute(.reopenOrNewTab(target))
        XCTAssertEqual(posts.keys, [newTabKeys])
    }

    func testTheEnabledStateIsReadAgainEveryTimeFromTheRememberedItem() {
        let posts = Posts()
        let item = FakeItem("Reopen Closed Tab")
        let menus = menus(reopen: item)
        let executor = executor(menus, posts)
        executor.execute(.reopenOrNewTab(target))
        item.enabled = false
        executor.execute(.reopenOrNewTab(target))
        item.enabled = true
        executor.execute(.reopenOrNewTab(target))
        XCTAssertEqual(posts.keys, [reopenKeys, newTabKeys, reopenKeys])
        XCTAssertEqual(menus.barReads, 1, "one walk, then one read of the item per use")
    }

    func testAnEnabledItemWinsOverAnEarlierDisabledOne() {
        let menu = { (title: String, items: [FakeItem]) in FakeItem(title, [FakeItem("", items)]) }
        let menus = FakeMenus()
        menus.bars[pid] = FakeItem("", [menu("Apple", []), menu("File", [FakeItem("Reopen Closed Tab", enabled: false)]),
                                        menu("History", [FakeItem("Reopen Last Closed Tab")])])
        let posts = Posts()
        executor(menus, posts).execute(.reopenOrNewTab(target))
        XCTAssertEqual(posts.keys, [reopenKeys])
    }

    func testUnreadableOrOwnMenusKeepShiftCommandT() {
        let posts = Posts()
        let unreadable = FakeItem("Reopen Closed Tab")
        unreadable.valid = false
        let menus = FakeMenus()
        let menu = { (title: String, items: [FakeItem]) in FakeItem(title, [FakeItem("", items)]) }
        let broken = [FakeItem("x"), FakeItem("y"), FakeItem("z")]
        broken.forEach { $0.valid = false }
        menus.bars[pid] = FakeItem("", [menu("Apple", []), menu("File", broken)])
        executor(menus, posts).execute(.reopenOrNewTab(target))
        executor(FakeMenus(), posts).execute(.reopenOrNewTab(.init(processID: pid, bundleID: nil, readsMenus: false)))
        XCTAssertEqual(posts.keys, [reopenKeys, reopenKeys])
    }

    func testAMissIsBelievedForAWhileAndNothingIsPostedToAnotherApp() {
        var clock: TimeInterval = 0
        let posts = Posts()
        let menus = menus(reopen: nil)
        let executor = executor(menus, posts, now: { clock })
        executor.execute(.reopenOrNewTab(target))
        executor.execute(.reopenOrNewTab(target))
        XCTAssertEqual(menus.barReads, 1, "no item: the next use goes straight to ⌘T")
        clock = 11
        executor.execute(.reopenOrNewTab(target))
        XCTAssertEqual(menus.barReads, 2, "and the menus are read again after the miss lifetime")
        posts.frontmost = 99
        executor.execute(.reopenOrNewTab(target))
        XCTAssertEqual(posts.keys, [newTabKeys, newTabKeys, newTabKeys], "the app that was aimed at is no longer in front")
    }
}
