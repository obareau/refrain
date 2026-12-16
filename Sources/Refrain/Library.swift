import AppKit

final class Library: ObservableObject {
    @Published private(set) var tracks: [Track] = []
    @Published private(set) var root: URL?
    @Published private(set) var loading = false
    @Published private(set) var currentID: Int?
    @Published var folder: String? = Library.all { didSet { if folder != oldValue { selection = nil } } }
    @Published var search = ""
    @Published var tags: Set<String> = []      // un morceau doit les avoir tous
    @Published var selection: Int?
    @Published var message: String?
    @Published var renaming: Track?
    @Published private var undos: [Undo] = []

    static let all = "\u{0}tous"
    let player = Player()
    private var queue: [Int] = []
    private var ids: [String: Int] = [:]
    private var scanCount = 0

    private struct Undo { let id: Int; let audio: URL; let text: URL? }

    init() {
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
        currentID = nil; selection = nil; queue = []; undos = []; folder = Library.all; search = ""; tags = []
        tracks = []
        open(url)
    }

    func reload() { if let root { open(root) } }

    private func open(_ url: URL) {
        root = url
        loading = true
        scanCount += 1
        let mine = scanCount
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try Scanner.scan(url) { _ in 0 } }
            DispatchQueue.main.async {
                guard mine == self.scanCount else { return }   // un renommage ou un autre dossier est passé devant
                self.loading = false
                switch result {
                case .success(let list): self.adopt(list)
                case .failure(let e): self.message = "Dossier illisible : \(e.localizedDescription)"
                }
            }
        }
    }

    func adopt(_ list: [Track]) {
        tracks = list.map { var t = $0; t.id = id(for: t.audio); return t }
        if track(selection) == nil { selection = nil }
        if currentID != nil, track(currentID) == nil { player.stop(); currentID = nil }
        if let f = folder, f != Library.all, !folders.contains(where: { $0.name == f }) { folder = Library.all }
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

    var folders: [(name: String, count: Int)] {
        Dictionary(grouping: tracks, by: \.folder).map { ($0.key, $0.value.count) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var visible: [Track] {
        let q = search.trimmingCharacters(in: .whitespaces)
        return tracks.filter { t in
            (folder == nil || folder == Library.all || t.folder == folder)
                && tags.isSubset(of: t.tags)
                && (q.isEmpty || t.name.localizedStandardContains(q) || t.lyrics.localizedStandardContains(q)
                    || t.style.localizedStandardContains(q))
        }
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
        if selection == nil || selection == currentID { selection = t.id }
        currentID = t.id
        player.load(t)
    }

    func toggle() {
        if currentID != nil { player.toggle() } else if let id = selection ?? visible.first?.id { play(id) }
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

    func askRename(_ id: Int? = nil) { renaming = track(id ?? selection ?? currentID) }

    func rename(_ t: Track, to name: String) throws {
        guard let now = track(t.id) else { throw RenameError(message: "Ce morceau n'est plus dans la liste.") }
        let to = try Renamer.targets(for: now, name: name)
        try Renamer.move(audio: (now.audio, to.audio), text: now.text.flatMap { f in to.text.map { (f, $0) } })
        undos.append(Undo(id: now.id, audio: now.audio, text: now.text))
        apply(now, audio: to.audio, text: to.text)
    }

    var canUndo: Bool { !undos.isEmpty }

    func undo() {
        guard let u = undos.popLast(), let now = track(u.id) else { return }
        do {
            try Renamer.move(audio: (now.audio, u.audio), text: now.text.flatMap { f in u.text.map { (f, $0) } })
            apply(now, audio: u.audio, text: u.text)
        } catch { message = error.localizedDescription }
    }

    private func apply(_ old: Track, audio: URL, text: URL?) {
        guard let i = tracks.firstIndex(where: { $0.id == old.id }) else { return }
        ids[old.audio.path] = nil
        ids[audio.path] = old.id
        var t = old
        t.audio = audio
        t.text = text
        t.name = Track.displayName(file: audio.deletingPathExtension().lastPathComponent,
                                   title: text.map { Sheet.read($0).title } ?? "")
        tracks[i] = t
        tracks.sort(by: Scanner.order)
        // Le lecteur garde l'ancien chemin : le rebrancher au même endroit.
        if currentID == t.id { player.load(t, at: player.time, play: player.playing) }
        if loading { reload() }
    }
}
