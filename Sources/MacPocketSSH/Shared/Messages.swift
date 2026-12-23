import Foundation
import SSHConfigKit

/// Turns the package's typed results into localized, user-facing text.
enum Messages {
    static func text(for issue: DraftIssue) -> String {
        switch issue {
        case .controlCharacter(let field): String(localized: "SSH.issue.controlCharacter %@", defaultValue: "“\(field)” satır sonu veya kontrol karakteri içeriyor.")
        case .emptyAlias: String(localized: "SSH.issue.emptyAlias", defaultValue: "Alias boş olamaz.")
        case .aliasHasWhitespace: String(localized: "SSH.issue.aliasHasWhitespace", defaultValue: "Alias boşluk içeremez.")
        case .duplicateAlias(let alias): String(localized: "SSH.issue.duplicateAlias %@", defaultValue: "“\(alias)” başka bir host tarafından kullanılıyor.")
        case .invalidPort(let port): String(localized: "SSH.issue.invalidPort %@", defaultValue: "“\(port)” geçerli bir port değil (1–65535).")
        case .invalidDirectiveKey(let key): String(localized: "SSH.issue.invalidDirectiveKey %@", defaultValue: "“\(key)” geçerli bir seçenek adı değil.")
        case .forbiddenDirectiveKey(let key): String(localized: "SSH.issue.forbiddenDirectiveKey %@", defaultValue: "“\(key)” burada seçenek olarak eklenemez.")
        case .emptyDirectiveValue(let key): String(localized: "SSH.issue.emptyDirectiveValue %@", defaultValue: "“\(key)” için bir değer gerekli.")
        case .valueStartsComment(let key): String(localized: "SSH.issue.valueStartsComment %@", defaultValue: "“\(key)” değerinde bir sözcüğün başında “#” var; ssh gerisini yorum olarak okur. O kısmı çift tırnak içine al.")
        case .duplicateAliasCaseOnly(let alias): String(localized: "SSH.issue.lint.duplicateCaseOnly %@", defaultValue: "“\(alias)” başka bir Host bloğundan yalnızca büyük/küçük harfle ayrılıyor; ssh bunları farklı hostlar sayar.")
        case .identityFileMissing(let path): String(localized: "SSH.issue.identityFileMissing %@", defaultValue: "Anahtar dosyası bulunamadı: \(path)")
        case .duplicateFieldKey(let key): String(localized: "SSH.issue.duplicateFieldKey %@", defaultValue: "\(key) birden fazla kez geçiyor. ssh dosyadaki ilk değeri kullanır; bu, yukarıdaki alandaki değer olmayabilir.")
        }
    }

    static func text(for issue: HostIssue) -> String {
        switch issue {
        case .missingIdentityFile(let path): String(localized: "SSH.issue.lint.missingIdentityFile %@", defaultValue: "IdentityFile bulunamadı: \(path)")
        case .duplicateAlias(let alias, let isFirst):
            isFirst ? String(localized: "SSH.issue.lint.duplicateFirst %@", defaultValue: "“\(alias)” sonraki Host bloklarında da var; onlar yalnızca bu blokta olmayan ayarları ekler.") : String(localized: "SSH.issue.lint.duplicateLater %@", defaultValue: "“\(alias)” daha önceki bir Host bloğunda zaten tanımlı; oradaki değerler bu bloğun önüne geçer.")
        case .duplicateAliasCaseOnly(let alias): String(localized: "SSH.issue.lint.duplicateCaseOnly %@", defaultValue: "“\(alias)” başka bir Host bloğundan yalnızca büyük/küçük harfle ayrılıyor; ssh bunları farklı hostlar sayar.")
        case .unencryptedKey(let path): String(localized: "SSH.issue.lint.unencryptedKey %@", defaultValue: "Parolasız özel anahtar: \(path)")
        case .keyPermissionsTooOpen(let path): String(localized: "SSH.issue.lint.keyPermissions %@", defaultValue: "Anahtarı başkaları da okuyabiliyor; ssh bu anahtarı reddeder: \(path)")
        case .keyInSyncedFolder(let path): String(localized: "SSH.issue.lint.keySynced %@", defaultValue: "Özel anahtar bulut senkron klasöründe; kopyaları başka cihazlara ve buluta gider: \(path)")
        case .shadowed(let key, let source): shadowedText(key: key, source: source)
        }
    }

