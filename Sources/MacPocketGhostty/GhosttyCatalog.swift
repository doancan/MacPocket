import Foundation

/// A setting the editor shows with its own Turkish title and control. Everything else is reachable under Tüm Ayarlar.
package struct GhosttySetting: Identifiable, Sendable {
    package struct Choice: Identifiable, Sendable {
        package let value: String
        package let title: String
        package var id: String { value }
    }

    package struct Feature: Identifiable, Sendable {
        package let name: String
        package let title: String
        package let isOnByDefault: Bool
        package var id: String { name }
    }

    package struct Scale: Sendable {
        var range: ClosedRange<Double>
        var step: Double
        var decimals = 0
        /// Written after the number in the file: `10%`.
        var suffix = ""
        /// Shown only: `12 pt`.
        var unit = ""

        package func text(_ value: Double) -> String {
            let number = String(format: "%.\(decimals)f", locale: Locale(identifier: "en_US_POSIX"), value)
            guard decimals > 0 else { return number + suffix }
            let short = number.replacing(/0+$/, with: "")
            return (short.hasSuffix(".") ? String(short.dropLast()) : short) + suffix
        }

        package func number(_ text: String) -> Double? {
            Double(suffix.isEmpty || !text.hasSuffix(suffix) ? text : String(text.dropLast(suffix.count)))
        }
    }

    package enum Control: Sendable {
        case toggle
        case choice([Choice])
        case slider(Scale)
        case text(prompt: String)
        case color
        case features([Feature])
    }

    /// When a saved change shows up.
    package enum Effect: Sendable { case now, newTerminals, restart }

    package enum Group: String, CaseIterable, Identifiable, Sendable {
        case colors, transparency, cursor
        case fontShape, fontSpacing
        case window, tabs, quickTerminal
        case scrolling, clipboard, mouse, keyboard, shell, notifications, closing
        package var id: String { rawValue }
    }

    package let key: String
    package let group: Group
    package let title: String
    package var detail: String?
    /// What Ghostty uses when the setting is not written; choosing it removes the line.
    package let standard: String
    package let control: Control
    package var effect = Effect.now
    /// Other spellings Ghostty reads as one of the choices: `true` for `auto`.
    package var aliases: [String: String] = [:]
    package var id: String { key }

    /// Ghostty leaves this one out of the list its settings are read from, though it takes it.
    static let unlisted: Set<String> = ["quick-terminal-size"]
}

