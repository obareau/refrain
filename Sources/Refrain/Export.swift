import Foundation

struct ExportJob: Identifiable {
    enum Kind { case mixtape, mixxx }
    let id = UUID()
    let kind: Kind
    let name: String
    let tracks: [Track]
    var missing = 0
}

struct Exported {
    let url: URL
    var note = ""
}

/// Fabrique les fichiers. Tout se prépare dans un dossier caché à côté de la
/// destination, puis prend sa place d'un coup : un export annulé ne laisse rien.
enum Exporter {
    typealias Progress = (Double, String) -> Void

    static func mixtape(_ job: ExportJob, in dir: URL, format: AudioFormat, fade: Double, level: Bool, automix: Automix = Automix(),
                        progress: @escaping Progress, cancelled: @escaping () -> Bool) throws -> Exported {
        try staged(in: dir) { tmp in
            let ext = format.rawValue
            let name = freeName(job.name, in: dir) { ["\($0).\(ext)", "\($0) - tracklist.txt", "\($0).cue"] }
            let audio = tmp.appendingPathComponent("\(name).\(ext)")
            var writer: Writer? = try Writer(audio, format)
            let mix = try Mixer.mix(job.tracks.map(\.audio), hints: job.tracks.map(\.bpm), fade: fade, level: level, automix: automix, to: writer!, progress: { p in
                progress(p, p < 0.4 ? (automix.on ? "Analyse des volumes et des rythmes…" : "Analyse des volumes…") : "Mixage…")
            }, cancelled: cancelled)
            let total = writer!.frames, starts = mix.starts, tracks = mix.order.map { job.tracks[$0] }
            writer = nil      // termine le fichier
            if format == .flac { try FlacTags.write([("TITLE", job.name), ("GENRE", "Mixtape")], to: audio) }
            let list = tracks.indices.map { i -> String in
                var s = "\(stamp(starts[i])) \(tracks[i].name)"
                if automix.on { s += mix.bpm[i].map { "  [\(Int($0.rounded())) BPM\(mix.synced[i] ? ", calé" : "")]" } ?? "  [sans rythme net]" }
                return s
            }
            try ("\(job.name)\nDurée : \(stamp(total))\n\n" + list.joined(separator: "\n") + "\n")
                .write(to: tmp.appendingPathComponent("\(name) - tracklist.txt"), atomically: true, encoding: .utf8)
            if starts.count <= 99 {       // limite du format CUE
                try cue(name: job.name, file: audio.lastPathComponent, starts: starts, tracks: tracks)
                    .write(to: tmp.appendingPathComponent("\(name).cue"), atomically: true, encoding: .utf8)
            }
            let joins = tracks.count - 1, synced = mix.synced.filter { $0 }.count
            return Exported(url: dir.appendingPathComponent("\(name).\(ext)"),
                            note: "Tracklist : \(name) - tracklist.txt" + (automix.sync && joins > 0 ? "\n\(synced) enchaînement\(synced > 1 ? "s" : "") calé\(synced > 1 ? "s" : "") sur \(joins), détail dans la tracklist." : ""))
        }
    }

    static func mixxx(_ job: ExportJob, in dir: URL, progress: @escaping Progress, cancelled: @escaping () -> Bool) throws -> Exported {
        try staged(in: dir) { tmp in
            let name = freeName(job.name, in: dir) { [$0] }
            let out = tmp.appendingPathComponent(name, isDirectory: true)
            try FileManager.default.createDirectory(at: out, withIntermediateDirectories: false)
            let width = max(2, String(job.tracks.count).count)
            var lines = ["#EXTM3U"]
            for (i, t) in job.tracks.enumerated() {
                progress(Double(i) / Double(job.tracks.count), "\(i + 1) / \(job.tracks.count)  \(t.name)")
                let n = String(repeating: "0", count: width - String(i + 1).count) + String(i + 1)
                let file = "\(n) - \(shorten(Renamer.clean(t.name))).flac"
                let url = out.appendingPathComponent(file)
                var writer: Writer? = try Writer(url, .flac)
                try Decoder.read(t.audio) { s in
                    if cancelled() { throw Cancelled() }
                    try writer!.write(s)
                }
                let seconds = writer!.frames / Decoder.rate
                writer = nil
                try FlacTags.write(tags(t, number: i + 1, album: job.name), to: url)
                lines += ["#EXTINF:\(seconds),\(t.artist.isEmpty ? "" : t.artist + " - ")\(t.name)", file]
            }
            try (lines.joined(separator: "\n") + "\n").write(to: out.appendingPathComponent("\(name).m3u8"), atomically: true, encoding: .utf8)
            return Exported(url: dir.appendingPathComponent(name, isDirectory: true))
        }
    }

