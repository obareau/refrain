#!/bin/bash
# Vérifie le sillon, les aiguilles et la géométrie des objets, sans ouvrir Refrain.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
cat > "$T/main.swift" <<'SWIFT'
import Foundation
var bad = 0
func check(_ ok: Bool, _ what: String) { print((ok ? "✓ " : "✗ ") + what); if !ok { bad += 1 } }
func near(_ a: Double, _ b: Double, _ e: Double = 1e-6) -> Bool { abs(a - b) < e }

// 4 s à 48 kHz : gauche à 0,5 pendant 2 s puis silence, droite à 0,1 tout du long.
let rate = 48000
var s = [Float](repeating: 0, count: rate * 4 * 2)
for i in 0..<rate * 4 { let x = Float(sin(Double(i) * 0.06)); s[2 * i] = i < rate * 2 ? x * 0.5 : 0; s[2 * i + 1] = x * 0.1 }
var g = Groove(), h = Groove()
s.withUnsafeBufferPointer { g.feed($0, sampleRate: rate) }
s.withUnsafeBufferPointer { p in
    var i = 0
    while i < p.count { let n = min(2 * 1237, p.count - i); h.feed(UnsafeBufferPointer(rebasing: p[i..<i + n]), sampleRate: rate); i += n }
}
g.finish(); h.finish()
check(g == h && g.left.count == 200, "sillon : le même quel que soit le découpage, 50 crêtes par seconde")
check(near(g.level(1, right: false), -6, 0.2) && near(g.level(1, right: true), -20, 0.2), "aiguilles : gauche et droite séparées, au bon niveau")
let a = g.level(2.1, right: false), b = g.level(2.3, right: false)
check(a < -6 && b < a && near(a - b, 9, 0.2), "aiguilles : elles retombent après le son")
check(g.level(3.9, right: false) == -120 && g.level(99, right: true) == -120 && Groove().level(0, right: true) == -120, "aiguilles : au repos dans le silence et après la fin")
check(g.wave.count == 200 && g.wave[10] > 0.99 && g.wave[190] < 0.3, "sillon : dessin normalisé")
var empty = Groove(); empty.finish()
check(empty.wave.isEmpty, "sillon : fichier sans son")

check([0, 0.3, 1].allSatisfy { near(DeckMath.place(DeckMath.radius($0)), $0) } && DeckMath.radius(1) > DeckMath.label, "bras : position et rayon se répondent, sans toucher l'étiquette")
check([0.43, 0.7, 0.955, 1.16].allSatisfy { r in
    let t = DeckMath.tip(r), p = DeckMath.pivot
    return near(hypot(t.x, t.y), r) && near(hypot(t.x - p.x, t.y - p.y), DeckMath.arm)
}, "bras : la pointe tombe sur le sillon")
check(DeckMath.needle(-120) == 0 && DeckMath.needle(3) == 1 && DeckMath.needle(-45) > 0.05, "cadran : borné, décolle dès un son faible")
let w = DeckMath.spines([100, 200, 0, 300], width: 300)
check(near(w.reduce(0, +), 300) && w[0] < w[1] && w[1] < w[3] && near(w[1], w[2]), "bac : tranches selon la durée, durée inconnue = moyenne")
let many = DeckMath.spines([Double](repeating: 180, count: 200), width: 300)
check(near(many.reduce(0, +), 300) && many.allSatisfy { $0 > 0 } && DeckMath.spines([], width: 300).isEmpty, "bac : 200 disques tiennent dans la largeur")
check(Motif("Angélique") == Motif("angélique ") && Motif("Angélique") != Motif("Angélique (1)"), "pochette : stable pour un titre, différente d'un autre")
exit(bad == 0 ? 0 : 1)
SWIFT
swiftc "$HERE/Sources/Refrain/DeckMath.swift" "$HERE/Sources/Refrain/Motif.swift" "$T/main.swift" -o "$T/check"
"$T/check"