    private static func shadowedText(key: String, source: OptionSource) -> String {
        switch source {
        case .otherHost(let patterns):
            let header = "Host " + patterns.joined(separator: " ")
            return String(localized: "SSH.issue.lint.shadowedHost %@ %@", defaultValue: "ssh bu bloğun \(key) değerini kullanmaz: daha önce gelen “\(header)” bloğu bu hosta da uyar ve ssh ilk bulduğu değeri kullanır. Bu bloğu onun üstüne taşı.")
        case .global:
            return String(localized: "SSH.issue.lint.shadowedGlobal %@", defaultValue: "ssh bu bloğun \(key) değerini kullanmaz: dosyanın başında, ilk Host satırından önce aynı ayar var.")
        case .thisBlock, .include:
            return String(localized: "SSH.issue.lint.shadowed %@", defaultValue: "ssh bu bloğun \(key) değerini kullanmaz; daha önce bulduğu değeri kullanır.")
        }
    }

    static func text(for error: ConfigEditError) -> String {
        switch error {
        case .hostNotFound: String(localized: "SSH.edit.hostNotFound", defaultValue: "Bu host artık dosyada yok.")
        case .controlCharacter: String(localized: "SSH.edit.controlCharacter", defaultValue: "Değerler satır sonu veya kontrol karakteri içeremez.")
        case .invalidDirectiveKey(let key): text(for: DraftIssue.invalidDirectiveKey(key))
        case .forbiddenDirectiveKey(let key): text(for: DraftIssue.forbiddenDirectiveKey(key))
        case .invalidAlias(let alias): String(localized: "SSH.edit.invalidAlias %@", defaultValue: "“\(alias)” geçerli bir alias değil.")
        }
    }

    static func text(for error: ConfigStoreError) -> String {
        switch error {
        case .notEditable: String(localized: "SSH.store.notEditable", defaultValue: "Dosya şu anki durumunda düzenlenemez.")
        case .conflict, .writeFailed(.conflict): String(localized: "SSH.store.conflict", defaultValue: "Dosya başka bir program tarafından değiştirildi.")
        case .validationFailed(let message): String(localized: "SSH.store.validationFailed %@", defaultValue: "ssh yapılandırmayı reddetti:\n\(message)")
        case .validationTimedOut: String(localized: "SSH.store.validationTimedOut", defaultValue: "ssh ile doğrulama zaman aşımına uğradı.")
        case .writeFailed(.backupFailed(let detail)): String(localized: "SSH.store.backupFailed %@", defaultValue: "Yedek oluşturulamadığı için hiçbir şey yazılmadı: \(detail)")
        case .writeFailed(.writeFailed(let detail)): String(localized: "SSH.store.writeFailed %@", defaultValue: "Dosya yazılamadı: \(detail)")
        case .saveCancelled: String(localized: "SSH.store.saveCancelled", defaultValue: "Dosya yeniden yüklendiği için kaydetme iptal edildi.")
        case .saveInProgress: String(localized: "SSH.store.saveInProgress", defaultValue: "Zaten bir kaydetme işlemi sürüyor.")
        case .validatorUnavailable(let detail): String(localized: "SSH.store.validatorUnavailable %@", defaultValue: "Dosyayı doğrulamak için ssh çalıştırılamadı: \(detail)")
        }
    }

