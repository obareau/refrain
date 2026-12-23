import AppKit

final class Library: ObservableObject {
    @Published private(set) var tracks: [Track] = [] {
        didSet { byPath = Dictionary(tracks.map { ($0.audio.path, $0) }, uniquingKeysWith: { a, _ in a }) }
    }
    private(set) var byPath: [String: Track] = [:]
    @Published var sets: [DJSet] = [] {
        didSet {
            guard ready, sets != oldValue else { return }
            do { try SetFile.save(sets, to: setsURL) } catch { message = "Les sets n'ont pas pu être enregistrés : \(error.localizedDescription)" }
        }
    }
    /// Étoiles par morceau, voir Stars.swift.
    @Published var ratings: [String: Int] = [:] {
        didSet {
            guard ready, ratings != oldValue else { return }
            do { try JSONFile.save(ratings, to: ratingsURL) } catch { message = "Les étoiles n'ont pas pu être enregistrées : \(error.localizedDescription)" }
        }
    }
    @Published var minStars = 0          // filtre : au moins tant d'étoiles
    @Published var bestFirst = false     // les mieux notés en haut
    @Published private(set) var folderNames: Set<String> = []   // sans la racine
    @Published private(set) var root: URL?
    @Published private(set) var loading = false
    @Published private(set) var currentID: Int?
    @Published var folder: String? = Library.all { didSet { if folder != oldValue { selection = [] } } }
    @Published var search = ""
    @Published var tags: Set<String> = []      // un morceau doit les avoir tous
    @Published var selection: Set<Int> = []
    @Published var message: String?
    @Published var renaming: Track?
    @Published var naming: NameRequest?
    @Published var exporting: ExportJob?
    @Published var deletingSet: DJSet?
    @Published var deleting: Deletion?
    @Published private var undos: [[Undo]] = []   // un geste = un groupe

    static let all = "\u{0}tous"
    let player = Player()
    private var queue: [Int] = []
    private var ids: [String: Int] = [:]
    private var scanCount = 0
    private let setsURL: URL
    let ratingsURL: URL          // à côté des sets
    private var ready = false     // rien n'est enregistré pendant le chargement

    private struct Undo { let id: Int; let audio: URL; let text: URL?; let folder: String }
    struct Deletion { let folder: String; let contents: FolderContents }

    init(setsURL: URL = SetFile.standard) {
        self.setsURL = setsURL
        ratingsURL = setsURL.deletingLastPathComponent().appendingPathComponent("etoiles.json")
        let loaded = SetFile.load(setsURL)
        sets = loaded.sets
        let stars = JSONFile.load(ratingsURL, [String: Int](), what: "des étoiles")
        ratings = stars.value
        message = [loaded.problem, stars.problem].compactMap { $0 }.joined(separator: "\n")
        if message == "" { message = nil }
        ready = true
        player.onEnd = { [weak self] in self?.step(1) }
    }

    func start() {
        let saved = UserDefaults.standard.string(forKey: "root")
            ?? NSHomeDirectory() + "/Downloads/RECUP SUNO"
        if FileManager.default.fileExists(atPath: saved) { open(URL(fileURLWithPath: saved, isDirectory: true)) }
    }

    // MARK: Dossier

