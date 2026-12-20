import Foundation
import MacPocketCore
import MacPocketHomebrew

/// Homebrew's analytics as formulae.brew.sh sends them, for the popular list without the network.
package struct FixedAnalytics: HomebrewAnalyticsFetching {
    package init() {}

    package func data(for kind: HomebrewPackageKind, period: HomebrewAnalyticsPeriod) async throws(HomebrewPopularError) -> Data {
        let text = kind == .formula
            ? #"{"items":[{"number":1,"formula":"node","count":"280,132"},{"number":2,"formula":"wget","count":"120,004"},{"number":3,"formula":"owner/tap/tool","count":"90,000"},{"number":4,"formula":"abseil","count":"1,204"}]}"#
            : #"{"items":[{"number":1,"cask":"example-desktop","count":"242,464"},{"number":2,"cask":"example-editor","count":"98,321"}]}"#
        return Data(text.utf8)
    }
}