    static func text(for error: KnownHostsStoreError) -> String {
        switch error {
        case .notEditable: String(localized: "SSH.knownHosts.notEditable", defaultValue: "Bu known_hosts dosyası değiştirilemez.")
        case .staleSelection: String(localized: "SSH.knownHosts.staleSelection", defaultValue: "known_hosts dosyası değişti. Liste yenilendi; kayıtları yeniden seç.")
        case .conflict, .writeFailed(.conflict): String(localized: "SSH.knownHosts.conflict", defaultValue: "known_hosts dosyası başka bir program tarafından değiştirildi. Yeniden yüklendi ve hiçbir şey silinmedi.")
        case .writeFailed(.backupFailed(let detail)): String(localized: "SSH.store.backupFailed %@", defaultValue: "Yedek oluşturulamadığı için hiçbir şey yazılmadı: \(detail)")
        case .writeFailed(.writeFailed(let detail)): String(localized: "SSH.store.writeFailed %@", defaultValue: "Dosya yazılamadı: \(detail)")
        }
    }

    /// known_hosts load states: a missing file is normal (ssh creates it), not an error.
    static func knownHostsLoadText(for state: ConfigLoadState) -> String? {
        switch state {
        case .loaded: nil
        case .missing: String(localized: "SSH.knownHosts.missing", defaultValue: "Henüz known_hosts dosyası yok. ssh ilk bağlantıda oluşturur.")
        case .notUTF8: String(localized: "SSH.knownHosts.notUTF8", defaultValue: "known_hosts dosyası geçerli UTF-8 değil. Kayıtları gösterilemez ve dosya hiçbir zaman yeniden yazılmaz.")
        case .unreadable(let detail): String(localized: "SSH.knownHosts.unreadable %@", defaultValue: "known_hosts dosyası okunamadı: \(detail)")
        }
    }

    static func text(for state: ConfigLoadState) -> String? {
        switch state {
        case .loaded: nil
        case .missing: String(localized: "SSH.load.missing", defaultValue: "Config dosyası henüz yok.")
        case .notUTF8: String(localized: "SSH.load.notUTF8", defaultValue: "Dosya geçerli UTF-8 değil. Salt okunur gösteriliyor ve asla yeniden yazılmayacak.")
        case .unreadable(let detail): String(localized: "SSH.load.unreadable %@", defaultValue: "Dosya okunamadı: \(detail)")
        }
    }

    static func text(for outcome: ValidationOutcome) -> String {
        switch outcome {
        case .valid: String(localized: "SSH.validation.valid", defaultValue: "ssh bu yapılandırmayı kabul ediyor.")
        case .invalid(let message): text(for: ConfigStoreError.validationFailed(message))
        case .timedOut: text(for: ConfigStoreError.validationTimedOut)
        case .validatorUnavailable(let detail): text(for: ConfigStoreError.validatorUnavailable(detail))
        }
    }

    static func text(for error: HostResolverError) -> String {
        switch error {
        case .failed(let detail): String(localized: "SSH.hostKeyRemoval.resolveFailed %@", defaultValue: "ssh bu host'u çözümleyemedi: \(detail)")
        case .timedOut: String(localized: "SSH.hostKeyRemoval.resolveTimedOut", defaultValue: "ssh -G 5 saniye içinde yanıt vermedi.")
        case .unparsable: String(localized: "SSH.hostKeyRemoval.resolveUnparsable", defaultValue: "ssh -G okunamayan bir çıktı verdi.")
        }
    }


    static func text(for error: KeyManagerError) -> String {
        switch error {
        case .fileExists(let path): String(localized: "SSH.keys.error.fileExists %@", defaultValue: "\(path) konumunda zaten bir dosya var. Hiçbir şeyin üzerine yazılmadı.")
        case .passphraseTooShort: String(localized: "SSH.keys.error.passphraseTooShort", defaultValue: "Parola kullanma ya da en az 5 karakter kullan.")
        case .invalidPassphrase: String(localized: "SSH.keys.error.invalidPassphrase", defaultValue: "Parola satır sonu içeremez.")
        case .wrongPassphrase: String(localized: "SSH.keys.error.wrongPassphrase", defaultValue: "Parola doğru değil.")
        case .passphraseRequired: String(localized: "SSH.keys.error.passphraseRequired", defaultValue: "Bu anahtar şifreli; parola gerekiyor.")
        case .noAgent: String(localized: "SSH.keys.error.noAgent", defaultValue: "ssh-agent çalışmıyor ya da erişilemiyor.")
        case .timedOut: String(localized: "SSH.keys.error.timedOut", defaultValue: "İşlem 30 saniye içinde bitmedi.")
        case .failed(let detail): String(localized: "SSH.keys.error.failed %@", defaultValue: "ssh şunu bildirdi: \(detail)")
        }
    }