package enum GhosttyCatalog {
    private typealias Choice = GhosttySetting.Choice
    private typealias Feature = GhosttySetting.Feature

    package static func settings(in group: GhosttySetting.Group) -> [GhosttySetting] {
        switch group {
        case .colors: colors
        case .transparency: transparency
        case .cursor: cursor
        case .fontShape: fontShape
        case .fontSpacing: fontSpacing
        case .window: window
        case .tabs: tabs
        case .quickTerminal: quickTerminal
        case .scrolling: scrolling
        case .clipboard: clipboard
        case .mouse: mouse
        case .keyboard: keyboard
        case .shell: shell
        case .notifications: notifications
        case .closing: closing
        }
    }

    package static var all: [GhosttySetting] { GhosttySetting.Group.allCases.flatMap(settings) }

    private static var colors: [GhosttySetting] {
        [
            .init(key: "background", group: .colors, title: String(localized: "Arka plan rengi"), standard: "", control: .color),
            .init(key: "foreground", group: .colors, title: String(localized: "Metin rengi"), standard: "", control: .color),
            .init(key: "selection-background", group: .colors, title: String(localized: "Seçim rengi"), standard: "", control: .color),
            .init(key: "selection-foreground", group: .colors, title: String(localized: "Seçili metin rengi"), standard: "", control: .color),
            .init(key: "minimum-contrast", group: .colors, title: String(localized: "En düşük kontrast"),
                  detail: String(localized: "1 kapalıdır. 1,1 görünmez metni önler, 3 ve üstü soluk metni okunur yapar."),
                  standard: "1", control: .slider(.init(range: 1...10, step: 0.1, decimals: 1))),
        ]
    }

    private static var transparency: [GhosttySetting] {
        [
            .init(key: "background-opacity", group: .transparency, title: String(localized: "Arka plan opaklığı"), standard: "1",
                  control: .slider(.init(range: 0.3...1, step: 0.01, decimals: 2)), effect: .restart),
            .init(key: "background-blur", group: .transparency, title: String(localized: "Arkadaki bulanıklık"),
                  detail: String(localized: "Yalnızca opaklık 1’in altındayken görünür."), standard: "false", control: .choice([
                      Choice(value: "false", title: String(localized: "Kapalı")),
                      Choice(value: "10", title: String(localized: "Hafif")),
                      Choice(value: "20", title: String(localized: "Normal")),
                      Choice(value: "40", title: String(localized: "Güçlü")),
                      Choice(value: "macos-glass-regular", title: String(localized: "Liquid Glass")),
                      Choice(value: "macos-glass-clear", title: String(localized: "Liquid Glass, saydam")),
                  ]), aliases: ["true": "20", "0": "false"]),
            .init(key: "unfocused-split-opacity", group: .transparency, title: String(localized: "Odakta olmayan bölmenin opaklığı"), standard: "0.7",
                  control: .slider(.init(range: 0.15...1, step: 0.05, decimals: 2))),
        ]
    }

    private static var cursor: [GhosttySetting] {
        [
            .init(key: "cursor-style", group: .cursor, title: String(localized: "İmleç biçimi"),
                  detail: String(localized: "Kabuk entegrasyonu komut satırında imleci çubuk yapar; bunu Davranış bölümünden kapatabilirsin."),
                  standard: "block", control: .choice([
                      Choice(value: "block", title: String(localized: "Blok")),
                      Choice(value: "bar", title: String(localized: "Çubuk")),
                      Choice(value: "underline", title: String(localized: "Alt çizgi")),
                      Choice(value: "block_hollow", title: String(localized: "Boş blok")),
                  ])),
            .init(key: "cursor-style-blink", group: .cursor, title: String(localized: "Yanıp sönme"), standard: "", control: .choice([
                Choice(value: "", title: String(localized: "Programa bırak")),
                Choice(value: "true", title: String(localized: "Açık")),
                Choice(value: "false", title: String(localized: "Kapalı")),
            ])),
            .init(key: "cursor-color", group: .cursor, title: String(localized: "İmleç rengi"), standard: "", control: .color),
            .init(key: "cursor-opacity", group: .cursor, title: String(localized: "İmleç opaklığı"), standard: "1",
                  control: .slider(.init(range: 0.1...1, step: 0.05, decimals: 2))),
        ]
    }

    private static var fontShape: [GhosttySetting] {
        [
            .init(key: "font-size", group: .fontShape, title: String(localized: "Yazı boyutu"), standard: "13",
                  control: .slider(.init(range: 8...32, step: 0.5, decimals: 1, unit: "pt"))),
            .init(key: "font-thicken", group: .fontShape, title: String(localized: "Yazıyı kalınlaştır"),
                  detail: String(localized: "İnce görünen yazı tiplerini Retina olmayan ekranlarda belirginleştirir."), standard: "false", control: .toggle),
        ]
    }

    private static var fontSpacing: [GhosttySetting] {
        [
            .init(key: "adjust-cell-height", group: .fontSpacing, title: String(localized: "Satır yüksekliği"), standard: "0%",
                  control: .slider(.init(range: -20...60, step: 1, suffix: "%"))),
            .init(key: "adjust-cell-width", group: .fontSpacing, title: String(localized: "Harf aralığı"), standard: "0%",
                  control: .slider(.init(range: -20...40, step: 1, suffix: "%"))),
        ]
    }

    private static var window: [GhosttySetting] {
        [
            .init(key: "window-padding-x", group: .window, title: String(localized: "Yan boşluk"), standard: "2",
                  control: .slider(.init(range: 0...40, step: 1, unit: "pt")), effect: .newTerminals),
            .init(key: "window-padding-y", group: .window, title: String(localized: "Üst ve alt boşluk"), standard: "2",
                  control: .slider(.init(range: 0...40, step: 1, unit: "pt")), effect: .newTerminals),
            .init(key: "window-padding-balance", group: .window, title: String(localized: "Kalan boşluğu kenarlara dağıt"), standard: "false",
                  control: .choice([
                      Choice(value: "false", title: String(localized: "Kapalı")),
                      Choice(value: "true", title: String(localized: "Açık")),
                      Choice(value: "equal", title: String(localized: "Dört kenara eşit")),
                  ])),
            .init(key: "macos-titlebar-style", group: .window, title: String(localized: "Başlık çubuğu"), standard: "transparent", control: .choice([
                Choice(value: "transparent", title: String(localized: "Saydam")),
                Choice(value: "native", title: String(localized: "Standart macOS")),
                Choice(value: "tabs", title: String(localized: "Sekmeler başlıkta")),
                Choice(value: "hidden", title: String(localized: "Gizli")),
            ]), effect: .newTerminals),
            .init(key: "macos-window-buttons", group: .window, title: String(localized: "Pencere düğmeleri"), standard: "visible", control: .choice([
                Choice(value: "visible", title: String(localized: "Görünür")),
                Choice(value: "hidden", title: String(localized: "Gizli")),
            ]), effect: .newTerminals),
            .init(key: "macos-window-shadow", group: .window, title: String(localized: "Pencere gölgesi"), standard: "true", control: .toggle),
            .init(key: "window-save-state", group: .window, title: String(localized: "Pencereleri geri aç"), standard: "default", control: .choice([
                Choice(value: "default", title: String(localized: "macOS ayarına uy")),
                Choice(value: "always", title: String(localized: "Her zaman")),
                Choice(value: "never", title: String(localized: "Hiçbir zaman")),
            ])),
            .init(key: "macos-non-native-fullscreen", group: .window, title: String(localized: "Animasyonsuz tam ekran"),
                  detail: String(localized: "Daha hızlı açılır, ama bu modda sekmeler çalışmaz."), standard: "false", control: .choice([
                      Choice(value: "false", title: String(localized: "Kapalı")),
                      Choice(value: "true", title: String(localized: "Açık")),
                      Choice(value: "visible-menu", title: String(localized: "Açık, menü çubuğu görünür")),
                      Choice(value: "padded-notch", title: String(localized: "Açık, çentiğin altından")),
                  ])),
        ]
    }

    private static var tabs: [GhosttySetting] {
        [
            .init(key: "window-new-tab-position", group: .tabs, title: String(localized: "Yeni sekmenin yeri"), standard: "current", control: .choice([
                Choice(value: "current", title: String(localized: "Geçerli sekmenin yanı")),
                Choice(value: "end", title: String(localized: "En son")),
            ])),
            .init(key: "tab-inherit-working-directory", group: .tabs, title: String(localized: "Yeni sekme aynı klasörde açılsın"), standard: "true", control: .toggle),
            .init(key: "split-inherit-working-directory", group: .tabs, title: String(localized: "Yeni bölme aynı klasörde açılsın"), standard: "true", control: .toggle),
            .init(key: "focus-follows-mouse", group: .tabs, title: String(localized: "Fare hangi bölmedeyse o odaklansın"), standard: "false", control: .toggle),
        ]
    }

    private static var quickTerminal: [GhosttySetting] {
        [
            .init(key: "quick-terminal-position", group: .quickTerminal, title: String(localized: "Açıldığı yer"), standard: "top", control: .choice([
                Choice(value: "top", title: String(localized: "Üst")),
                Choice(value: "bottom", title: String(localized: "Alt")),
                Choice(value: "left", title: String(localized: "Sol")),
                Choice(value: "right", title: String(localized: "Sağ")),
                Choice(value: "center", title: String(localized: "Ortada")),
            ]), effect: .restart),
            .init(key: "quick-terminal-size", group: .quickTerminal, title: String(localized: "Boyut"),
                  detail: String(localized: "Yüzde ya da piksel: 40% veya 40%,800px"), standard: "", control: .text(prompt: "40%")),
            .init(key: "quick-terminal-screen", group: .quickTerminal, title: String(localized: "Ekran"), standard: "main", control: .choice([
                Choice(value: "main", title: String(localized: "Etkin ekran")),
                Choice(value: "mouse", title: String(localized: "Farenin olduğu ekran")),
                Choice(value: "macos-menu-bar", title: String(localized: "Menü çubuğunun ekranı")),
            ])),
            .init(key: "quick-terminal-autohide", group: .quickTerminal, title: String(localized: "Odak gidince gizle"), standard: "true", control: .toggle),
            .init(key: "quick-terminal-animation-duration", group: .quickTerminal, title: String(localized: "Animasyon süresi"), standard: "0.2",
                  control: .slider(.init(range: 0...1, step: 0.05, decimals: 2, unit: String(localized: "sn")))),
        ]
    }

    private static var scrolling: [GhosttySetting] {
        [
            .init(key: "scrollback-limit-bytes", group: .scrolling, title: String(localized: "Geçmiş boyutu"),
                  detail: String(localized: "Her terminal için ayrı bellek sınırı. Değer satır değil, bayttır."), standard: "50000000", control: .choice([
                      Choice(value: "10000000", title: "10 MB"),
                      Choice(value: "50000000", title: "50 MB"),
                      Choice(value: "100000000", title: "100 MB"),
                      Choice(value: "500000000", title: "500 MB"),
                      Choice(value: "unlimited", title: String(localized: "Sınırsız")),
                  ]), effect: .newTerminals),
            .init(key: "scrollbar", group: .scrolling, title: String(localized: "Kaydırma çubuğu"), standard: "system", control: .choice([
                Choice(value: "system", title: String(localized: "macOS ayarına uy")),
                Choice(value: "never", title: String(localized: "Hiçbir zaman")),
            ])),
        ]
    }

    private static var clipboard: [GhosttySetting] {
        [
            .init(key: "copy-on-select", group: .clipboard, title: String(localized: "Seçince panoya kopyala"), standard: "none", control: .choice([
                Choice(value: "none", title: String(localized: "Kapalı")),
                Choice(value: "clipboard", title: String(localized: "Açık")),
            ]), aliases: ["true": "clipboard", "both": "clipboard", "false": "none"]),
            .init(key: "clipboard-trim-trailing-spaces", group: .clipboard, title: String(localized: "Satır sonu boşluklarını kopyalama"), standard: "true", control: .toggle),
            .init(key: "clipboard-paste-protection", group: .clipboard, title: String(localized: "Tehlikeli yapıştırmada sor"),
                  detail: String(localized: "Satır sonu içeren metin hemen çalışabileceği için onay ister."), standard: "true", control: .toggle),
            .init(key: "clipboard-read", group: .clipboard, title: String(localized: "Programlar panoyu okuyabilsin"), standard: "ask", control: .choice(permission)),
            .init(key: "clipboard-write", group: .clipboard, title: String(localized: "Programlar panoya yazabilsin"), standard: "allow", control: .choice(permission)),
        ]
    }

    private static var permission: [GhosttySetting.Choice] {
        [
            Choice(value: "ask", title: String(localized: "Sor")),
            Choice(value: "allow", title: String(localized: "İzin ver")),
            Choice(value: "deny", title: String(localized: "Reddet")),
        ]
    }

    private static var mouse: [GhosttySetting] {
        [
            .init(key: "mouse-hide-while-typing", group: .mouse, title: String(localized: "Yazarken fareyi gizle"), standard: "false", control: .toggle),
            .init(key: "right-click-action", group: .mouse, title: String(localized: "Sağ tık"), standard: "context-menu", control: .choice([
                Choice(value: "context-menu", title: String(localized: "Menüyü aç")),
                Choice(value: "paste", title: String(localized: "Yapıştır")),
                Choice(value: "copy", title: String(localized: "Kopyala")),
                Choice(value: "copy-or-paste", title: String(localized: "Seçim varsa kopyala, yoksa yapıştır")),
                Choice(value: "ignore", title: String(localized: "Bir şey yapma")),
            ])),
            .init(key: "cursor-click-to-move", group: .mouse, title: String(localized: "Komut satırında tıklanan yere imleci taşı"), standard: "true", control: .toggle),
            .init(key: "link-url", group: .mouse, title: String(localized: "Bağlantıları tıklanabilir yap"), standard: "true", control: .toggle),
        ]
    }

    private static var keyboard: [GhosttySetting] {
        [
            .init(key: "macos-option-as-alt", group: .keyboard, title: String(localized: "⌥ tuşu Alt gibi çalışsın"),
                  detail: String(localized: "Terminal kısayolları için gerekir. Açıkken o tuşla @ ve # gibi karakterleri yazamazsın; tek tarafı seçmek ikisini de sağlar."),
                  standard: "", control: .choice([
                      Choice(value: "", title: String(localized: "Klavye düzenine göre")),
                      Choice(value: "left", title: String(localized: "Yalnızca sol ⌥")),
                      Choice(value: "right", title: String(localized: "Yalnızca sağ ⌥")),
                      Choice(value: "true", title: String(localized: "İkisi de")),
                      Choice(value: "false", title: String(localized: "Hiçbiri")),
                  ])),
            .init(key: "macos-auto-secure-input", group: .keyboard, title: String(localized: "Parola yazarken güvenli giriş"), standard: "true", control: .toggle),
        ]
    }

    private static var shell: [GhosttySetting] {
        [
            .init(key: "shell-integration", group: .shell, title: String(localized: "Kabuk entegrasyonu"),
                  detail: String(localized: "Klasörü yeni sekmeye taşır, istemler arasında atlamayı ve komut bildirimlerini sağlar."), standard: "detect", control: .choice([
                      Choice(value: "detect", title: String(localized: "Kendisi algılasın")),
                      Choice(value: "zsh", title: "zsh"),
                      Choice(value: "bash", title: "bash"),
                      Choice(value: "fish", title: "fish"),
                      Choice(value: "elvish", title: "elvish"),
                      Choice(value: "nushell", title: "nushell"),
                      Choice(value: "none", title: String(localized: "Kapalı")),
                  ]), effect: .newTerminals),
            .init(key: "shell-integration-features", group: .shell, title: String(localized: "Entegrasyon özellikleri"), standard: "", control: .features([
                Feature(name: "cursor", title: String(localized: "Komut satırında çubuk imleç"), isOnByDefault: true),
                Feature(name: "title", title: String(localized: "Pencere başlığını komuta göre değiştir"), isOnByDefault: true),
                Feature(name: "path", title: String(localized: "ghostty komutunu PATH’e ekle"), isOnByDefault: true),
                Feature(name: "sudo", title: String(localized: "sudo içinde terminal özelliklerini koru"), isOnByDefault: false),
                Feature(name: "ssh-env", title: String(localized: "SSH’de uyumlu TERM kullan"), isOnByDefault: false),
                Feature(name: "ssh-terminfo", title: String(localized: "SSH sunucusuna Ghostty terminfo’sunu kur"), isOnByDefault: false),
            ]), effect: .newTerminals),
        ]
    }

    private static var notifications: [GhosttySetting] {
        [
            .init(key: "notify-on-command-finish", group: .notifications, title: String(localized: "Uzun komut bitince haber ver"), standard: "never", control: .choice([
                Choice(value: "never", title: String(localized: "Hiçbir zaman")),
                Choice(value: "unfocused", title: String(localized: "Terminal odakta değilken")),
                Choice(value: "always", title: String(localized: "Her zaman")),
            ])),
            .init(key: "notify-on-command-finish-after", group: .notifications, title: String(localized: "En az şu kadar sürdüyse"),
                  detail: String(localized: "Örnek: 15s, 2m, 1h30m"), standard: "5s", control: .text(prompt: "5s")),
            .init(key: "notify-on-command-finish-action", group: .notifications, title: String(localized: "Haber verme biçimi"), standard: "", control: .features([
                Feature(name: "bell", title: String(localized: "Terminal zili"), isOnByDefault: true),
                Feature(name: "notify", title: String(localized: "macOS bildirimi"), isOnByDefault: false),
            ])),
            .init(key: "bell-features", group: .notifications, title: String(localized: "Zil çalınca"), standard: "", control: .features([
                Feature(name: "attention", title: String(localized: "Dock simgesini zıplat"), isOnByDefault: true),
                Feature(name: "title", title: String(localized: "Başlığa 🔔 ekle"), isOnByDefault: true),
                Feature(name: "system", title: String(localized: "macOS uyarı sesini çal"), isOnByDefault: false),
                Feature(name: "border", title: String(localized: "Terminali çerçevele"), isOnByDefault: false),
            ])),
            .init(key: "desktop-notifications", group: .notifications, title: String(localized: "Programlar bildirim gönderebilsin"), standard: "true", control: .toggle),
        ]
    }

    private static var closing: [GhosttySetting] {
        [
            .init(key: "confirm-close-surface", group: .closing, title: String(localized: "Kapatırken sor"), standard: "true", control: .choice([
                Choice(value: "true", title: String(localized: "Bir şey çalışıyorsa")),
                Choice(value: "always", title: String(localized: "Her zaman")),
                Choice(value: "false", title: String(localized: "Hiçbir zaman")),
            ])),
            .init(key: "quit-after-last-window-closed", group: .closing, title: String(localized: "Son pencere kapanınca çık"), standard: "false", control: .toggle),
            .init(key: "auto-update", group: .closing, title: String(localized: "Ghostty güncellemeleri"), standard: "", control: .choice([
                Choice(value: "", title: String(localized: "Ghostty’nin kendi tercihi")),
                Choice(value: "off", title: String(localized: "Denetleme")),
                Choice(value: "check", title: String(localized: "Denetle ve haber ver")),
                Choice(value: "download", title: String(localized: "İndir ve haber ver")),
            ])),
        ]
    }
}

