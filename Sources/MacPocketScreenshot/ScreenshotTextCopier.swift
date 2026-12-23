import AppKit
import MacPocketCore

/// "Copy Text": reads the text in a capture on this Mac, away from the main thread, and puts it on the clipboard.
@MainActor
struct ScreenshotTextCopier {
    var read: @Sendable (CGImage) throws -> String
    var pasteboard: NSPasteboard

    static var live: ScreenshotTextCopier { ScreenshotTextCopier(read: ScreenTextReader.text(in:), pasteboard: .general) }

    enum Outcome: Equatable {
        case copied(String)
        case noText

        /// The toast after reading; the copied one matches Grab from Screen's.
        var notice: (message: String, symbol: String) {
            switch self {
            case let .copied(text): (String(localized: "Panoya kopyalandı: \(String(text.prefix(60)))"), "text.viewfinder")
            case .noText: (String(localized: "Görüntüde metin bulunamadı"), "questionmark.circle")
            }
        }
    }

    /// Leaves the clipboard alone when there is no text, or when the caller was cancelled while Vision was reading.
    func copy(from image: CGImage) async throws -> Outcome {
        let read = read
        let reading = Task.detached(priority: .userInitiated) { try read(image) }
        let text = try await withTaskCancellationHandler { try await reading.value } onCancel: { reading.cancel() }
            .trimmingCharacters(in: .whitespacesAndNewlines)
        try Task.checkCancellation()
        guard !text.isEmpty else { return .noText }
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        return .copied(text)
    }
}