    /// Le BPM de Suno est celui qu'on lui a demandé, pas une mesure : il va dans
    /// le commentaire, pour ne pas fausser la grille que Mixxx calcule lui-même.
    static func tags(_ t: Track, number: Int, album: String) -> [(String, String)] {
        let genres = Set(Tags.groups[0].tags)
        var out = [("TITLE", t.name), ("ALBUM", album), ("TRACKNUMBER", String(number))]
        if !t.artist.isEmpty { out.append(("ARTIST", t.artist)) }
        for g in t.tags where genres.contains(g) { out.append(("GENRE", g)) }
        var comment = t.tags.filter { !genres.contains($0) && !$0.contains("BPM") }
        if let b = t.bpm { comment.append("\(b) BPM demandés à Suno") }
        if !comment.isEmpty { out.append(("COMMENT", comment.joined(separator: " · "))) }
        if !t.lyrics.isEmpty { out.append(("LYRICS", t.lyrics)) }
        return out
    }

    static func stamp(_ frames: Int) -> String {
        let s = frames / Decoder.rate
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%02d:%02d", s / 60, s % 60)
    }

    private static func cue(name: String, file: String, starts: [Int], tracks: [Track]) -> String {
        func q(_ s: String) -> String { "\"" + s.replacingOccurrences(of: "\"", with: "'") + "\"" }
        var l = ["TITLE \(q(name))", "FILE \(q(file)) WAVE"]
        for (i, t) in tracks.enumerated() {
            let f = starts[i] * 75 / Decoder.rate
            l.append(String(format: "  TRACK %02d AUDIO", i + 1))
            l.append("    TITLE \(q(t.name))")
            if !t.artist.isEmpty { l.append("    PERFORMER \(q(t.artist))") }
            l.append(String(format: "    INDEX 01 %02d:%02d:%02d", f / 75 / 60, f / 75 % 60, f % 75))
        }
        return l.joined(separator: "\n") + "\n"
    }

    private static func shorten(_ s: String) -> String {
        var s = s
        while s.utf8.count > 200 { s.removeLast() }
        return s
    }

    /// « Nom », sinon « Nom (1) »… : aucun fichier existant n'est remplacé.
    private static func freeName(_ raw: String, in dir: URL, files: (String) -> [String]) -> String {
        let base = shorten(Renamer.clean(raw).isEmpty ? "Sans nom" : Renamer.clean(raw))
        var name = base, n = 0
        while files(name).contains(where: { FileManager.default.fileExists(atPath: dir.appendingPathComponent($0).path) }) {
            n += 1
            name = "\(base) (\(n))"
        }
        return name
    }

    private static func staged(in dir: URL, _ work: (URL) throws -> Exported) throws -> Exported {
        let fm = FileManager.default
        let tmp = dir.appendingPathComponent(".refrain-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tmp, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: tmp) }
        let result = try work(tmp)
        for f in try fm.contentsOfDirectory(atPath: tmp.path) {
            try fm.moveItem(at: tmp.appendingPathComponent(f), to: dir.appendingPathComponent(f))
        }
        return result
    }
}

/// Suit un export lancé en arrière-plan.
final class ExportRun: ObservableObject {
    enum State { case ready, running, done(Exported), failed(String) }
    @Published var state = State.ready
    @Published var progress = 0.0
    @Published var step = ""
    private let lock = NSLock()
    private var stop = false

    func cancel() { lock.lock(); stop = true; lock.unlock() }
    private var cancelled: Bool { lock.lock(); defer { lock.unlock() }; return stop }

    func start(_ work: @escaping (@escaping Exporter.Progress, @escaping () -> Bool) throws -> Exported) {
        lock.lock(); stop = false; lock.unlock()
        state = .running; progress = 0; step = "Préparation…"
        // Un long mixage ne doit pas être interrompu par la veille.
        let awake = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "Export Refrain")
        DispatchQueue.global(qos: .userInitiated).async {
            var last = Date.distantPast
            let lock = NSLock()
            let report: Exporter.Progress = { p, s in
                lock.lock(); defer { lock.unlock() }
                guard Date().timeIntervalSince(last) > 0.1 else { return }
                last = Date()
                DispatchQueue.main.async { self.progress = p; self.step = s }
            }
            let r = Result { try work(report) { self.cancelled } }
            DispatchQueue.main.async {
                ProcessInfo.processInfo.endActivity(awake)
                switch r {
                case .success(let url): self.state = .done(url)
                case .failure(is Cancelled): self.state = .ready
                case .failure(let e): self.state = .failed(e.localizedDescription)
                }
            }
        }
    }
}