/// A ready starting point: settings applied over the draft, so what it does not name stays.
package enum GhosttyPreset: String, CaseIterable, Identifiable, Sendable {
    case balanced, glass, focus, developer
    package var id: String { rawValue }

    package var values: [(key: String, value: String)] {
        switch self {
        case .balanced:
            [("theme", "light:Catppuccin Latte,dark:Catppuccin Mocha"), ("font-size", "14"), ("window-padding-x", "10"), ("window-padding-y", "8"),
             ("window-padding-balance", "true"), ("cursor-style", "bar"), ("mouse-hide-while-typing", "true")]
        case .glass:
            [("theme", "TokyoNight Night"), ("background-opacity", "0.85"), ("background-blur", "macos-glass-regular"), ("macos-titlebar-style", "transparent"),
             ("window-padding-x", "14"), ("window-padding-y", "12"), ("unfocused-split-opacity", "0.8")]
        case .focus:
            [("macos-titlebar-style", "hidden"), ("window-padding-x", "24"), ("window-padding-y", "20"), ("window-padding-balance", "true"),
             ("mouse-hide-while-typing", "true"), ("cursor-style-blink", "false"), ("adjust-cell-height", "15%"), ("scrollbar", "never")]
        case .developer:
            [("copy-on-select", "clipboard"), ("scrollback-limit-bytes", "100000000"), ("shell-integration-features", "sudo,ssh-env,ssh-terminfo"),
             ("notify-on-command-finish", "unfocused"), ("notify-on-command-finish-action", "no-bell,notify"), ("notify-on-command-finish-after", "15s"),
             ("macos-option-as-alt", "left"), ("window-save-state", "always")]
        }
    }
}
