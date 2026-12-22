import AppKit
import SwiftUI
import XCTest
@testable import MacPocketApp
import MacPocketUI

/// A page's tab bar sits under its heading; the heading keeps one height whatever the tab's subtitle says, so the
/// tabs never move under the pointer when another tab is chosen.
@MainActor
final class PageHeadingLayoutTests: XCTestCase {
    private func headingHeight(subtitle: LocalizedStringKey, width: CGFloat) -> CGFloat {
        let host = NSHostingView(rootView: PocketPageHeading(title: "Ağ Yönetimi", subtitle: subtitle, icon: "network")
            .pocketPageSections([GlassTab(id: 0, title: "Genel Bakış"), GlassTab(id: 1, title: "Yerel Ağ")],
                                selection: .constant(0), label: "Ağ bölümü")
            .frame(width: width))
        host.frame = NSRect(x: 0, y: 0, width: width, height: 400)
        host.layoutSubtreeIfNeeded()
        return host.fittingSize.height
    }

    func testALongSubtitleAboveTabsKeepsTheHeadingHeight() {
        let long: LocalizedStringKey = """
        Yerel ağındaki aygıtları bul, üreticilerini ve açık servislerini gör; tarama yalnızca bu Mac’ten yapılır ve \
        hiçbir bilgi ağ dışına gönderilmez, sonuçlar yalnızca bu Mac’te saklanır.
        """
        for width: CGFloat in [700, 740, 1_000] {
            XCTAssertEqual(headingHeight(subtitle: long, width: width), headingHeight(subtitle: "Kısa açıklama", width: width),
                           accuracy: 0.5, "width \(width)")
        }
    }

    /// Opt-in images (`MACPOCKET_RENDER_DIR`): a short and a long subtitle above tabs, in both appearances.
    func testHeadingsRenderInLightAndDark() throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        let variants = [PageRenderHarness.Variant(name: "light", width: 720, height: 200, dark: false),
                        PageRenderHarness.Variant(name: "dark", width: 720, height: 200, dark: true)]
        for (name, subtitle) in [("short", "Sürücülerin doluluğu, sağlığı ve bağlantısı." as LocalizedStringKey),
                                 ("long", "Docker, OrbStack ve Colima konteynerlerini compose projesine göre gör; başlat, durdur ve son günlüklerini oku. Bir konteynerin portlarını ve son günlüklerini aç.")] {
            try PageRenderHarness.render(PocketPageHeading(title: "Geliştirici", subtitle: subtitle, icon: "chevron.left.forwardslash.chevron.right")
                .pocketPageSections([GlassTab(id: 0, title: "Projeler"), GlassTab(id: 1, title: "Konteynerler")],
                                    selection: .constant(1), label: "Geliştirici bölümü")
                .padding(24), name: "heading-\(name)", into: directory, variants: variants)
        }
    }
}
