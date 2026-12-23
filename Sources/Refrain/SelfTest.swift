import AVFoundation
import AppKit

/// `Refrain --selftest <dossier>` : renomme pour de vrai, donc à lancer
/// UNIQUEMENT sur une copie. `--scan <dossier>` ne fait que lire.
enum SelfTest {
    /// Lit le son d'un morceau comme la platine : temps de lecture et niveaux. Lecture seule.
    static func groove(_ path: String) -> Int32 {
        var g = Groove()
        let start = Date()
        do { try Decoder.read(URL(fileURLWithPath: path)) { g.feed($0, sampleRate: Decoder.rate) } } catch { print("✗", error.localizedDescription); return 1 }
        g.finish()
        let d = Double(g.left.count) / Double(Groove.rate)
        print(String(format: "%.1f s de son lues en %.2f s", d, Date().timeIntervalSince(start)))
        for f in [0.1, 0.3, 0.5, 0.7, 0.9] { print(String(format: "  à %.0f s : gauche %.1f dB, droite %.1f dB", d * f, g.level(d * f, right: false), g.level(d * f, right: true))) }
        return g.wave.isEmpty ? 1 : 0
    }

    static func scan(_ path: String) -> Int32 {
        do {
            let l = try Scanner.scan(URL(fileURLWithPath: path)).tracks
            print("\(l.count) morceaux · \(Set(l.map(\.folder)).count) dossiers · \(l.filter { $0.text != nil }.count) textes · "
                + "\(l.filter { !$0.lyrics.isEmpty }.count) avec paroles · \(l.filter { $0.duration != nil }.count) durées")
            print("textes pris deux fois : \(l.count - Set(l.compactMap(\.text)).count)")
            let tagged = l.filter { !$0.tags.isEmpty }
            print("\(tagged.count) morceaux avec tags")
            for g in Tags.groups {
                print("\(g.name) :", g.tags.map { t in "\(t) \(l.filter { $0.tags.contains(t) }.count)" }.joined(separator: ", "))
            }
            for t in l where !t.tags.contains(where: Tags.groups[0].tags.contains) { print("  sans genre : \(t.style.prefix(130))") }
            return 0
        } catch { print("✗ \(error)"); return 1 }
    }

