import Foundation

/// What came of reading the text in a copied image.
enum ClipboardTextCopyOutcome: Equatable, Sendable {
    case copied(String)
    case noText
    /// The image file is gone or damaged.
    case imageMissing
    case failed(String)

    /// The toast that says it, like the one after Copy Text on a screenshot.
    var notice: (message: String, symbol: String) {
        switch self {
        case let .copied(text): (String(localized: "Panoya kopyalandı: \(String(text.prefix(60)))"), "text.viewfinder")
        case .noText: (String(localized: "Görselde metin bulunamadı"), "questionmark.circle")
        case .imageMissing: (String(localized: "Görsel okunamadı."), "exclamationmark.triangle")
        case let .failed(reason): (String(localized: "Metin okunamadı: \(reason)"), "exclamationmark.triangle")
        }
    }
}
