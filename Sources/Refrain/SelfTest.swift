import Foundation

/// `Refrain --selftest <dossier>` : renomme pour de vrai, donc à lancer
/// UNIQUEMENT sur une copie. `--scan <dossier>` ne fait que lire.
enum SelfTest {
    static func scan(_ path: String) -> Int32 {
        do {
            let l = try Scanner.scan(URL(fileURLWithPath: path)) { _ in 0 }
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
        var failed: Int32 = 0
        func ok(_ what: String, _ c: Bool) { print(c ? "✓" : "✗", what); if !c { failed = 1 } }
        func fails(_ f: () throws -> Void) -> Bool { do { try f(); return false } catch { print("   →", error.localizedDescription); return true } }
        func exists(_ u: URL?) -> Bool { u.map { FileManager.default.fileExists(atPath: $0.path) } ?? false }
        func wait(_ s: Double) { RunLoop.main.run(until: Date() + s) }

        let lib = Library()
        let volume = lib.player.volume
        lib.player.volume = 0
        defer { lib.player.volume = volume }   // le réglage est mémorisé : le rendre
        guard let list = try? Scanner.scan(URL(fileURLWithPath: path), id: { _ in 0 }), list.count >= 3 else { print("✗ dossier"); return 1 }
        lib.adopt(list)
        let count = list.count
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
        ok("rien de perdu", (try? Scanner.scan(URL(fileURLWithPath: path)) { _ in 0 })?.filter { $0.text != nil }.count == count)
        return failed
    }
}
