import Foundation

/// Réglages de l'automix : deux choix indépendants.
struct Automix {
    var sort = false      // ranger par tempo
    var sync = false      // caler les rythmes pendant les fondus
    var trim = false      // couper jusqu'à 30 s d'intro ou de fin sans rythme
    var on: Bool { sort || sync }
}

/// Le passage d'un morceau dans la mixtape : quelle partie, à quelle vitesse.
/// La vitesse compte les images lues par image écrite ; 1 = vitesse d'origine.
struct Lane {
    var start: Double, end: Double
    var fadeIn = 0.0, fadeOut = 0.0          // en images écrites
    var rateIn = 1.0, rateOut = 1.0
    private var a = 0.0, b = 0.0, glide = 1.0

    init(start: Double, end: Double) { self.start = start; self.end = end }

    /// Après le fondu, retour progressif à la vitesse d'origine, en 20 s si la place le permet.
    mutating func settle() {
        a = start + fadeIn * rateIn
        b = end - fadeOut * rateOut
        glide = max(1, min(20 * Double(Decoder.rate), (b - a) / 2))
    }
    var tail: Double { b }
    func rate(_ p: Double) -> Double {
        if p < a + glide { return p <= a ? rateIn : rateIn + (1 - rateIn) * (p - a) / glide }
        if p > b - glide { return p >= b ? rateOut : 1 + (rateOut - 1) * (p - b + glide) / glide }
        return 1
    }
}

/// Ce que la mixtape a fait de chaque morceau, pour la tracklist.
struct MixResult {
    var order: [Int]            // indices d'origine, dans l'ordre de passage
    var starts: [Int] = []
    var bpm: [Double?] = []
    var synced: [Bool] = []     // le passage vers ce morceau est calé
}

enum Planner {
    static let clear = 0.1            // en dessous, pas de rythme assez net
    static let reach = 0.06           // écart de tempo rattrapable : 3 % pour chacun

    /// Les morceaux sans rythme net ouvrent, puis le tempo monte. 70 et 140 BPM
    /// se valent : la suite commence après le plus grand trou entre deux tempos.
    static func order(_ bpm: [Double?]) -> [Int] {
        let calm = bpm.indices.filter { bpm[$0] == nil }
        func turn(_ i: Int) -> Double { let x = log2(bpm[i]!); return x - x.rounded(.down) }
        let s = bpm.indices.filter { bpm[$0] != nil }.sorted { (turn($0), $0) < (turn($1), $1) }
        guard s.count > 1 else { return calm + s }
        let gaps = s.indices.map { k in k == 0 ? turn(s[0]) + 1 - turn(s[s.count - 1]) : turn(s[k]) - turn(s[k - 1]) }
        let cut = gaps.indices.max { gaps[$0] < gaps[$1] }!
        return calm + s[cut...] + s[..<cut]
    }

    /// Prépare les passages ; `infos` et `bpm` sont déjà dans l'ordre final.
    static func lanes(_ infos: [Analysis], bpm: [Double?], fade seconds: Double, sync: Bool, trim: Bool) -> ([Lane], [Bool]) {
        let rate = Double(Decoder.rate)
        var lanes = infos.map { Lane(start: Double($0.first), end: Double($0.end)) }
        var synced = [Bool](repeating: false, count: infos.count)
        for i in 0..<max(0, infos.count - 1) {
            let la = lanes[i].end - lanes[i].start, lb = lanes[i + 1].end - lanes[i + 1].start
            var fade = min(seconds * rate, (la / 2).rounded(.down), (lb / 2).rounded(.down)).rounded(.down)
            if sync, seconds > 0, let x = bpm[i], let y = bpm[i + 1],
               let j = join(infos[i], lanes[i], x, infos[i + 1], lanes[i + 1], y, seconds: seconds, trim: trim) {
                fade = j.fade
                lanes[i].end = j.end
                lanes[i].rateOut = j.rateOut
                lanes[i + 1].rateIn = j.rateIn
                lanes[i + 1].start = j.start
                synced[i + 1] = true
            }
            lanes[i].fadeOut = fade
            lanes[i + 1].fadeIn = fade
        }
        for i in lanes.indices { lanes[i].settle() }
        return (lanes, synced)
    }

    private struct Join { var fade, rateOut, rateIn, start, end: Double }

