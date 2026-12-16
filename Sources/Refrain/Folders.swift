import Foundation

/// Ce que contient un dossier, pour l'avertissement avant suppression.
struct FolderContents {
    var tracks = 0, texts = 0, others = 0, folders = 0
    var isEmpty: Bool { tracks + texts + others + folders == 0 }

    init(_ dir: URL) throws {
        _ = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        // Fichiers cachés compris : eux aussi partiraient à la corbeille.
        let walker = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: [.isDirectoryKey])
        while let url = walker?.nextObject() as? URL {
            if url.lastPathComponent == ".DS_Store" { continue }
            if Scanner.isDirectory(url) { folders += 1; continue }
            let ext = url.pathExtension.lowercased()
            if Scanner.extensions.contains(ext) { tracks += 1 } else if ext == "txt" { texts += 1 } else { others += 1 }
        }
    }

    var summary: String {
        func n(_ k: Int, _ one: String, _ many: String) -> String? { k == 0 ? nil : "\(k) \(k == 1 ? one : many)" }
        return [n(tracks, "morceau", "morceaux"), n(texts, "fichier texte", "fichiers texte"),
                n(others, "autre fichier", "autres fichiers"), n(folders, "sous-dossier", "sous-dossiers")]
            .compactMap { $0 }.joined(separator: ", ")
    }
}

/// Place d'un morceau et de son texte dans un autre dossier.
enum Placer {
    /// Garde les noms s'ils sont libres, sinon numérote : « X (1).m4a » et « X (1).m4a.txt ».
    static func targets(audio: URL, text: URL?, in dir: URL) -> (audio: URL, text: URL?, numbered: Bool) {
        let file = audio.lastPathComponent
        if free(file, in: dir) {
            return (dir.appendingPathComponent(file), text.map { dir.appendingPathComponent($0.lastPathComponent) }, false)
        }
        let full = audio.deletingPathExtension().lastPathComponent
        let base = Track.copyNumber(full)?.base ?? full
        var n = 1
        while !free("\(base) (\(n)).\(audio.pathExtension)", in: dir) { n += 1 }
        let name = "\(base) (\(n)).\(audio.pathExtension)"
        return (dir.appendingPathComponent(name), text.map { _ in dir.appendingPathComponent("\(name).txt") }, true)
    }

    /// Ni le morceau, ni aucun texte qui serait pris pour le sien.
    private static func free(_ file: String, in dir: URL) -> Bool {
        ([file] + Scanner.textNames(for: file)).allSatisfy {
            !FileManager.default.fileExists(atPath: dir.appendingPathComponent($0).path)
        }
    }

    static func text(for audio: URL) -> URL? {
        let dir = audio.deletingLastPathComponent()
        return Scanner.textNames(for: audio.lastPathComponent).map { dir.appendingPathComponent($0) }
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }
}
