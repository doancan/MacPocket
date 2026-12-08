import Foundation

/// What the Compose files on this Mac say they need, so an image a project still names is never offered.
/// The reader is line-based and conservative: anything it cannot read makes the whole folder's images count
/// as referenced.
enum SystemDataDockerCompose {
    struct References: Equatable {
        /// `name:tag`, normalised.
        var images = Set<String>()
        /// Repositories that count with any tag (images a project builds itself).
        var repositories = Set<String>()
        /// Repository name prefixes, for files that could not be read.
        var prefixes = Set<String>()
        /// A file used something this reader does not follow (variables, merges, includes, digest-only images), so
        /// what the projects name is not known and no image may be offered.
        var unresolved = false

        mutating func formUnion(_ other: References) {
            images.formUnion(other.images)
            repositories.formUnion(other.repositories)
            prefixes.formUnion(other.prefixes)
            unresolved = unresolved || other.unresolved
        }

        func contains(repository: String, tag: String) -> Bool {
            let name = SystemDataDockerCompose.normalizedRepository(repository)
            return images.contains(name + ":" + tag) || repositories.contains(name) || prefixes.contains { name.hasPrefix($0) }
        }
    }

    /// File names Compose reads: `compose.yaml`, `docker-compose.yml`, and the overrides next to them.
    static func isComposeFileName(_ name: String) -> Bool {
        name.wholeMatch(of: #/(?:docker-)?compose(?:\.[A-Za-z0-9_-]+)*\.ya?ml/#) != nil
    }

    /// Docker Hub's official images are the same image with or without the registry and `library/` parts.
    static func normalizedRepository(_ repository: String) -> String {
        var name = repository.lowercased()
        for prefix in ["index.docker.io/", "registry-1.docker.io/", "docker.io/"] where name.hasPrefix(prefix) { name.removeFirst(prefix.count) }
        if name.hasPrefix("library/") { name.removeFirst("library/".count) }
        return name
    }

    /// `redis` is `redis:latest`; a digest after `@` does not change which image is meant.
    static func normalizedReference(_ image: String) -> (repository: String, tag: String) {
        let withoutDigest = image.split(separator: "@", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? image
        let lastSlash = withoutDigest.lastIndex(of: "/") ?? withoutDigest.startIndex
        if let colon = withoutDigest[lastSlash...].lastIndex(of: ":") {
            return (normalizedRepository(String(withoutDigest[..<colon])), String(withoutDigest[withoutDigest.index(after: colon)...]))
        }
        return (normalizedRepository(withoutDigest), "latest")
    }

    /// `name@sha256:…` without a tag: the image is found by digest, so the tag it carries locally is unknown.
    static func isDigestOnly(_ image: String) -> Bool {
        guard let at = image.firstIndex(of: "@") else { return false }
        let name = image[..<at]
        let lastSlash = name.lastIndex(of: "/") ?? name.startIndex
        return !name[lastSlash...].contains(":")
    }

    /// Compose's own project name rule: lower case, only letters, digits, `-` and `_`.
    static func projectName(_ raw: String) -> String {
        String(raw.lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") })
    }

    /// The images one Compose file names. `contents` nil (unreadable) or a file with no services this reader
    /// understands falls back to the folder name as a prefix, so everything that folder's project could have
    /// built or pulled stays.
    static func references(contents: String?, folderName: String) -> References {
        let fallback = References(prefixes: projectName(folderName).isEmpty ? [] : [projectName(folderName)])
        guard let contents else { return fallback }
        var result = References()
        var projectNameValue: String?
        var inServices = false
        var serviceIndent: Int?
        var propertyIndent: Int?
        var current: (name: String, image: String?, builds: Bool)?
        var sawService = false
        var services: [(name: String, image: String?, builds: Bool)] = []

        func finishService() { if let current { services.append(current) }; current = nil; propertyIndent = nil }

        for rawLine in contents.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let line = stripComment(String(rawLine))
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, trimmed != "---" else { continue }
            let indent = line.prefix { $0 == " " }.count
            guard let (key, value) = keyValue(trimmed) else { continue }
            if indent == 0 {
                finishService()
                inServices = key == "services"
                serviceIndent = nil
                if key == "include" || (key == "services" && !value.isEmpty) { result.unresolved = true }
                if key == "name", !value.isEmpty, !value.contains("$") { projectNameValue = projectName(value) }
                continue
            }
            guard inServices else { continue }
            if key == "<<" || key == "extends" { result.unresolved = true }
            if serviceIndent == nil { serviceIndent = indent }
            if indent == serviceIndent {
                finishService()
                sawService = true
                current = (key, nil, false)
            } else if var service = current, indent > (serviceIndent ?? 0) {
                if propertyIndent == nil { propertyIndent = indent }
                guard indent == propertyIndent else { continue }
                if key == "image" { service.image = value }
                if key == "build" { service.builds = true }
                current = service
            }
        }
        finishService()
        guard sawService, !result.unresolved else {
            var unreadable = fallback
            unreadable.unresolved = result.unresolved
            return unreadable
        }

        let project = projectNameValue.flatMap { $0.isEmpty ? nil : $0 } ?? projectName(folderName)
        for service in services {
            if let image = service.image, !image.isEmpty {
                if image.contains("$") || isDigestOnly(image) {
                    result.unresolved = true
                } else {
                    let reference = normalizedReference(image)
                    result.images.insert(reference.repository + ":" + reference.tag)
                }
            }
            if service.builds {
                let name = projectName(service.name)
                result.repositories.formUnion(["\(project)-\(name)", "\(project)_\(name)"])
            }
        }
        return result
    }

    /// The Compose project and file list a container's labels name (`key=value` pairs joined with commas; a
    /// file list is itself comma-joined, so the following absolute `.yml` pieces belong to it).
    static func composeLabels(_ labels: String) -> (project: String?, files: [String]) {
        var project: String?
        var files: [String] = []
        var inFiles = false
        for piece in labels.split(separator: ",").map(String.init) {
            if let value = piece.removingPrefix("com.docker.compose.project.config_files=") {
                inFiles = true
                files.append(value)
            } else if piece.contains("="), !piece.hasPrefix("/") {
                inFiles = false
                if let value = piece.removingPrefix("com.docker.compose.project=") { project = projectName(value) }
            } else if inFiles, piece.hasPrefix("/") {
                files.append(piece)
            }
        }
        return (project, files.filter { $0.hasPrefix("/") && !$0.contains("\0") })
    }

    // MARK: Finding the files

    static let maximumFileBytes = 1_000_000
    /// The one hidden folder a Compose file is kept in (`.devcontainer/compose.yaml`).
    static let devContainerFolder = ".devcontainer"

    /// Every Compose file in the usual project folders (the same places and depth as the project search), plus
    /// `extraFiles`, read and parsed. Nil when the search was cut short or cancelled: a project that was not
    /// seen could still name an image.
    static func referencesInProjects(home: URL, roots: [String], extraFiles: Set<String>, projectNames: Set<String>,
                                     control: StorageScanControl) -> References? {
        let fm = FileManager.default
        var files = extraFiles
        var visited = 0
        var complete = true
        func walk(_ directory: String, depth: Int) {
            guard depth <= SystemDataProjectFinder.maximumDepth, !control.isCancelled else { complete = complete && !control.isCancelled; return }
            guard visited < SystemDataProjectFinder.maximumDirectories else { complete = false; return }
            guard let names = try? fm.contentsOfDirectory(atPath: directory) else {
                // A project folder that cannot be listed (privacy-protected, denied) may hold the file that matters.
                if depth == 0 { complete = false }
                return
            }
            visited += 1
            for name in names {
                if isComposeFileName(name) { files.insert(directory + "/" + name); continue }
                guard !name.hasPrefix(".") || name == devContainerFolder, name != "node_modules", !SystemDataProjectFinder.skippedDirectoryNames.contains(name),
                      !SystemDataProjectFinder.leafExtensions.contains((name as NSString).pathExtension.lowercased()),
                      SystemDataProjectFinder.isRealDirectory(directory + "/" + name) else { continue }
                walk(directory + "/" + name, depth: depth + 1)
            }
        }
        for root in roots {
            let path = home.appending(path: root, directoryHint: .isDirectory).path
            if SystemDataProjectFinder.isRealDirectory(path) { walk(path, depth: 0) }
        }
        guard complete else { return nil }
        var result = References(prefixes: Set(projectNames.filter { !$0.isEmpty }))
        for file in files.sorted() {
            let folder = URL(fileURLWithPath: file).deletingLastPathComponent().lastPathComponent
            result.formUnion(references(contents: readSmallFile(file), folderName: folder))
        }
        return result.unresolved ? nil : result
    }

    private static func readSmallFile(_ path: String) -> String? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path), (attributes[.size] as? Int ?? .max) <= maximumFileBytes else { return nil }
        return try? String(contentsOfFile: path, encoding: .utf8)
    }

    // MARK: Line reading

    private static func stripComment(_ line: String) -> String {
        var inSingle = false, inDouble = false
        var previous: Character = " "
        for (offset, character) in line.enumerated() {
            if character == "'" && !inDouble { inSingle.toggle() }
            if character == "\"" && !inSingle { inDouble.toggle() }
            if character == "#", !inSingle, !inDouble, previous == " " || offset == 0 {
                return String(line.prefix(offset))
            }
            previous = character
        }
        return line
    }

    /// `key: value` with the value unquoted; nil for list items and anything without a colon.
    private static func keyValue(_ trimmed: String) -> (String, String)? {
        guard !trimmed.hasPrefix("-"), let colon = trimmed.firstIndex(of: ":") else { return nil }
        let key = String(trimmed[..<colon]).trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
        var value = String(trimmed[trimmed.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
        if value.count >= 2, let first = value.first, first == value.last, first == "\"" || first == "'" { value = String(value.dropFirst().dropLast()) }
        return key.isEmpty ? nil : (key, value)
    }
}

private extension String {
    func removingPrefix(_ prefix: String) -> String? { hasPrefix(prefix) ? String(dropFirst(prefix.count)) : nil }
}
