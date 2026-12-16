import Foundation

/// `Refrain --selftest <dossier>` : renomme pour de vrai, donc à lancer
/// UNIQUEMENT sur une copie. `--scan <dossier>` ne fait que lire.
enum SelfTest {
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

    static func run(_ path: String) -> Int32 {
        setvbuf(stdout, nil, _IOLBF, 0)
        var failed: Int32 = 0
        func ok(_ what: String, _ c: Bool) { print(c ? "✓" : "✗", what); if !c { failed = 1 } }
        func fails(_ f: () throws -> Void) -> Bool { do { try f(); return false } catch { print("   →", error.localizedDescription); return true } }
        func exists(_ u: URL?) -> Bool { u.map { FileManager.default.fileExists(atPath: $0.path) } ?? false }
        func wait(_ s: Double) { RunLoop.main.run(until: Date() + s) }

        let lib = Library()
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
        return failed
    }
}
