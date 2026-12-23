import Foundation

/// Un set : une liste ordonnée de morceaux, sans déplacer les fichiers.
struct DJSet: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var items: [Item] = []

    var key: String { Library.key(self) }

    struct Item: Codable, Identifiable, Equatable {
        var path: String
        var suno: String      // identifiant Suno, pour retrouver un fichier renommé ailleurs
        var title: String     // affiché si le fichier est introuvable
        var id: String { path }
        init(_ t: Track) { path = t.audio.path; suno = t.suno; title = t.name }
    }
}

/// Un réglage par fichier JSON : les sets, les étoiles.
enum JSONFile {
    /// Un fichier illisible est mis de côté, jamais écrasé.
    static func load<T: Decodable>(_ url: URL, _ empty: T, what: String) -> (value: T, problem: String?) {
        guard FileManager.default.fileExists(atPath: url.path) else { return (empty, nil) }
        do { return (try JSONDecoder().decode(T.self, from: Data(contentsOf: url)), nil) } catch {
            let aside = url.deletingPathExtension().appendingPathExtension("illisible-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.moveItem(at: url, to: aside)
            return (empty, "Le fichier \(what) est illisible. Il est gardé de côté : \(aside.path)")
        }
    }

    static func save<T: Encodable>(_ value: T, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try e.encode(value).write(to: url, options: .atomic)
    }
}

enum SetFile {
    static var standard: URL {
        if let p = UserDefaults.standard.string(forKey: "setsFile") { return URL(fileURLWithPath: p) }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Refrain/sets.json")
    }

    static func load(_ url: URL) -> (sets: [DJSet], problem: String?) {
        let r = JSONFile.load(url, [DJSet](), what: "des sets")
        return (r.value, r.problem)
    }
    static func save(_ sets: [DJSet], to url: URL) throws { try JSONFile.save(sets, to: url) }
}

extension Library {
    static let setPrefix = "\u{0}set:"
    static func key(_ s: DJSet) -> String { setPrefix + s.id.uuidString }

    var currentSet: DJSet? { folder.flatMap { f in sets.first { Library.key($0) == f } } }
    func tracks(of s: DJSet) -> [Track] { s.items.compactMap { byPath[$0.path] } }

    private func checked(_ raw: String, except: UUID? = nil) throws -> String {
        let name = Renamer.clean(raw)
        guard !name.isEmpty else { throw RenameError(message: "Le nom est vide.") }
        guard name.utf8.count <= 200 else { throw RenameError(message: "Le nom est trop long.") }
        guard !sets.contains(where: { $0.id != except && $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) else {
            throw RenameError(message: "Un set s'appelle déjà « \(name) ».")
        }
        return name
    }

    @discardableResult
    func createSet(_ raw: String, with list: [Track] = []) throws -> DJSet {
        let s = DJSet(name: try checked(raw), items: list.map(DJSet.Item.init))
        sets.append(s)
        sets.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return s
    }

    func renameSet(_ id: UUID, to raw: String) throws {
        let name = try checked(raw, except: id)
        edit(id) { $0.name = name }
        sets.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func edit(_ id: UUID, _ change: (inout DJSet) -> Void) {
        guard let i = sets.firstIndex(where: { $0.id == id }) else { return }
        var s = sets[i]
        change(&s)
        if s != sets[i] { sets[i] = s }
    }

    /// Ajoute à la fin, dans l'ordre de la liste affichée. Un morceau n'y est qu'une fois.
    func add(_ ids: Set<Int>, to set: UUID) {
        let shown = visible.filter { ids.contains($0.id) }
        let rest = tracks.filter { t in ids.contains(t.id) && !shown.contains { $0.id == t.id } }
        edit(set) { s in
            for t in shown + rest where !s.items.contains(where: { $0.path == t.audio.path }) { s.items.append(DJSet.Item(t)) }
        }
    }

    func remove(_ paths: Set<String>, from set: UUID) { edit(set) { $0.items.removeAll { paths.contains($0.path) } } }

    /// Monte ou descend d'un cran les morceaux choisis.
    func shift(_ paths: Set<String>, by d: Int, in set: UUID) {
        edit(set) { s in
            let order = d < 0 ? Array(s.items.indices) : s.items.indices.reversed()
            for i in order where paths.contains(s.items[i].path) {
                let j = i + d
                if s.items.indices.contains(j), !paths.contains(s.items[j].path) { s.items.swapAt(i, j) }
            }
        }
    }

    func deleteSet(_ id: UUID) {
        if currentSet?.id == id { folder = Library.all }
        sets.removeAll { $0.id == id }
    }

    /// Après une lecture du dossier : retrouve par leur identifiant Suno les
    /// morceaux renommés ou déplacés hors de Refrain.
    func healSets() {
        let bySuno = Dictionary(grouping: tracks.filter { !$0.suno.isEmpty }, by: \.suno)
        var all = sets
        for i in all.indices {
            for j in all[i].items.indices {
                let item = all[i].items[j]
                guard byPath[item.path] == nil, let found = bySuno[item.suno], found.count == 1,
                      !all[i].items.contains(where: { $0.path == found[0].audio.path }) else { continue }
                all[i].items[j] = DJSet.Item(found[0])
            }
        }
        if all != sets { sets = all }
    }

    func followInSets(_ old: URL, _ t: Track) {
        var all = sets
        for i in all.indices {
            for j in all[i].items.indices where all[i].items[j].path == old.path { all[i].items[j] = DJSet.Item(t) }
        }
        if all != sets { sets = all }
    }
}
