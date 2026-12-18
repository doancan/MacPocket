import Foundation
import MacPocketCore

/// What a Güvenlik Durumu row says: its name, a short value for the badge and one line on what the state means.
struct SecurityCheckText: Equatable {
    let title: String
    let value: String
    let explanation: String

    init(_ check: SecurityCheckID, _ snapshot: SecuritySnapshot) {
        title = Self.title(check)
        (value, explanation) = Self.describe(check, snapshot)
    }

    static func title(_ check: SecurityCheckID) -> String {
        switch check {
        case .fileVault: "FileVault"
        case .systemIntegrity: String(localized: "Sistem Bütünlüğü Koruması")
        case .gatekeeper: "Gatekeeper"
        case .firewall: String(localized: "Güvenlik duvarı")
        case .automaticUpdates: String(localized: "Otomatik güncellemeler")
        case .xprotect: "XProtect"
        case .remoteLogin: String(localized: "Uzaktan Giriş (SSH)")
        case .screenSharing: String(localized: "Ekran Paylaşımı")
        case .remoteManagement: String(localized: "Uzaktan Yönetim")
        case .fileSharing: String(localized: "Dosya Paylaşımı")
        case .timeMachine: "Time Machine"
        case .helper: String(localized: "MacPocket yardımcı servisi")
        }
    }

    private static var on: String { String(localized: "Açık") }
    private static var off: String { String(localized: "Kapalı") }
    private static var unreadable: String { String(localized: "Bilinmiyor") }

    private static func describe(_ check: SecurityCheckID, _ snapshot: SecuritySnapshot) -> (String, String) {
        switch check {
        case .fileVault: fileVault(snapshot.fileVault)
        case .systemIntegrity: systemIntegrity(snapshot.systemIntegrity)
        case .gatekeeper: gatekeeper(snapshot.gatekeeperEnabled)
        case .firewall: firewall(snapshot.firewall)
        case .automaticUpdates: updates(snapshot.updates)
        case .xprotect: xprotect(snapshot)
        case .remoteLogin, .screenSharing, .remoteManagement, .fileSharing: remote(check, snapshot)
        case .timeMachine: timeMachine(snapshot)
        case .helper: helper(snapshot.helper)
        }
    }

    private static func fileVault(_ state: FileVaultState?) -> (String, String) {
        switch state {
        case .on: (on, String(localized: "Başlangıç diski şifreli; Mac kapalıyken veriler parola olmadan okunamaz."))
        case .encrypting: (String(localized: "Şifreleniyor"), String(localized: "Şifreleme sürüyor; Mac’i açık tutarsan daha çabuk biter."))
        case .decrypting: (String(localized: "Şifre çözülüyor"), String(localized: "Şifre çözülüyor; bitince başlangıç diski şifresiz kalacak."))
        case .off: (off, String(localized: "Başlangıç diski şifreli değil; Mac kaybolur ya da çalınırsa veriler okunabilir."))
        case nil: (unreadable, String(localized: "FileVault durumu okunamadı."))
        }
    }

    private static func systemIntegrity(_ state: SystemIntegrityState?) -> (String, String) {
        switch state {
        case .enabled: (on, String(localized: "macOS’un sistem dosyaları değişikliğe karşı korunuyor."))
        case .disabled: (off, String(localized: "Sistem dosyaları korumasız. Yalnızca macOS Kurtarma’dan yeniden açılabilir."))
        case .custom: (String(localized: "Kısmen"), String(localized: "Korumaların bir kısmı kapatılmış. Yalnızca macOS Kurtarma’dan değiştirilebilir."))
        case nil: (unreadable, String(localized: "Sistem Bütünlüğü Koruması’nın durumu okunamadı."))
        }
    }

    private static func gatekeeper(_ enabled: Bool?) -> (String, String) {
        switch enabled {
        case true?: (on, String(localized: "İndirilen uygulamaların imzası ve Apple onayı açılmadan önce denetleniyor."))
        case false?: (off, String(localized: "Uygulamalar imza ve Apple onayı denetlenmeden açılabiliyor."))
        case nil: (unreadable, String(localized: "Gatekeeper’ın durumu okunamadı."))
        }
    }

