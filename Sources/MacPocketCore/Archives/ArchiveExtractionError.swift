import Foundation

/// Why an archive was not extracted. Nothing is left behind in any of these cases.
public enum ArchiveExtractionError: Error, Equatable, Sendable {
    case notRAR
    case unreadable
    case passwordProtected
    /// The named part of a multi-part archive is not next to the others.
    case missingVolume(String)
    /// The file ends before the archive does, as an interrupted download leaves it.
    case truncated
    case damaged
    /// A valid archive that uses something the system's reader cannot read.
    case unsupported
    case unsafeContents
    /// Two items whose names the destination's volume does not tell apart: one would replace the other.
    case clashingNames(String, String)
    case suspiciousSize
    case notEnoughSpace(needed: Int64)
    case destinationNotWritable
    case cancelled
    case timedOut
    /// Something other than the archive went wrong; says what, as far as it is known.
    case unexpected(String)
}

extension ArchiveExtractionError: LocalizedError {
    /// What the person can do about it; the alert's title already says that the archive was not extracted.
    public var errorDescription: String? {
        switch self {
        case .notRAR: String(localized: "Dosya bir RAR arşivi değil. Doğru dosyayı indirdiğinden emin ol.")
        case .unreadable: String(localized: "Arşiv okunamadı. Dosyayı okuma iznin olduğunu ve diskin bağlı olduğunu denetle.")
        case .passwordProtected:
            String(localized: "Arşiv parola korumalı ve MacPocket parolalı RAR arşivlerini açamıyor. Parola destekleyen bir arşiv uygulaması kullan ya da göndereninden parolasız bir kopya iste.")
        case let .missingVolume(name): String(localized: "Çok parçalı arşivin “\(name)” parçası bulunamadı. Bütün parçaları aynı klasöre koyup yeniden dene.")
        case .truncated: String(localized: "Arşivin sonu eksik; büyük olasılıkla indirme yarım kaldı. Arşivi yeniden indir.")
        case .damaged: String(localized: "Arşiv bozuk. Yeniden indir ya da göndereninden yeni bir kopya iste.")
        case .unsupported:
            String(localized: "Arşiv, macOS’in RAR okuyucusunun desteklemediği bir özellikle hazırlanmış. Başka bir arşiv uygulaması kullan ya da göndereninden ZIP olarak iste.")
        case .unsafeContents: String(localized: "Arşiv, kendi klasörünün dışına dosya yazmaya çalışıyor. Mac’ini korumak için hiçbir şey çıkarılmadı.")
        case let .clashingNames(first, second):
            String(localized: "Arşivdeki “\(first)” ve “\(second)” adları bu diskte aynı sayılıyor; biri diğerinin yerine geçerdi. Hiçbir şey çıkarılmadı. Göndereninden adlardan birini değiştirmesini iste.")
        case .suspiciousSize: String(localized: "Arşiv, boyutuna göre aşırı büyük bir içerik açıyor ve diski doldurmak için hazırlanmış olabilir. Mac’ini korumak için hiçbir şey çıkarılmadı.")
        case let .notEnoughSpace(needed):
            String(localized: "Diskte yeterli boş alan yok. Arşivi çıkarmak için \(needed.formatted(.byteCount(style: .file))) boş alan gerekiyor.")
        case .destinationNotWritable: String(localized: "Arşivin klasörüne yazılamıyor. Dosyaların çıkarılacağı başka bir klasör seç.")
        case .cancelled: String(localized: "İşlem durduruldu.")
        case .timedOut: String(localized: "Süre sınırı aşıldı; işlem durduruldu.")
        case let .unexpected(reason): String(localized: "Beklenmeyen bir sorun çıktı: \(reason) Sorun arşivde olmayabilir; yeniden dene.")
        }
    }
}