    /// One line per permission problem: which item, what is wrong, and what a fix sets.
    static func text(for issue: PermissionIssue, displayPath: String) -> String {
        switch issue.problem {
        case .tooOpen(let mode, let fixed):
            let current = String(mode, radix: 8)
            let target = String(fixed, radix: 8)
            return String(localized: "SSH.permissions.tooOpen %@ %@ %@", defaultValue: "\(displayPath): \(current) → \(target)")
        case .wrongOwner:
            return String(localized: "SSH.permissions.wrongOwner %@", defaultValue: "\(displayPath) başka bir kullanıcıya ait; ssh kullanmayabilir. Yönetici olarak chown ile düzelt.")
        }
    }

    static func text(for status: KeyPairStatus) -> String {
        switch status {
        case .matches: String(localized: "SSH.restore.key.matches", defaultValue: "Özel ve açık anahtar eşleşiyor")
        case .mismatch: String(localized: "SSH.restore.key.mismatch", defaultValue: ".pub dosyası bu anahtara ait değil")
        case .needsPassphrase: String(localized: "SSH.restore.key.needsPassphrase", defaultValue: "Parolalı; agent’a eklerken parola sorulur")
        case .noPublicKey: String(localized: "SSH.restore.key.noPublic", defaultValue: ".pub dosyası yok")
        case .failed(let detail): String(localized: "SSH.restore.key.failed %@", defaultValue: "Denetlenemedi: \(detail)")
        }
    }

    /// What a finished SSH backup holds, and by name what it lacks.
    static func text(for result: SSHExportResult, folder: String) -> String {
        let count = String(result.files.count)
        let done = String(localized: "SSH.export.done.message %@ %@", defaultValue: "\(count) dosya şuraya kopyalandı: \(folder). Yeni Mac’te SSH Ayarları → “Yedekten Geri Yükle…” ile geri yükle.")
        guard !result.skipped.isEmpty else { return done }
        let names = result.skipped.joined(separator: ", ")
        return done + "\n\n" + String(localized: "SSH.export.done.skipped %@", defaultValue: "Yedekte olmayanlar (kopyalanamadı): \(names)")
    }

    static func text(for error: any Error) -> String {
        if let error = error as? ConfigStoreError { return text(for: error) }
        if let error = error as? ConfigEditError { return text(for: error) }
        if let error = error as? KnownHostsStoreError { return text(for: error) }
        if let error = error as? HostResolverError { return text(for: error) }
        if let error = error as? KeyManagerError { return text(for: error) }
        if let error = error as? SSHExportError {
            switch error {
            case .sourceMissing(let path): return String(localized: "SSH.export.error.missing %@", defaultValue: "Yedeklenecek klasör yok: \(path)")
            case .destinationInsideSource: return String(localized: "SSH.export.error.inside", defaultValue: "Yedek, ~/.ssh klasörünün içine kaydedilemez. Başka bir konum seç.")
            }
        }
        if let error = error as? KeyAssignmentError {
            switch error {
            case .hostNotFound(let alias): return String(localized: "SSH.keys.error.hostNotFound %@", defaultValue: "“\(alias)” host'u dosyada bulunamadı.")
            case .pendingFormEdits: return String(localized: "SSH.keys.error.pendingFormEdits", defaultValue: "Önce host formundaki değişiklikleri uygula ya da vazgeç.")
            }
        }
        let detail = error.localizedDescription
        return String(localized: "SSH.error.generic %@", defaultValue: "Beklenmeyen hata: \(detail)")
    }
}
