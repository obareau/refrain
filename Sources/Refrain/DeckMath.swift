import Foundation

/// Le son d'un morceau, lu une fois : de quoi graver le sillon et faire vivre
/// les aiguilles. Crêtes gauche et droite, 50 fois par seconde.
struct Groove: Equatable {
    static let rate = 50
    private(set) var left: [Float] = []
    private(set) var right: [Float] = []
    private(set) var wave: [Float] = []     // 0…1, tout le morceau, pour le dessin
    private var l: Float = 0, r: Float = 0, filled = 0

    /// Stéréo entrelacée, par paquets de n'importe quelle taille.
    mutating func feed(_ s: UnsafeBufferPointer<Float>, sampleRate: Int) {
        let hop = sampleRate / Self.rate
        for i in 0..<s.count / 2 {
            l = max(l, abs(s[2 * i])); r = max(r, abs(s[2 * i + 1]))
            filled += 1
            if filled == hop { push() }
        }
    }

    mutating func finish(bins: Int = 1200) {
        if filled > 0 { push() }
        let n = left.count
        guard n > 0 else { return }
        let count = min(bins, n)
        wave = (0..<count).map { b in
            let a = b * n / count, z = max(a + 1, (b + 1) * n / count)
            return (a..<z).reduce(Float(0)) { max($0, left[$1], right[$1]) }
        }
        if let top = wave.max(), top > 0 { wave = wave.map { $0 / top } }
    }

    private mutating func push() {
        left.append(l); right.append(r)
        l = 0; r = 0; filled = 0
    }

    /// Niveau montré à l'instant `t`, en dBFS : l'aiguille monte d'un coup et
    /// retombe de 45 dB par seconde, comme un vrai cadran.
    func level(_ t: Double, right side: Bool) -> Double {
        let e = side ? right : left, i = Int(t * Double(Self.rate))
        guard t >= 0, !e.isEmpty, i < e.count + Self.rate else { return -120 }
        var best = -120.0
        for k in max(0, i - 60)...max(0, i) where k < e.count && e[k] > 0 {
            best = max(best, 20 * log10(Double(e[k])) - (t - Double(k) / Double(Self.rate)) * 45)
        }
        return best
    }
}

/// Géométrie des objets, sans dessin : vérifiée par `scripts/check_design.sh`.
enum DeckMath {
    // Le disque, en parts de son rayon.
    static let edge = 0.955, label = 0.36, inner = 0.43
    static let pivot = CGPoint(x: 1.10, y: -0.80), arm = 1.28

    /// Rayon du sillon pour une position dans le morceau (0…1), et l'inverse.
    static func radius(_ x: Double) -> Double { edge - (edge - inner) * x }
    static func place(_ r: Double) -> Double { (edge - r) / (edge - inner) }

    /// Rotation du bras, en radians, pour que la pointe soit à `r` du centre.
    static func armAngle(_ r: Double) -> Double {
        let s = tip(r)
        return atan2(-(s.x - pivot.x), s.y - pivot.y)
    }

    static func tip(_ r: Double) -> CGPoint {
        let d = hypot(pivot.x, pivot.y)
        let a = (r * r - arm * arm + d * d) / (2 * d), h = max(0, r * r - a * a).squareRoot()
        let u = CGPoint(x: pivot.x / d, y: pivot.y / d)
        return CGPoint(x: a * u.x - h * u.y, y: a * u.y + h * u.x)
    }

    /// Place de l'aiguille (0…1) pour un niveau : −60 dB à gauche, 0 à droite.
    static func needle(_ db: Double) -> Double { pow(max(0, min(1, (db + 60) / 60)), 1.8) }

    /// Tranches d'un bac : largeur selon la durée, jamais moins de `least`
    /// tant que la place le permet. La somme fait toujours `width`.
    static func spines(_ durations: [Double], width: Double, least: Double = 7) -> [Double] {
        let n = Double(durations.count)
        guard n > 0 else { return [] }
        let floor = min(least, width / n), known = durations.filter { $0 > 0 }
        let usual = known.isEmpty ? 1 : known.reduce(0, +) / Double(known.count)
        let d = durations.map { $0 > 0 ? $0 : usual }, sum = d.reduce(0, +)
        return d.map { floor + (width - floor * n) * $0 / sum }
    }
}