    func choose() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.prompt = "Ouvrir"
        p.message = "Choisis le dossier qui contient tes morceaux"
        p.directoryURL = root
        guard p.runModal() == .OK, let url = p.url else { return }
        UserDefaults.standard.set(url.path, forKey: "root")
        player.stop()
        currentID = nil; selection = []; queue = []; undos = []; folder = Library.all; search = ""; tags = []; minStars = 0
        tracks = []; folderNames = []
        open(url)
    }

    func reload() { if let root { open(root) } }

    func open(_ given: URL) {
        // Chemin réel, pour que les adresses construites ici et celles du scan soient les mêmes.
        var url = given
        if let real = realpath(given.path, nil) {
            url = URL(fileURLWithPath: String(cString: real), isDirectory: true)
            free(real)
        }
        root = url
        loading = true
        scanCount += 1
        let mine = scanCount
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try Scanner.scan(url) }
            DispatchQueue.main.async {
                guard mine == self.scanCount else { return }   // un renommage ou un autre dossier est passé devant
                self.loading = false
                switch result {
                case .success(let list): self.adopt(list.tracks, folders: list.folders)
                case .failure(let e): self.message = "Dossier illisible : \(e.localizedDescription)"
                }
            }
        }
    }

    private func adopt(_ list: [Track], folders names: [String]) {
        folderNames = Set(names)
        tracks = list.map { var t = $0; t.id = id(for: t.audio); return t }
        selection = selection.filter { track($0) != nil }
        if currentID != nil, track(currentID) == nil { player.stop(); currentID = nil }
        healSets()
        if let f = folder, f != Library.all, currentSet == nil, !folders.contains(where: { $0.name == f }) { folder = Library.all }
    }

    private func id(for url: URL) -> Int {
        if let i = ids[url.path] { return i }
        let i = (ids.values.max() ?? 0) + 1
        ids[url.path] = i
        return i
    }

    // MARK: Listes

    func track(_ id: Int?) -> Track? { id.flatMap { i in tracks.first { $0.id == i } } }
    var current: Track? { track(currentID) }
    /// Le morceau sélectionné, s'il est seul.
    var selected: Int? { selection.count == 1 ? selection.first : nil }

    var folders: [(name: String, count: Int)] {
        Dictionary(tracks.map { ($0.folder, 1) } + folderNames.map { ($0, 0) }, uniquingKeysWith: +).map { ($0.key, $0.value) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var visible: [Track] {
        if let s = currentSet { return tracks(of: s) }
        let q = search.trimmingCharacters(in: .whitespaces)
        let list = tracks.filter { t in
            (folder == nil || folder == Library.all || t.folder == folder)
                && tags.isSubset(of: t.tags) && (minStars == 0 || stars(t) >= minStars)
                && (q.isEmpty || t.name.localizedStandardContains(q) || t.lyrics.localizedStandardContains(q)
                    || t.style.localizedStandardContains(q))
        }
        // À note égale, l'ordre habituel.
        return !bestFirst ? list : list.enumerated().sorted { (stars($1.element), $0.offset) < (stars($0.element), $1.offset) }.map(\.element)
    }

    func toggleTag(_ tag: String) {
        if tags.contains(tag) { tags.remove(tag) } else { tags.insert(tag) }
    }

    // MARK: Lecture

    func play(_ id: Int) {
        guard let t = track(id) else { return }
        let list = visible.map(\.id)
        queue = list.contains(id) ? list : [id]
        start(t)
    }

    private func start(_ t: Track) {
        if selection.isEmpty || (currentID != nil && selected == currentID) { selection = [t.id] }
        currentID = t.id
        player.load(t)
    }

    func toggle() {
        if currentID != nil { player.toggle() } else if let id = selected ?? visible.first?.id { play(id) }
    }

    func step(_ by: Int) {
        if by < 0, player.time > 3 { player.seek(0); return }
        guard let c = currentID, let i = queue.firstIndex(of: c) else { return }
        var n = i + by
        while queue.indices.contains(n) {
            if let t = track(queue[n]) { start(t); return }
            n += by
        }
        if by < 0 { player.seek(0) }
    }

    // MARK: Renommage

    func askRename(_ id: Int? = nil) { renaming = track(id ?? selected ?? (selection.isEmpty ? currentID : nil)) }

    func rename(_ t: Track, to name: String) throws {
        guard let now = track(t.id) else { throw RenameError(message: "Ce morceau n'est plus dans la liste.") }
        let to = try Renamer.targets(for: now, name: name)
        try Renamer.move(audio: (now.audio, to.audio), text: now.text.flatMap { f in to.text.map { (f, $0) } })
        undos.append([Undo(id: now.id, audio: now.audio, text: now.text, folder: now.folder)])
        apply(now, audio: to.audio, text: to.text, folder: now.folder)
    }

    var canUndo: Bool { !undos.isEmpty }

    func undo() {
        guard let group = undos.popLast() else { return }
        var errors: [String] = []
        for u in group.reversed() {
            guard let now = track(u.id) else { continue }
            do {
                try Renamer.move(audio: (now.audio, u.audio), text: now.text.flatMap { f in u.text.map { (f, $0) } })
                apply(now, audio: u.audio, text: u.text, folder: u.folder)
            } catch { errors.append(error.localizedDescription) }
        }
        if !errors.isEmpty { message = errors.prefix(5).joined(separator: "\n") }
    }

    // MARK: Dossiers

    func url(of folder: String) -> URL? {
        guard let root else { return nil }
        return folder.isEmpty ? root : root.appendingPathComponent(folder, isDirectory: true)
    }

    func createFolder(_ raw: String) throws {
        let name = Renamer.clean(raw)
        guard !name.isEmpty else { throw RenameError(message: "Le nom est vide.") }
        guard name.utf8.count <= 255 else { throw RenameError(message: "Le nom est trop long.") }
        guard let dir = url(of: name) else { throw RenameError(message: "Aucun dossier ouvert.") }
        guard !FileManager.default.fileExists(atPath: dir.path) else { throw RenameError(message: "« \(name) » existe déjà.") }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        folderNames.insert(name)
        if loading { reload() }
    }

    var canDeleteFolder: Bool { folder.map { !$0.isEmpty && $0 != Library.all } ?? false }

    func askDeleteChosen() {
        if let s = currentSet { deletingSet = s } else if let f = folder { askDelete(f) }
    }

    func askFolder() {
        naming = NameRequest(title: "Nouveau dossier", button: "Créer") { [weak self] in try self?.createFolder($0) }
    }

    func askSet(with list: [Track] = [], name: String = "") {
        naming = NameRequest(title: list.isEmpty ? "Nouveau set" : "Nouveau set avec \(list.count) morceau\(list.count > 1 ? "x" : "")",
                             button: "Créer", initial: name) { [weak self] in
            guard let self else { return }
            self.folder = Library.key(try self.createSet($0, with: list))
        }
    }

    func askRenameSet(_ s: DJSet) {
        naming = NameRequest(title: "Renommer le set", button: "Renommer", initial: s.name) { [weak self] in try self?.renameSet(s.id, to: $0) }
    }

    /// Le set ou le dossier demandé, sinon celui qui est ouvert.
    func export(_ kind: ExportJob.Kind, folder f: String? = nil) {
        let key = f ?? folder
        if let s = sets.first(where: { Library.key($0) == key }) {
            let list = tracks(of: s)
            exporting = ExportJob(kind: kind, name: s.name, tracks: list, missing: s.items.count - list.count)
        } else if let key, key != Library.all {
            let name = key.isEmpty ? (root?.lastPathComponent ?? "Racine") : (key as NSString).lastPathComponent
            exporting = ExportJob(kind: kind, name: name, tracks: tracks.filter { $0.folder == key })
        }
    }

    /// Compte ce qui est réellement sur le disque, puis demande confirmation.
    func askDelete(_ folder: String) {
        guard !folder.isEmpty, folder != Library.all, let dir = url(of: folder) else { return }
        do { deleting = Deletion(folder: folder, contents: try FolderContents(dir)) } catch { message = error.localizedDescription }
    }

    /// À la corbeille, jamais d'effacement définitif.
    func delete(_ name: String) {
        guard !name.isEmpty, name != Library.all, let dir = url(of: name) else { return }
        let inside = { (f: String) in f == name || f.hasPrefix(name + "/") }
        let playing = player.playing, time = player.time
        let hit = current.map { inside($0.folder) } ?? false
        if hit { player.stop() }
        do { try FileManager.default.trashItem(at: dir, resultingItemURL: nil) } catch {
            if hit, let t = current { player.load(t, at: time, play: playing) }
            message = "Suppression impossible : \(error.localizedDescription)"
            return
        }
        if hit { currentID = nil }
        let gone = Set(tracks.filter { inside($0.folder) }.map(\.id))
        tracks.removeAll { gone.contains($0.id) }
        ids = ids.filter { !gone.contains($0.value) }
        folderNames = folderNames.filter { !inside($0) }
        selection.subtract(gone)
        undos = undos.map { $0.filter { !gone.contains($0.id) } }.filter { !$0.isEmpty }
        if let f = folder, inside(f) { folder = Library.all }
        if loading { reload() }
    }

    /// Déplace les morceaux, chacun avec son texte.
    func move(_ moving: Set<Int>, to name: String) {
        guard let dir = url(of: name) else { return }
        var group: [Undo] = [], errors: [String] = [], numbered = 0
        for t in tracks where moving.contains(t.id) && t.folder != name {
            let to = Placer.targets(audio: t.audio, text: t.text, in: dir)
            do {
                try Renamer.move(audio: (t.audio, to.audio), text: t.text.flatMap { f in to.text.map { (f, $0) } })
                group.append(Undo(id: t.id, audio: t.audio, text: t.text, folder: t.folder))
                apply(t, audio: to.audio, text: to.text, folder: name)
                if to.numbered { numbered += 1 }
            } catch { errors.append(error.localizedDescription) }
        }
        if !group.isEmpty { undos.append(group) }
        let shown = Set(visible.map(\.id))
        selection = selection.intersection(shown)
        report(numbered, errors)
    }

    /// Fichiers venus du Finder : ceux de la bibliothèque sont déplacés, les
    /// autres copiés avec leur texte s'il est à côté.
    func drop(_ urls: [URL], to name: String) {
        guard let dir = url(of: name) else { return }
        let known = Dictionary(tracks.map { ($0.audio.path, $0.id) }, uniquingKeysWith: { a, _ in a })
        let audio = urls.filter { Scanner.extensions.contains($0.pathExtension.lowercased()) && !Scanner.isDirectory($0) }
        guard !audio.isEmpty else { message = "Aucun morceau audio parmi les éléments déposés."; return }
        move(Set(audio.compactMap { known[$0.path] }), to: name)
        var errors: [String] = [], numbered = 0, copied = false
        for url in audio where known[url.path] == nil {
            let text = Placer.text(for: url)
            let to = Placer.targets(audio: url, text: text, in: dir)
            do {
                try FileManager.default.copyItem(at: url, to: to.audio)
                copied = true
                if let text, let toText = to.text { try FileManager.default.copyItem(at: text, to: toText) }
                if to.numbered { numbered += 1 }
            } catch { errors.append(error.localizedDescription) }
        }
        report(numbered, errors)
        if copied { reload() }
    }

    private func report(_ numbered: Int, _ errors: [String]) {
        var lines = Array(errors.prefix(5))
        if errors.count > 5 { lines.append("… et \(errors.count - 5) autres erreurs.") }
        if numbered == 1 { lines.append("Un morceau portait un nom déjà pris dans ce dossier : il a été numéroté.") }
        if numbered > 1 { lines.append("\(numbered) morceaux portaient un nom déjà pris dans ce dossier : ils ont été numérotés.") }
        if !lines.isEmpty { message = lines.joined(separator: "\n") }
    }

    private func apply(_ old: Track, audio: URL, text: URL?, folder: String) {
        guard let i = tracks.firstIndex(where: { $0.id == old.id }) else { return }
        ids[old.audio.path] = nil
        ids[audio.path] = old.id
        var t = old
        t.audio = audio
        t.text = text
        t.folder = folder
        t.name = Track.displayName(file: audio.deletingPathExtension().lastPathComponent,
                                   title: text.map { Sheet.read($0).title } ?? "")
        var all = tracks
        all[i] = t
        tracks = all.sorted(by: Scanner.order)
        followInSets(old.audio, t)
        // Sans identifiant Suno, la note est liée au chemin : elle suit.
        if t.suno.isEmpty, let n = ratings[old.audio.path] {
            var r = ratings
            r[old.audio.path] = nil; r[audio.path] = n
            ratings = r
        }
        // Le lecteur garde l'ancien chemin : le rebrancher au même endroit.
        if currentID == t.id { player.load(t, at: player.time, play: player.playing) }
        if loading { reload() }
    }
}
