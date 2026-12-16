import Foundation

struct RenameError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// Renomme le morceau ET son texte ensemble, ou rien du tout.
/// Aucun fichier existant n'est jamais écrasé ; le contenu n'est pas modifié.
enum Renamer {
    /// Nom de fichier valable tiré de la saisie : « / » et « : » sont interdits sur Mac.
    static func clean(_ s: String) -> String {
        let flat = s.components(separatedBy: .newlines).joined(separator: " ")
            .components(separatedBy: .controlCharacters).joined()
            .replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespaces)
        return String(flat.drop(while: { $0 == "." }))
    }

    static func targets(for t: Track, name: String) throws -> (audio: URL, text: URL?) {
        let base = clean(name)
        guard !base.isEmpty else { throw RenameError(message: "Le nom est vide.") }
        let dir = t.audio.deletingLastPathComponent()
        let file = "\(base).\(t.audio.pathExtension)"
        guard "\(file).txt".utf8.count <= 255 else { throw RenameError(message: "Le nom est trop long.") }
        let audio = dir.appendingPathComponent(file, isDirectory: false)
        let text = t.text.map { _ in dir.appendingPathComponent("\(file).txt", isDirectory: false) }
        try check(t.audio, audio)
        if let from = t.text, let to = text {
            try check(from, to)
        } else {
            // Sans paroles : ne pas s'approprier un texte orphelin.
            for n in Scanner.textNames(for: file)
            where FileManager.default.fileExists(atPath: dir.appendingPathComponent(n).path) {
                throw RenameError(message: "« \(n) » existe déjà et serait pris pour ses paroles.")
            }
        }
        return (audio, text)
    }

    static func move(audio: (from: URL, to: URL), text: (from: URL, to: URL)?) throws {
        try moveOne(audio.from, audio.to)
        guard let text else { return }
        do { try moveOne(text.from, text.to) } catch {
            do { try moveOne(audio.to, audio.from) } catch {
                throw RenameError(message: "Les paroles n'ont pas pu être renommées, et le morceau est resté sous « \(audio.to.lastPathComponent) ».")
            }
            throw error
        }
    }

    private static func check(_ from: URL, _ to: URL) throws {
        if FileManager.default.fileExists(atPath: to.path), !same(from, to) {
            throw RenameError(message: "« \(to.lastPathComponent) » existe déjà dans ce dossier.")
        }
    }

    private static func moveOne(_ from: URL, _ to: URL) throws {
        if from.lastPathComponent.utf8.elementsEqual(to.lastPathComponent.utf8) { return }
        // Un simple changement de casse vise le même fichier : rename() suffit.
        // Sinon RENAME_EXCL garantit que rien n'est écrasé, même à la dernière seconde.
        let r = same(from, to) ? rename(from.path, to.path) : renamex_np(from.path, to.path, UInt32(RENAME_EXCL))
        guard r == 0 else {
            let code = errno
            throw RenameError(message: code == EEXIST
                ? "« \(to.lastPathComponent) » existe déjà dans ce dossier."
                : "Renommage de « \(from.lastPathComponent) » impossible : \(String(cString: strerror(code))).")
        }
    }

    private static func same(_ a: URL, _ b: URL) -> Bool {
        var x = stat(), y = stat()
        return lstat(a.path, &x) == 0 && lstat(b.path, &y) == 0 && x.st_ino == y.st_ino && x.st_dev == y.st_dev
    }
}
