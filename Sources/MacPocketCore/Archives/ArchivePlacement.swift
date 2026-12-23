import Foundation

/// Names what comes out of an archive the way Archive Utility does.
enum ArchivePlacement {
    /// The folder for an archive with several top-level items: its name without the extension and the part number.
    static func folderName(forArchive fileName: String) -> String { RARVolumeName(fileName: fileName).base }

    /// `name`, or the first of `name 2`, `name 3`… that is free. A file keeps its extension at the end; a folder's
    /// name has none, whatever dots it holds.
    static func freeName(_ name: String, isFolder: Bool, isTaken: (String) -> Bool) -> String {
        guard isTaken(name) else { return name }
        let path = name as NSString
        let fileExtension = isFolder ? "" : path.pathExtension
        let stem = fileExtension.isEmpty ? name : path.deletingPathExtension
        var number = 2
        while true {
            let candidate = "\(stem) \(number)" + (fileExtension.isEmpty ? "" : ".\(fileExtension)")
            if !isTaken(candidate) { return candidate }
            number += 1
        }
    }
}