    private static func join(_ a: Analysis, _ la: Lane, _ x: Double, _ b: Analysis, _ lb: Lane, _ y: Double, seconds: Double, trim: Bool) -> Join? {
        let rate = Double(Decoder.rate)
        guard let out = Tempo.grid(a.onsets, bpm: x, end: true), let into = Tempo.grid(b.onsets, bpm: y, end: false) else { return nil }
        // Simple ou double tempo, au plus proche.
        let k = [0.5, 1, 2].min { abs(log2(into.period * $0 / out.period)) < abs(log2(into.period * $1 / out.period)) }!
        let q = into.period * k
        guard abs(q / out.period - 1) <= reach else { return nil }
        let period = (out.period * q).squareRoot()          // les deux se rejoignent à mi-chemin
        let rateOut = out.period / period, rateIn = q / period
        // Un nombre entier de mesures à quatre temps.
        let fade = (max(1, (seconds * rate / (4 * period)).rounded()) * 4 * period).rounded()
        let ca = Tempo.flatten(a.onsets[...]), cb = Tempo.flatten(b.onsets[...]), hop = Double(Onsets.hop)
        let cut = trim ? 30 * rate : 0, rest = 2 * fade + 10 * rate

        // Sortie : le plus tard possible, là où le rythme s'entend encore.
        var end = la.end, ok = false
        while la.end - end <= cut, end - la.start > rest {
            if Tempo.beats(ca, out, from: end - fade * rateOut, length: fade * rateOut) { ok = true; break }
            end -= 4 * out.period
        }
        guard ok else { return nil }
        let tail = end - fade * rateOut
        let t = mod((out.beat - tail) / rateOut, period)     // premier temps du sortant dans le fondu
        // Entrée : le plus tôt possible, sur le même temps.
        let first = lb.start + mod(into.beat - t * rateIn - lb.start, q)
        func fits(_ s: Double) -> Bool { lb.end - s > rest && Tempo.beats(cb, into, from: s, length: fade * rateIn) }
        var s = first
        while !fits(s) {
            s += q
            guard s - first <= max(cut, 3 * q) else { return nil }
        }
        // Quel temps de la mesure tombe sur quel autre ? Et les attaques coïncident-elles
        // pour de bon ? Un petit écart se corrige, au-delà de 30 ms le passage est refusé.
        var best = (start: s, score: -1.0)
        for c in 0..<4 where fits(s + Double(c) * q) {
            let from = s + Double(c) * q
            let hits = (-8...8).map { d -> Double in
                var score = 0.0
                for p in stride(from: 0, to: fade, by: hop) {
                    let i = Int((tail + p * rateOut) / hop), j = Int((from + p * rateIn) / hop) + d
                    if i < ca.count, j >= 0, j < cb.count { score += Double(ca[i] * cb[j]) * sin(p / fade * .pi) }
                }
                return score
            }
            let top = hits.indices.max { hits[$0] < hits[$1] }!
            guard abs(top - 8) <= 3 else { continue }
            let x0 = hits[top - 1], x1 = hits[top], x2 = hits[top + 1], bend = x0 - 2 * x1 + x2
            let late = Double(top - 8) + (bend < 0 ? 0.5 * (x0 - x2) / bend : 0)
            if hits[top] > best.score * 1.02 { best = (abs(late) > 0.8 ? max(lb.start, from + late * hop) : from, hits[top]) }
        }
        guard best.score > 0 else { return nil }
        return Join(fade: fade, rateOut: rateOut, rateIn: rateIn, start: best.start, end: end)
    }

    private static func mod(_ x: Double, _ m: Double) -> Double { x - (x / m).rounded(.down) * m }
}

/// Lit un morceau à vitesse variable, sans perte audible : sinus cardinal fenêtré sur 32 points.
struct Resampler {
    private static let taps = 32, phases = 512
    private static let table: [Float] = {
        var t = [Float](repeating: 0, count: (phases + 1) * taps)
        for f in 0...phases {
            var sum = 0.0, row = [Double](repeating: 0, count: taps)
            for k in 0..<taps {
                let x = Double(k - taps / 2 + 1) - Double(f) / Double(phases)
                let w = abs(x) >= 16 ? 0 : 0.42 + 0.5 * cos(.pi * x / 16) + 0.08 * cos(2 * .pi * x / 16)
                row[k] = (x == 0 ? 1 : sin(.pi * x) / (.pi * x)) * w
                sum += row[k]
            }
            for k in 0..<taps { t[f * taps + k] = Float(row[k] / sum) }
        }
        return t
    }()

    private let lane: Lane
    private var pos: Double
    private var held: [Float] = []      // stéréo entrelacé
    private var base: Int               // image source de held[0]
    private var at = 0

    init(_ lane: Lane) { self.lane = lane; pos = lane.start; base = max(0, Int(lane.start) - Resampler.taps) }

    /// `body` reçoit la position lue et l'image produite.
    mutating func feed(_ s: UnsafeBufferPointer<Float>, _ body: (Double, Float, Float) throws -> Void) rethrows {
        let n = s.count / 2, skip = min(n, max(0, base + held.count / 2 - at))
        held.append(contentsOf: s[(2 * skip)...])
        at += n
        try run(body)
    }
    mutating func finish(_ body: (Double, Float, Float) throws -> Void) rethrows {
        held.append(contentsOf: [Float](repeating: 0, count: 2 * Resampler.taps))
        try run(body)
    }

    private mutating func run(_ body: (Double, Float, Float) throws -> Void) rethrows {
        let taps = Resampler.taps, limit = Double(base + held.count / 2 - taps / 2 - 1)
        var p = pos
        try held.withUnsafeBufferPointer { h in
            try Resampler.table.withUnsafeBufferPointer { t in
                while p < lane.end, p < limit {
                    let i = Int(p), f = p - Double(i)
                    if f < 1e-9 {
                        try body(p, h[2 * (i - base)], h[2 * (i - base) + 1])
                    } else {
                        let x = f * Double(Resampler.phases), row = Int(x), m = Float(x - Double(row))
                        var l: Float = 0, r: Float = 0
                        let from = i - taps / 2 + 1 - base
                        for k in 0..<taps where from + k >= 0 {
                            let u = t[row * taps + k], c = u + (t[(row + 1) * taps + k] - u) * m
                            l += h[2 * (from + k)] * c; r += h[2 * (from + k) + 1] * c
                        }
                        try body(p, l, r)
                    }
                    p += lane.rate(p)
                }
            }
        }
        pos = p
        let drop = min(held.count / 2, max(0, Int(p) - taps - base))
        if drop > 0 { held.removeFirst(2 * drop); base += drop }
    }
}
