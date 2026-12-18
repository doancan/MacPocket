import Foundation

/// Finds the first nonblank line without splitting every remaining line in a large clipboard entry.
enum ClipboardTextPreview {
    static let titleLength = 200
    /// Rows ask for the title on every render; looking at this many characters is enough for any real title.
    static let scanLimit = 4_096

    static func title(_ text: String) -> String {
        boundedTitle(text) ?? fullTitle(text)
    }

    /// The title from the first `scanLimit` characters, or nil when they cannot decide it (the first line runs past
    /// them and holds fewer than `titleLength` characters there, or they are all blank).
    private static func boundedTitle(_ text: String) -> String? {
        let window = text.prefix(scanLimit)
        let wholeText = window.endIndex == text.endIndex
        var start = window.startIndex
        while start < window.endIndex {
            let end = window[start...].firstIndex(where: \.isNewline) ?? window.endIndex
            let line = window[start..<end].trimmingCharacters(in: .whitespaces)
            if !line.isEmpty {
                // A line cut by the window may lose trailing spaces the whole line keeps; enough characters make that moot.
                guard end < window.endIndex || wholeText || line.count >= titleLength else { return nil }
                return String(line.prefix(titleLength))
            }
            guard end < window.endIndex else { break }
            start = window.index(after: end)
        }
        return wholeText ? String(text.trimmingCharacters(in: .whitespaces).prefix(titleLength)) : nil
    }

    private static func fullTitle(_ text: String) -> String {
        var start = text.startIndex
        while start < text.endIndex {
            let end = text[start...].firstIndex(where: \.isNewline) ?? text.endIndex
            let line = text[start..<end].trimmingCharacters(in: .whitespaces)
            if !line.isEmpty { return String(line.prefix(titleLength)) }
            guard end < text.endIndex else { break }
            start = text.index(after: end)
        }
        // Preserve the existing all-blank fallback, including its newline characters.
        return String(text.trimmingCharacters(in: .whitespaces).prefix(titleLength))
    }
}