    private static func firewall(_ state: FirewallState?) -> (String, String) {
        guard let state else { return (unreadable, String(localized: "Güvenlik duvarının durumu okunamadı.")) }
        guard state.enabled else {
            return (off, String(localized: "Gelen bağlantılar denetlenmiyor; ortak Wi‑Fi ağlarında açık olması önerilir."))
        }
        if state.blocksAll { return (on, String(localized: "Temel hizmetler dışında tüm gelen bağlantılar engelleniyor.")) }
        if state.stealth == true { return (on, String(localized: "Gelen bağlantılar denetleniyor. Gizli mod açık: Mac yoklamalara yanıt vermiyor.")) }
        return (on, String(localized: "Gelen bağlantılar denetleniyor. Gizli mod kapalı."))
    }

    private static func updates(_ settings: UpdateSettings?) -> (String, String) {
        guard let settings else { return (unreadable, String(localized: "Yazılım Güncelleme ayarları okunamadı.")) }
        if !settings.checks { return (off, String(localized: "Güncellemeler kendiliğinden denetlenmiyor.")) }
        if !settings.installsSecurityResponses {
            return (String(localized: "Kısmen"), String(localized: "Güvenlik yanıtları ve sistem dosyaları kendiliğinden kurulmuyor."))
        }
        if !settings.installsSecurityData {
            return (String(localized: "Kısmen"), String(localized: "Güvenlik verileri (XProtect) kendiliğinden güncellenmiyor."))
        }
        if settings.installsMacOS {
            return (on, String(localized: "Güvenlik yanıtları, güvenlik verileri ve macOS güncellemeleri kendiliğinden kuruluyor."))
        }
        return (on, String(localized: "Güvenlik yanıtları ve güvenlik verileri kendiliğinden kuruluyor; macOS güncellemelerini sen kuruyorsun."))
    }

    private static func xprotect(_ snapshot: SecuritySnapshot) -> (String, String) {
        let value = snapshot.xprotect.map { String(localized: "Sürüm \($0.version)") } ?? unreadable
        if snapshot.updates?.installsSecurityData == false {
            return (value, String(localized: "Güvenlik verisi güncellemeleri kapalı; kötü amaçlı yazılım tanımları eskiyecek."))
        }
        guard let info = snapshot.xprotect else { return (value, String(localized: "XProtect sürümü okunamadı.")) }
        guard let installed = info.installed else { return (value, String(localized: "Kötü amaçlı yazılım tanımları yüklü.")) }
        let when = relative(installed, to: snapshot.checkedAt)
        if snapshot.xprotectIsStale {
            return (value, String(localized: "Tanımlar en son \(when) güncellendi; güncellemeler gelmiyor olabilir."))
        }
        return (value, String(localized: "Kötü amaçlı yazılım tanımları \(when) güncellendi."))
    }

    private static func remote(_ check: SecurityCheckID, _ snapshot: SecuritySnapshot) -> (String, String) {
        let service: RemoteService = switch check {
        case .remoteLogin: .remoteLogin
        case .screenSharing: .screenSharing
        case .remoteManagement: .remoteManagement
        default: .fileSharing
        }
        guard let isOn = snapshot.remote[service] else { return (unreadable, String(localized: "Bu hizmetin durumu okunamadı.")) }
        switch (service, isOn) {
        case (.remoteLogin, true): return (on, String(localized: "Ağdaki biri bu Mac’te SSH ile oturum açabilir; bilerek açtıysan sorun yok."))
        case (.remoteLogin, false): return (off, String(localized: "Bu Mac’te ağdan SSH ile oturum açılamaz."))
        case (.screenSharing, true): return (on, String(localized: "Ağdaki biri bu Mac’in ekranını görüp denetleyebilir; bilerek açtıysan sorun yok."))
        case (.screenSharing, false): return (off, String(localized: "Ekranın ağda paylaşılmıyor."))
        case (.remoteManagement, true): return (on, String(localized: "Bu Mac Apple Remote Desktop ile uzaktan yönetilebilir; bilerek açtıysan sorun yok."))
        case (.remoteManagement, false): return (off, String(localized: "Bu Mac uzaktan yönetime açık değil."))
        case (.fileSharing, true): return (on, String(localized: "Paylaşılan klasörlere ağdan erişilebilir; bilerek açtıysan sorun yok."))
        case (.fileSharing, false): return (off, String(localized: "Klasörlerin ağda paylaşılmıyor."))
        }
    }

