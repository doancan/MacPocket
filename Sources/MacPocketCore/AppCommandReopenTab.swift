import Foundation

/// "Kapatılanı aç, yoksa yeni sekme": ⇧⌘T while the frontmost app has something to reopen, ⌘T otherwise. Whether
/// there is something is read from the enabled state of the app's own reopen item (ADR 0012).
public extension AppCommandCatalog {
    /// The reopen item's titles, English and Turkish, as the browsers ship them. One item retitles itself after
    /// what was closed last (a tab, a window, a group), and ⇧⌘T reopens each of those, so every variant counts.
    /// Read from the installed apps' resources: Chrome's `locale.pak` ("Reopen Closed Tab", "Kapatılan Sekmeyi
    /// Tekrar Aç", with its window, group and split view variants) and Safari's `MainMenu` strings ("Reopen Last
    /// Closed Window", "Son Kapatılan Pencereyi Yeniden Aç"). Safari's tab variant is set at run time and is not in
    /// its resources; it follows the window title's wording.
    static let reopenClosedTitles = [
        "Reopen Closed Tab", "Reopen Closed Window", "Reopen Closed Group", "Reopen Closed Split View",
        "Reopen Last Closed Tab", "Reopen Last Closed Window",
        "Kapatılan Sekmeyi Tekrar Aç", "Kapatılan Pencereyi Tekrar Aç",
        "Kapatılan Sekmeyi Yeniden Aç", "Kapatılan Pencereyi Yeniden Aç",
        "Kapatılan Grubu Yeniden Aç", "Kapatılan Bölünmüş Görünümü Yeniden Aç",
        "Son Kapatılan Sekmeyi Yeniden Aç", "Son Kapatılan Pencereyi Yeniden Aç",
    ]

    /// The action to send. `reopenAvailable` is the reopen item's enabled state; false when the app has no such item.
    /// nil (menus unreadable, MacPocket itself in front) keeps ⇧⌘T: nothing showed the app has nothing to reopen,
    /// and ⇧⌘T in an app with nothing closed does nothing, while a ⌘T would open a tab nobody asked for.
    static func reopenOrNewTabAction(reopenAvailable: Bool?) -> MouseButtonAction {
        reopenAvailable == false ? .newTab : .reopenTab
    }
}