    /// Mesure le tempo de tout un dossier, en lecture seule, et le compare au BPM demandé à Suno.
    static func tempo(_ path: String) -> Int32 {
        guard let list = try? Scanner.scan(URL(fileURLWithPath: path)).tracks else { return 1 }
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: list.count) { i in
            let t = list[i]
            // Les courbes sont gardées d'une fois sur l'autre, pour essayer vite plusieurs réglages.
            let cache = UserDefaults.standard.string(forKey: "curves").map { URL(fileURLWithPath: $0).appendingPathComponent("\(i)") }
            var a = Analysis()
            if let cache, let d = try? Data(contentsOf: cache) {
                a.onsets = d.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
                a.end = a.onsets.count * Onsets.hop
            } else {
                guard let fresh = try? Analysis.run(t.audio, rhythm: true, cancelled: { false }) else { return }
                a = fresh
                if let cache { try? a.onsets.withUnsafeBytes { Data($0) }.write(to: cache) }
            }
            let g = Tempo.global(a.onsets, hint: t.bpm), n = a.onsets.count
            let full = g.flatMap { Tempo.grid(a.onsets, 0..<n, $0.bpm) }
            // Fiabilité : la grille de la première moitié, prolongée, tombe-t-elle sur celle de la seconde ?
            let one = g.flatMap { Tempo.grid(a.onsets, 0..<n / 2, $0.bpm) }, two = g.flatMap { Tempo.grid(a.onsets, n / 2..<n, $0.bpm) }
            var gap = ""
            if let one, let two {
                let mid = Double(n / 2 * Onsets.hop)
                func near(_ p: Pulse) -> Double { p.beat + ((mid - p.beat) / p.period).rounded() * p.period }
                var d = (near(one) - near(two)) / two.period
                d -= d.rounded()
                gap = String(format: "%.0f", d * two.period / 48)
            }
            lock.lock()
            print(String(format: "%d\t%.1f\t%.3f\t%.3f\t", t.bpm ?? 0, g?.bpm ?? 0, g?.strength ?? 0, full?.bpm ?? 0) + gap + "\t" + t.folder + "/" + t.name)
            lock.unlock()
        }
        return 0
    }

    /// Un rythme de synthèse : grosse caisse sur les temps, charley à contretemps.
    private static func drums(_ bpm: Double, seconds: Double, left: Bool, offset: Double, to url: URL) throws {
        let w = try Writer(url, .flac), n = Int(seconds * 48000), beat = 60 / bpm * 48000
        var s = [Float](repeating: 0, count: 2 * n), seed: UInt32 = 1
        for i in 0..<n {
            let x = Double(i) / beat + offset, f = x - x.rounded(.down), t = f * beat / 48000, h = (f - 0.5) * beat / 48000
            var v = t < 0.15 ? Float(sin(2 * .pi * 60 * t) * exp(-t * 25)) * 0.7 : 0
            seed = seed &* 1664525 &+ 1013904223
            if h >= 0, h < 0.04 { v += Float(Int32(bitPattern: seed)) / Float(Int32.max) * 0.15 * Float(exp(-h * 90)) }
            s[2 * i + (left ? 0 : 1)] = v
        }
        try w.write(s)
    }

    /// Décalage gauche/droite en millisecondes sur un passage, par corrélation des enveloppes.
    static func lag(_ s: [Float], from: Int, to: Int, reach: Int = 240) -> Int {
        func envelope(_ c: Int) -> [Float] {
            stride(from: from, to: to - 48, by: 48).map { i in (i..<i + 48).reduce(Float(0)) { max($0, abs(s[2 * $1 + c])) } }
        }
        let l = envelope(0), r = envelope(1)
        func score(_ d: Int) -> Float { (reach..<max(reach, l.count - reach)).reduce(0) { $0 + l[$1] * r[$1 + d] } }
        return (-reach...reach).max { score($0) < score($1) }!
    }

    /// Contrôle du calage sur de vrais morceaux, en lecture seule : chaque paire voisine
    /// par tempo est mixée avec un morceau à gauche et l'autre à droite.
    static func joins(_ path: String) -> Int32 {
        guard let all = try? Scanner.scan(URL(fileURLWithPath: path)).tracks else { return 1 }
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("refrain-joins-\(getpid())")
        try? FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }
        var bpm = [Double?](repeating: nil, count: all.count)
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: all.count) { i in
            guard let a = try? Analysis.run(all[i].audio, rhythm: true, cancelled: { false }), let t = Tempo.global(a.onsets, hint: all[i].bpm) else { return }
            lock.lock(); bpm[i] = t.strength >= Planner.clear ? t.bpm : nil; lock.unlock()
        }
        let order = Planner.order(bpm)
        DispatchQueue.concurrentPerform(iterations: max(0, order.count - 1)) { k in
            let pair = [all[order[k]], all[order[k + 1]]], m = work.appendingPathComponent("\(k).flac")
            let solo = [0, 1].map { work.appendingPathComponent("\(k)-\($0).flac") }
            defer { (solo + [m]).forEach { try? FileManager.default.removeItem(at: $0) } }
            do {
                for side in 0...1 {
                    let w = try Writer(solo[side], .flac)
                    try Decoder.read(pair[side].audio) { s in
                        var o = [Float](repeating: 0, count: s.count)
                        for i in 0..<s.count / 2 { o[2 * i + side] = (s[2 * i] + s[2 * i + 1]) / 2 }
                        try w.write(o)
                    }
                }
                var w: Writer? = try Writer(m, .flac)
                let r = try Mixer.mix(solo, hints: pair.map(\.bpm), fade: 8, level: true, automix: Automix(sort: false, sync: true, trim: true), to: w!, progress: { _ in }, cancelled: { false })
                w = nil
                var line = String(format: "%.1f\t%.1f\t", bpm[order[k]] ?? 0, bpm[order[k + 1]] ?? 0)
                if r.synced[1] {
                    var curves = [Onsets(), Onsets()], at = 0
                    let from = r.starts[1], to = from + 8 * 48000
                    try Decoder.read(m) { s in
                        for c in 0...1 {
                            var o: [Float] = []
                            for i in 0..<s.count / 2 where (from..<to).contains(at + i) { o += [s[2 * i + c], s[2 * i + c]] }
                            if !o.isEmpty { o.withUnsafeBufferPointer { curves[c].feed($0) } }
                        }
                        at += s.count / 2
                    }
                    // Phase de chaque côté à la pulsation commune ; fiable seulement si les deux côtés battent nettement.
                    let x = bpm[order[k]]!, y = bpm[order[k + 1]]!
                    let z = y * [0.5, 1, 2].min { abs(log2(y * $0 / x)) < abs(log2(y * $1 / x)) }!
                    let f = (x * z).squareRoot() / 6000
                    let two = curves.map { c -> (Double, Double) in
                        let v = Tempo.flatten(c.curve[...])
                        var re = 0.0, im = 0.0, all = 1e-9
                        for (i, u) in v.enumerated() { re += Double(u) * cos(2 * .pi * f * Double(i)); im += Double(u) * sin(2 * .pi * f * Double(i)); all += Double(u) }
                        return (hypot(re, im) / all, atan2(im, re) / (2 * .pi))
                    }
                    var d = two[0].1 - two[1].1
                    d -= d.rounded()
                    let l = Tempo.flatten(curves[0].curve[...]), q = Tempo.flatten(curves[1].curve[...])
                    func hit(_ d: Int) -> Float { (10..<min(l.count, q.count) - 10).reduce(0) { $0 + l[$1] * q[$1 + d] } }
                    line += String(format: "calé\t%d ms\t%.0f ms\t%.2f %.2f", (-8...8).max { hit($0) < hit($1) }! * 10, d / f * 10, two[0].0, two[1].0)
                } else { line += "simple\t\t" }
                lock.lock(); print(line + "\t\(pair[0].name) → \(pair[1].name)"); lock.unlock()
            } catch { print("✗", error.localizedDescription) }
        }
        return 0
    }

    /// Ouvre le zip avec l'outil de macOS, qui en vérifie les sommes de contrôle.
    private static func unzip(_ zip: URL, _ work: URL) throws -> URL {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        p.arguments = ["-q", "-o", zip.path, "-d", work.appendingPathComponent("ouvert").path]
        try p.run(); p.waitUntilExit()
        guard p.terminationStatus == 0 else { throw CocoaError(.fileReadCorruptFile) }
        return work.appendingPathComponent("ouvert/" + zip.deletingPathExtension().lastPathComponent)
    }

    private static func automix(_ work: URL, _ ok: (String, Bool) -> Void) {
        let o = Planner.order([140, nil, 128, 71, 174, 130])
        ok("ordre par tempo \(o)", o == [1, 2, 5, 0, 3, 4])
        // Une note pure, lue 3 % plus vite, doit rester pure.
        for hz in [440.0, 5000, 12000] {
            var lane = Lane(start: 0, end: 96000); lane.fadeIn = 60000; lane.rateIn = 1.03; lane.settle()
            let tone = (0..<96000).flatMap { i -> [Float] in let v = Float(sin(2 * .pi * hz * Double(i) / 48000)) * 0.5; return [v, v] }
            var r = Resampler(lane), y: [Double] = []
            tone.withUnsafeBufferPointer { b in
                for c in stride(from: 0, to: b.count, by: 7000) { r.feed(UnsafeBufferPointer(rebasing: b[c..<min(b.count, c + 7000)])) { _, l, _ in y.append(Double(l)) } }
            }
            let w = 2 * cos(2 * .pi * hz * 1.03 / 48000)
            let bad = (100..<50000).map { pow(y[$0 + 1] + y[$0 - 1] - w * y[$0], 2) }.reduce(0, +) / 49900
            let dB = 10 * log10(bad / 6 / 0.125)
            ok(String(format: "note de %.0f Hz accélérée : défauts à %.0f dB", hz, dB), dB < -70)
        }
        do {
            for (x, y, calé) in [(128.0, 133.0, true), (140, 72, true), (126, 126, true), (120, 150, false)] {
                let a = work.appendingPathComponent("a.flac"), b = work.appendingPathComponent("b.flac"), m = work.appendingPathComponent("m.flac")
                try drums(x, seconds: 70, left: true, offset: 0.3, to: a); try drums(y, seconds: 70, left: false, offset: 0.77, to: b)
                var w: Writer? = try Writer(m, .flac)
                let r = try Mixer.mix([a, b], hints: [nil, nil], fade: 8, level: false, automix: Automix(sort: false, sync: true), to: w!, progress: { _ in }, cancelled: { false })
                w = nil
                var s: [Float] = []
                try Decoder.read(m) { s += $0 }
                let at = r.starts[1], first = lag(s, from: at + 48000, to: at + 4 * 48000), last = lag(s, from: at + 4 * 48000, to: at + 7 * 48000)
                ok("\(Int(x)) → \(Int(y)) BPM : mesurés \(r.bpm.map { String(format: "%.1f", $0 ?? 0) }), \(r.synced[1] ? "calés, décalage \(first) puis \(last) ms" : "fondu simple")",
                   r.synced[1] == calé && (!calé || (abs(first) <= 6 && abs(last) <= 6)))
                let all = try Analysis.run(m, cancelled: { false })
                ok("  durée \(all.frames / 48000) s, crête \(all.peak)", abs(all.frames / 48000 - 132) <= 3 && all.peak < 0.9)
                for u in [a, b, m] { try FileManager.default.removeItem(at: u) }
            }
        } catch { ok("automix : \(error.localizedDescription)", false) }
    }

    private static func stars(_ lib: Library, _ work: URL, _ ok: (String, Bool) -> Void) {
        func reload() { lib.reload(); while lib.loading { RunLoop.main.run(until: Date() + 0.1) } }
        func saved() -> [String: Int] { JSONFile.load(lib.ratingsURL, [:], what: "").value }
        let a = lib.tracks[0], b = lib.tracks[1], c = lib.tracks[2], folder = lib.folder
        lib.folder = Library.all
        ok("aucune note au départ", lib.tracks.allSatisfy { lib.stars($0) == 0 })
        lib.rate([a.id], 3); lib.rate([b.id, c.id], 5)
        ok("notes posées et enregistrées", lib.stars(a) == 3 && lib.commonStars([b.id, c.id]) == 5 && lib.commonStars([a.id, b.id]) == 0 && saved() == lib.ratings && saved().count == 3)
        lib.minStars = 4
        ok("filtre : au moins 4 étoiles", lib.visible.map(\.id) == [b.id, c.id])
        lib.minStars = 0; lib.bestFirst = true
        ok("les mieux notés en haut", lib.visible.prefix(3).map(\.id) == [b.id, c.id, a.id] && lib.visible.count == lib.tracks.count
            && lib.visible.dropFirst(3).map(\.id) == lib.tracks.dropFirst(3).map(\.id))
        lib.bestFirst = false
        // Renommé dans Refrain, puis dans le Finder : la note suit par l'identifiant Suno.
        try? lib.rename(a, to: "Noté trois"); let kept = lib.stars(lib.track(a.id)!) == 3; lib.undo()
        let away = b.audio.deletingLastPathComponent().appendingPathComponent("Parti.m4a"), awayText = away.appendingPathExtension("txt")
        try? FileManager.default.moveItem(at: b.audio, to: away); try? FileManager.default.moveItem(at: b.text!, to: awayText)
        reload()
        ok("la note suit un renommage", kept && lib.stars(lib.byPath[away.path]!) == 5)
        try? FileManager.default.moveItem(at: away, to: b.audio); try? FileManager.default.moveItem(at: awayText, to: b.text!)
        // Sans fichier texte, donc sans identifiant : liée au chemin, elle suit aussi.
        let bare = c.audio.deletingLastPathComponent().appendingPathComponent("Sans texte.m4a")
        try? FileManager.default.copyItem(at: c.audio, to: bare)
        reload()
        let t = lib.byPath[bare.path]!
        lib.rate([t.id], 2); try? lib.rename(t, to: "Sans texte 2")
        let after = lib.track(t.id)!
        ok("sans identifiant, la note suit aussi", lib.stars(after) == 2 && saved()[after.audio.path] == 2 && saved()[bare.path] == nil)
        lib.rate([after.id], 0); lib.undo()
        try? FileManager.default.removeItem(at: bare)
        lib.rate([a.id], 0)
        ok("note effacée", saved().count == 2)
        let broken = work.appendingPathComponent("cassé.json")
        try? Data("{".utf8).write(to: broken)
        let r = JSONFile.load(broken, [String: Int](), what: "des étoiles")
        ok("fichier illisible gardé de côté", r.value.isEmpty && r.problem != nil && !FileManager.default.fileExists(atPath: broken.path)
            && ((try? FileManager.default.contentsOfDirectory(atPath: work.path)) ?? []).contains { $0.contains("illisible") })
        reload()
        lib.folder = folder
    }

    private static func sets(_ lib: Library, _ file: URL, _ work: URL, _ ok: (String, Bool) -> Void) {
        lib.player.stop()
        let all = lib.tracks, pick = [all[0], all[1], all[2], all[3]]
        guard let s = try? lib.createSet("Essai") else { ok("set créé", false); return }
        lib.add([pick[0].id, pick[1].id], to: s.id); lib.add([pick[1].id, pick[2].id], to: s.id); lib.add([pick[3].id], to: s.id)
        func names() -> [Int] { lib.tracks(of: lib.sets[0]).map(\.id) }
        ok("ajout sans doublon, dans l'ordre", names() == pick.map(\.id))
        ok("nom de set en double refusé", (try? lib.createSet("ESSAI")) == nil)
        lib.shift([pick[3].audio.path], by: -1, in: s.id); lib.remove([pick[2].audio.path], from: s.id)
        ok("monter, retirer", names() == [0, 1, 3].map { pick[$0].id })
        try? lib.rename(pick[0], to: "Renommé dans un set")
        ok("le set suit un renommage", names() == [0, 1, 3].map { pick[$0].id } && SetFile.load(file).sets == lib.sets)
        lib.undo()
        // Renommé hors de Refrain : retrouvé par l'identifiant Suno.
        let t = lib.track(pick[1].id)!, moved = t.audio.deletingLastPathComponent().appendingPathComponent("Ailleurs.m4a")
        let movedText = moved.appendingPathExtension("txt")
        try? FileManager.default.moveItem(at: t.audio, to: moved); try? FileManager.default.moveItem(at: t.text!, to: movedText)
        lib.reload(); while lib.loading { RunLoop.main.run(until: Date() + 0.1) }
        ok("retrouvé après un renommage dans le Finder", lib.sets[0].items[1].path == moved.path && lib.tracks(of: lib.sets[0]).count == 3)
        try? FileManager.default.moveItem(at: moved, to: t.audio); try? FileManager.default.moveItem(at: movedText, to: t.text!)
        lib.reload(); while lib.loading { RunLoop.main.run(until: Date() + 0.1) }
        ok("relu depuis le disque", SetFile.load(file).sets == lib.sets && lib.tracks(of: lib.sets[0]).count == 3)

        stars(lib, work, ok)
        let list = lib.tracks(of: lib.sets[0]), job = ExportJob(kind: .mixtape, name: "Essai: mix", tracks: list)
        for f in AudioFormat.allCases {
            do {
                let zip = try Exporter.mixtape(job, in: work, format: f, fade: 8, level: true, progress: { _, _ in }, cancelled: { false }).url
                let box = try unzip(zip, work), url = box.appendingPathComponent("\(box.lastPathComponent).\(f.rawValue)")
                let inside = try FileManager.default.contentsOfDirectory(atPath: box.path)
                ok("dans \(zip.lastPathComponent) : \(inside.sorted())", inside.count == 5)
                let art = NSImage(contentsOf: box.appendingPathComponent("\(box.lastPathComponent) - visuel.png"))
                ok("image de la cassette \(art?.representations.first?.pixelsWide ?? 0) × \(art?.representations.first?.pixelsHigh ?? 0)", (art?.representations.first?.pixelsWide ?? 0) > 1500)
                let asset = AVURLAsset(url: url), meta = asset.metadata + asset.commonMetadata
                let cover = meta.first { $0.commonKey == .commonKeyArtwork }?.dataValue.flatMap(NSBitmapImageRep.init(data:))
                ok("pochette dans \(url.lastPathComponent) : \(cover?.pixelsWide ?? 0) × \(cover?.pixelsHigh ?? 0)", cover?.pixelsWide == Cassette.coverSide && cover?.pixelsHigh == Cassette.coverSide)
                ok("titre dans le fichier", meta.contains { $0.commonKey == .commonKeyTitle && $0.stringValue == job.name })
                let sheet = try String(contentsOf: box.appendingPathComponent("\(box.lastPathComponent).cue"), encoding: .utf8)
                ok("cue : bon fichier, bon type", sheet.contains("\(url.lastPathComponent)\" \(f == .mp3 ? "MP3" : "WAVE")"))
                let words = try String(contentsOf: box.appendingPathComponent("\(box.lastPathComponent) - paroles.txt"), encoding: .utf8)
                ok("paroles de tous les morceaux", list.enumerated().allSatisfy { words.contains("\($0 + 1). \($1.name)  [") && ($1.lyrics.isEmpty || words.contains($1.lyrics)) })
                let a = try Analysis.run(url, cancelled: { false })
                let want = try list.map { try Analysis.run($0.audio, cancelled: { false }) }.map { $0.end - $0.first }.reduce(0, +) - 16 * Decoder.rate
                ok("mixtape \(url.lastPathComponent) : \(a.frames / Decoder.rate) s, \(String(format: "%.1f", a.lufs ?? 0)) LUFS, crête \(a.peak)",
                   abs(a.frames - want) < 5000 && a.peak < 0.99)
            } catch { ok("mixtape \(f) : \(error.localizedDescription)", false) }
        }
        ok("nom de zip accepté par Windows", Exporter.portable("Été : « volume 2 » ?") == "Été : « volume 2 »" && Exporter.portable("a|b*...") == "ab")
        let text = (try? String(contentsOf: work.appendingPathComponent("ouvert/Essai- mix/Essai- mix - tracklist.txt"), encoding: .utf8)) ?? ""
        print(text)
        ok("tracklist complète", list.allSatisfy { text.contains(" \($0.name)") })
        do {
            let url = try Exporter.mixxx(job, in: work, progress: { _, _ in }, cancelled: { false }).url
            let files = try FileManager.default.contentsOfDirectory(atPath: url.path).sorted()
            let m3u = try String(contentsOf: url.appendingPathComponent("Essai- mix.m3u8"), encoding: .utf8)
            print(m3u)
            ok("dossier Mixxx : \(files.count) fichiers", files.count == 4 && files.filter { $0.hasSuffix(".flac") }.allSatisfy { m3u.contains("\n\($0)\n") })
            let again = try Exporter.mixxx(job, in: work, progress: { _, _ in }, cancelled: { false }).url
            ok("second export à part : \(again.lastPathComponent)", again != url)
        } catch { ok("Mixxx : \(error.localizedDescription)", false) }
        automix(work, ok)
        let n = try? FileManager.default.contentsOfDirectory(atPath: work.path).count
        let stopped = Result { try Exporter.mixtape(job, in: work, format: .m4a, fade: 8, level: true, progress: { _, _ in }, cancelled: { true }) }
        if case .failure(is Cancelled) = stopped { ok("annulation sans trace", (try? FileManager.default.contentsOfDirectory(atPath: work.path).count) == n) } else { ok("annulation", false) }
        if let keep = UserDefaults.standard.string(forKey: "keep") { try? FileManager.default.copyItem(at: work, to: URL(fileURLWithPath: keep)) }
    }

    static func run(_ path: String) -> Int32 {
        setvbuf(stdout, nil, _IOLBF, 0)
        var failed: Int32 = 0
        func ok(_ what: String, _ c: Bool) { print(c ? "✓" : "✗", what); if !c { failed = 1 } }
        func fails(_ f: () throws -> Void) -> Bool { do { try f(); return false } catch { print("   →", error.localizedDescription); return true } }
        func exists(_ u: URL?) -> Bool { u.map { FileManager.default.fileExists(atPath: $0.path) } ?? false }
        func wait(_ s: Double) { RunLoop.main.run(until: Date() + s) }

        // Des sets d'essai, jamais ceux de l'utilisateur.
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("refrain-essai-\(getpid())")
        try? FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }
        let setsURL = work.appendingPathComponent("sets.json")
        let lib = Library(setsURL: setsURL)
        let volume = lib.player.volume
        lib.player.volume = 0
        defer { lib.player.volume = volume }   // le réglage est mémorisé : le rendre
        lib.open(URL(fileURLWithPath: path))
        while lib.loading { wait(0.1) }
        guard lib.tracks.count >= 3 else { print("✗ dossier"); return 1 }
        let count = lib.tracks.count
        let a = lib.tracks[0], b = lib.tracks[1]
        let before = try? Data(contentsOf: a.text!)

        lib.play(a.id); wait(2)
        ok("lecture : \(lib.player.time) s / \(lib.player.duration) s", lib.player.time > 0.5 && lib.player.duration > 1)
        lib.player.seek(30); wait(1.5)
        ok("déplacement à 30 s : \(lib.player.time)", lib.player.time > 30 && lib.player.time < 33)

        try? lib.rename(a, to: "Éssai: l'été / v2")
        let r = lib.track(a.id)!
        ok("renommé en « \(r.name) »", r.name == "Éssai- l'été - v2" && exists(r.audio) && exists(r.text) && !exists(a.audio) && !exists(a.text))
        ok("texte intact", (try? Data(contentsOf: r.text!)) == before && r.lyrics == a.lyrics)
        wait(1.5)
        ok("la lecture continue : \(lib.player.time)", lib.player.playing && lib.player.time > 31 && lib.player.error == nil)
        ok("collision refusée", fails { try lib.rename(lib.track(b.id)!, to: r.name) } && exists(b.audio) && exists(b.text))
        ok("collision de casse refusée", fails { try lib.rename(lib.track(b.id)!, to: r.name.uppercased()) } && exists(b.audio))
        ok("nom vide refusé", fails { try lib.rename(r, to: " . ") })
        ok("nom trop long refusé", fails { try lib.rename(r, to: String(repeating: "é", count: 200)) })
        try? lib.rename(r, to: r.name.uppercased())
        let names = (try? FileManager.default.contentsOfDirectory(atPath: r.audio.deletingLastPathComponent().path)) ?? []
        ok("changement de casse seul", names.contains(r.name.uppercased() + ".m4a") && names.contains(r.name.uppercased() + ".m4a.txt"))
        lib.undo(); lib.undo()
        ok("annulation", exists(a.audio) && exists(a.text) && lib.track(a.id)!.name == a.name && !lib.canUndo)
        // Paroles impossibles à déplacer : le morceau doit revenir à sa place.
        let ghost = a.text!.deletingLastPathComponent().appendingPathComponent("absent.txt")
        let dest = a.audio.deletingLastPathComponent().appendingPathComponent("rollback.m4a")
        ok("tout ou rien", fails { try Renamer.move(audio: (a.audio, dest), text: (ghost, ghost.appendingPathExtension("txt"))) } && exists(a.audio) && !exists(dest))
        lib.player.seek(lib.player.duration - 1); wait(3.5)
        ok("enchaîne sur le suivant", lib.currentID == lib.tracks[1].id && lib.player.playing)
        // Dossiers
        let c = lib.tracks.first { $0.text != nil && Track.copyNumber($0.audio.deletingPathExtension().lastPathComponent) != nil } ?? lib.tracks[2]
        try? lib.createFolder("Essai: tri")
        ok("dossier créé, vide et listé", lib.folders.contains { $0.name == "Essai- tri" && $0.count == 0 })
        ok("dossier en double refusé", fails { try lib.createFolder("ESSAI- TRI") })
        lib.play(a.id); wait(1.5)
        lib.move([a.id, c.id], to: "Essai- tri"); wait(1.5)
        if let m = lib.message { print("   message :", m); lib.message = nil }
        let ma = lib.track(a.id)!, mc = lib.track(c.id)!
        ok("déplacés avec leur texte", [ma, mc].allSatisfy { exists($0.audio) && exists($0.text) && $0.audio.path.contains("/Essai- tri/") }
            && !exists(a.audio) && !exists(a.text) && !exists(c.audio) && !exists(c.text))
        ok("le morceau déplacé joue toujours : \(lib.player.time)", lib.currentID == a.id && lib.player.playing && lib.player.time > 1.5)
        ok("relecture : mêmes paires", { lib.reload(); while lib.loading { wait(0.1) }
            return lib.track(a.id)?.text == ma.text && lib.track(c.id)?.text == mc.text && lib.currentID == a.id }())
        // Même nom déjà présent à l'arrivée : numéroté, rien d'écrasé.
        try? FileManager.default.copyItem(at: ma.audio, to: a.audio)
        try? Data("autre texte".utf8).write(to: a.text!)
        lib.reload(); while lib.loading { wait(0.1) }
        let twin = lib.tracks.first { $0.audio.path == a.audio.path }!
        lib.move([twin.id], to: "Essai- tri")
        let mt = lib.track(twin.id)!
        ok("nom pris → « \(mt.audio.lastPathComponent) »", mt.audio != ma.audio && mt.lyrics == "autre texte"
            && (try? Data(contentsOf: ma.text!)) == before && (try? String(contentsOf: mt.text!, encoding: .utf8)) == "autre texte")
        lib.undo()
        ok("déplacement annulé", exists(twin.audio) && exists(twin.text) && lib.track(twin.id)!.folder == a.folder)
        for u in [twin.audio, twin.text!] { try? FileManager.default.removeItem(at: u) }
        lib.reload(); while lib.loading { wait(0.1) }
        lib.undo()
        ok("groupe annulé", exists(a.audio) && exists(a.text) && exists(c.audio) && exists(c.text))
        // Import depuis l'extérieur : copie, l'original reste.
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("refrain-\(getpid())")
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let ext = out.appendingPathComponent("Dehors.m4a"), extText = out.appendingPathComponent("Dehors.m4a.txt")
        try? FileManager.default.copyItem(at: a.audio, to: ext); try? FileManager.default.copyItem(at: a.text!, to: extText)
        lib.drop([ext, extText], to: "Essai- tri"); while lib.loading { wait(0.1) }
        ok("import avec texte", exists(ext) && lib.tracks.contains { $0.name == "Dehors" && $0.folder == "Essai- tri" && $0.text != nil })
        try? FileManager.default.removeItem(at: out)
        lib.askDelete("Essai- tri")
        ok("avertissement : \(lib.deleting?.contents.summary ?? "?")", lib.deleting?.contents.summary == "1 morceau, 1 fichier texte")
        lib.play(lib.tracks.first { $0.name == "Dehors" }!.id); wait(0.5)
        lib.delete("Essai- tri")
        ok("dossier à la corbeille, lecture arrêtée", !exists(lib.url(of: "Essai- tri")) && lib.currentID == nil
            && !lib.folders.contains { $0.name == "Essai- tri" } && !lib.tracks.contains { $0.name == "Dehors" })
        lib.delete("")
        ok("la racine ne se supprime pas", exists(lib.root))
        ok("rien de perdu", (try? Scanner.scan(URL(fileURLWithPath: path)))?.tracks.filter { $0.text != nil }.count == count)
        sets(lib, setsURL, work, ok)
        return failed
    }
}