    private static func timeMachine(_ snapshot: SecuritySnapshot) -> (String, String) {
        guard let state = snapshot.timeMachine else { return (unreadable, String(localized: "Time Machine’in durumu okunamadı.")) }
        guard !state.destinations.isEmpty else {
            return (String(localized: "Hedef yok"), String(localized: "Yedekleme diski seçilmemiş; bu Mac’in yedeği alınmıyor."))
        }
        let names = state.destinations.map(\.name).filter { !$0.isEmpty }.formatted(.list(type: .and).locale(pocketLocale))
        if state.automaticBackups == false {
            return (String(localized: "Elle"), String(localized: "Otomatik yedekleme kapalı; \(names) diskine yalnızca elle başlatınca yedek alınıyor."))
        }
        guard let last = state.lastBackup else {
            if state.backupHistoryKnown {
                return (String(localized: "Yedek yok"), String(localized: "\(names) diskine henüz tamamlanmış bir yedek alınmadı."))
            }
            if snapshot.backupHistoryNeedsFullDiskAccess {
                return (unreadable, String(localized: "Hedef: \(names). Son yedeğin zamanı okunamadı; MacPocket’e Tam Disk Erişimi verirsen görünür."))
            }
            return (unreadable, String(localized: "Hedef: \(names). Son yedeğin zamanı okunamadı."))
        }
        let when = relative(last, to: snapshot.checkedAt)
        if state.running { return (when, String(localized: "Yedekleme şu an sürüyor; son tamamlanan yedek \(names) diskinde.")) }
        if snapshot.backupIsOld { return (when, String(localized: "Son yedek bir haftadan eski; \(names) diskini bağlamayı unutmuş olabilirsin.")) }
        return (when, String(localized: "Son yedek \(names) diskinde."))
    }

    private static func helper(_ state: HelperState?) -> (String, String) {
        switch state {
        case .enabled: (String(localized: "Kurulu"), String(localized: "Fan denetimi için yönetici yetkisiyle çalışıyor. Giriş Öğeleri’nden kapatabilirsin."))
        case .needsApproval: (String(localized: "Onay bekliyor"), String(localized: "Kuruldu ama Giriş Öğeleri’nde izin verilmedi; fan denetimi çalışmaz."))
        case .notInstalled: (String(localized: "Kurulu değil"), String(localized: "MacPocket yönetici yetkisiyle çalışan bir şey kurmadı."))
        case nil: (unreadable, String(localized: "Yardımcı servisin durumu okunamadı."))
        }
    }

    /// "12 gün önce", counted from when the page read the state, in the largest whole unit up to days: a named
    /// style would say "last week" for anything from 7 to 13 days, too vague for the age of a backup.
    static func relative(_ date: Date, to now: Date) -> String {
        let seconds = max(0, now.timeIntervalSince(date))
        let components: DateComponents = switch seconds {
        case ..<60: DateComponents(second: -Int(seconds))
        case ..<3_600: DateComponents(minute: -Int(seconds / 60))
        case ..<86_400: DateComponents(hour: -Int(seconds / 3_600))
        default: DateComponents(day: -Int(seconds / 86_400))
        }
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = pocketLocale
        formatter.unitsStyle = .full
        return formatter.localizedString(from: components)
    }
}
