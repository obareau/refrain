import Foundation

/// Ce qu'on tire du fichier texte qui accompagne un morceau.
struct Sheet {
    var title = ""
    var artist = ""
    var suno = ""
    var lyrics = ""
    var style = ""
    var duration: Double?

    /// Format de l'export Suno : des sections « --- Nom --- », puis la réponse
    /// brute de l'API en JSON. Un texte sans ces sections est pris tel quel.
    init(text raw: String) {
        let text = raw.replacingOccurrences(of: "\r\n", with: "\n")
        let parts = text.components(separatedBy: "--- Raw API Response ---")
        let head = parts[0]
        guard parts.count > 1 || head.contains("--- Track Information ---") else {
            lyrics = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return
        }
        let lines = head.components(separatedBy: "\n")
        func field(_ key: String) -> String {
            lines.first { $0.hasPrefix(key) }?.dropFirst(key.count).trimmingCharacters(in: .whitespaces) ?? ""
        }
        title = field("Title:")
        artist = field("Artist:")
        suno = field("Track ID:")
        if let start = head.range(of: "--- Lyrics ---") {
            var body = String(head[start.upperBound...])
            if let cover = body.range(of: "\nCover Art URL:", options: .backwards) {
                body = String(body[..<cover.lowerBound])
            }
            lyrics = body.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let json = parts.dropFirst().joined(separator: "--- Raw API Response ---")
        if let root = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
           let meta = root["metadata"] as? [String: Any] {
            style = (meta["tags"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            duration = meta["duration"] as? Double
        }
    }

    init() {}

    static func read(_ url: URL) -> Sheet {
        guard let data = try? Data(contentsOf: url) else { return Sheet() }
        return Sheet(text: String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self))
    }
}

struct Track: Identifiable, Equatable {
    var id: Int            // stable pendant la session, même après un renommage
    var audio: URL
    var text: URL?
    var folder: String     // chemin relatif à la racine, "" pour la racine
    var name: String
    var lyrics: String
    var style: String
    var duration: Double?
    var tags: [String] = []
    var bpm: Int?
    var artist = ""
    var suno = ""

    static func == (a: Track, b: Track) -> Bool { a.id == b.id && a.audio == b.audio && a.text == b.text }

    /// Nom affiché : le nom du fichier fait foi, sauf « Unknown-… » posé par
    /// l'export, où l'on reprend le vrai titre (avec le numéro de doublon).
    static func displayName(file: String, title: String) -> String {
        guard file.hasPrefix("Unknown-") else { return file }
        let bare = String(file.dropFirst(8))
        guard !title.isEmpty else { return bare.replacingOccurrences(of: "_", with: " ") }
        if let n = copyNumber(bare) { return "\(title) (\(n.number))" }
        return title
    }

    /// « X (2) » → ("X", "2")
    static func copyNumber(_ s: String) -> (base: String, number: String)? {
        guard s.hasSuffix(")"), let open = s.range(of: " (", options: .backwards) else { return nil }
        let number = s[open.upperBound...].dropLast()
        guard !number.isEmpty, number.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return (String(s[..<open.lowerBound]), String(number))
    }
}

enum Scanner {
    static let extensions: Set<String> = ["m4a", "mp4a", "mp4", "mp3", "aac", "wav", "aif", "aiff"]

    /// Noms possibles du texte d'un morceau, du plus précis au plus général.
    static func textNames(for audio: String) -> [String] {
        let ns = audio as NSString
        let base = ns.deletingPathExtension, ext = ns.pathExtension
        var names = ["\(audio).txt"]
        // Les doublons du navigateur : « X (1).m4a » va avec « X.m4a (1).txt ».
        if let c = Track.copyNumber(base) { names.append("\(c.base).\(ext) (\(c.number)).txt") }
        names.append("\(base).txt")
        return names
    }

    static func isDirectory(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
    }

    static func scan(_ root: URL) throws -> (tracks: [Track], folders: [String]) {
        // Échoue clairement si le dossier est absent ou refusé par macOS.
        _ = try FileManager.default.contentsOfDirectory(atPath: root.path)
        var byFolder: [URL: [URL]] = [:]
        var folders: [String] = []
        var depth: [URL: Int] = [:]   // profondeur sous la racine, sûre même avec des liens symboliques
        let walker = FileManager.default.enumerator(at: root.resolvingSymlinksInPath(), includingPropertiesForKeys: [.isDirectoryKey],
                                                    options: [.skipsHiddenFiles, .skipsPackageDescendants])
        while let url = walker?.nextObject() as? URL {
            let dir = url.deletingLastPathComponent()
            byFolder[dir, default: []].append(url)
            let level = walker?.level ?? 1
            depth[dir] = level - 1
            if isDirectory(url) { folders.append(url.pathComponents.suffix(level).joined(separator: "/")) }
        }
        var tracks: [Track] = []
        for (dir, files) in byFolder {
            // Les String Swift se comparent par équivalence canonique : é composé
            // ou décomposé, c'est la même clé.
            let texts = Dictionary(files.filter { $0.pathExtension.lowercased() == "txt" }
                .map { ($0.lastPathComponent, $0) }, uniquingKeysWith: { a, _ in a })
            let folder = dir.pathComponents.suffix(depth[dir] ?? 0).joined(separator: "/")
            for audio in files where extensions.contains(audio.pathExtension.lowercased()) {
                let text = textNames(for: audio.lastPathComponent).lazy.compactMap { texts[$0] }.first
                let sheet = text.map(Sheet.read) ?? Sheet()
                let file = audio.deletingPathExtension().lastPathComponent
                let tags = Tags.read(sheet.style)
                tracks.append(Track(id: 0, audio: audio, text: text, folder: folder,
                                    name: Track.displayName(file: file, title: sheet.title),
                                    lyrics: sheet.lyrics, style: sheet.style, duration: sheet.duration,
                                    tags: tags.tags, bpm: tags.bpm, artist: sheet.artist, suno: sheet.suno))
            }
        }
        return (tracks.sorted(by: order), folders)
    }

    static func order(_ a: Track, _ b: Track) -> Bool {
        let f = a.folder.localizedStandardCompare(b.folder)
        if f != .orderedSame { return f == .orderedAscending }
        let n = a.name.localizedStandardCompare(b.name)
        return n == .orderedSame ? a.audio.path < b.audio.path : n == .orderedAscending
    }
}
