import Accelerate

/// Courbe des attaques d'un morceau (100 points par seconde) : ce qui permet de
/// mesurer le tempo et de savoir où tombent les temps.
struct Onsets {
    static let hop = Decoder.rate / 100
    private(set) var curve: [Float] = []

    private static let size = 1024
    private let fft = vDSP.FFT(log2n: 10, radix: .radix2, ofType: DSPSplitComplex.self)!
    private let window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: 1024, isHalfWindow: false)
    private var pending: [Float] = []
    private var last = [Float](repeating: 0, count: 512)

    /// Reçoit du stéréo entrelacé.
    mutating func feed(_ s: UnsafeBufferPointer<Float>) {
        pending.reserveCapacity(pending.count + s.count / 2)
        for i in 0..<s.count / 2 { pending.append((s[2 * i] + s[2 * i + 1]) * 0.5) }
        var at = 0
        while at + Onsets.size <= pending.count {
            curve.append(rise(Array(pending[at..<at + Onsets.size])))
            at += Onsets.hop
        }
        pending.removeFirst(at)
    }

    /// De combien le spectre monte depuis l'image précédente, la grosse caisse comptant double.
    private mutating func rise(_ frame: [Float]) -> Float {
        let x = vDSP.multiply(frame, window)
        var re = [Float](repeating: 0, count: 512), im = re, mag = re
        re.withUnsafeMutableBufferPointer { r in
            im.withUnsafeMutableBufferPointer { i in
                var split = DSPSplitComplex(realp: r.baseAddress!, imagp: i.baseAddress!)
                x.withUnsafeBytes { vDSP_ctoz($0.bindMemory(to: DSPComplex.self).baseAddress!, 2, &split, 1, 512) }
                fft.forward(input: split, output: &split)
                split.imagp[0] = 0
                vDSP_zvabs(&split, 1, &mag, 1, 512)
            }
        }
        var one: Float = 1, n = Int32(512), low: Float = 0, high: Float = 0
        vDSP_vsadd(mag, 1, &one, &mag, 1, 512)
        vvlogf(&mag, mag, &n)
        for k in 0..<5 { low += max(0, mag[k] - last[k]) }
        for k in 5..<340 { high += max(0, mag[k] - last[k]) }
        last = mag
        return low / 5 * 2 + high / 335
    }
}

/// Une pulsation régulière : période et position d'un temps, en images à 48 kHz.
struct Pulse {
    var period: Double
    var beat: Double
    var bpm: Double { 60 * Double(Decoder.rate) / period }
    func near(_ p: Double) -> Double { beat + ((p - beat) / period).rounded() * period }
}

enum Tempo {
    /// Enlève la moyenne glissante : seules les attaques comptent, pas le volume.
    static func flatten(_ c: ArraySlice<Float>) -> [Float] {
        let v = Array(c), half = 40
        guard v.count > 2 * half else { return [] }
        var sums = [0.0]
        for x in v { sums.append(sums.last! + Double(x)) }
        return v.indices.map { i in
            let a = max(0, i - half), b = min(v.count, i + half + 1)
            return max(0, v[i] - Float((sums[b] - sums[a]) / Double(b - a)))
        }
    }

    /// Tempo du morceau entier. `hint` (BPM demandé à Suno) ne sert qu'à choisir
    /// entre simple et double tempo, jamais à inventer une mesure.
    static func global(_ curve: [Float], hint: Int?) -> (bpm: Double, strength: Double)? {
        var x = flatten(curve[...])
        guard x.count > 2000 else { return nil }
        let mean = vDSP.mean(x)
        x = vDSP.add(-mean, x)
        let energy = Double(vDSP.sumOfSquares(x))
        guard energy > 0 else { return nil }
        // Ressemblance du morceau avec lui-même, décalé de 0,2 à 8 secondes.
        let most = 850
        var same = [Double](repeating: 0, count: most + 1)
        x.withUnsafeBufferPointer { p in
            for lag in 15...most {
                var d: Float = 0
                vDSP_dotpr(p.baseAddress!, 1, p.baseAddress! + lag, 1, &d, vDSP_Length(p.count - lag))
                same[lag] = Double(d) / energy
            }
        }
        func at(_ lag: Double) -> Double {
            let i = Int(lag), f = lag - Double(i)
            return i + 1 > most ? 0 : same[i] * (1 - f) + same[i + 1] * f
        }
        // Seconde vue, par fréquences, sur des fenêtres de 20 s. Le décalage seul se
        // trompe vers les sous-multiples, les fréquences seules vers les multiples :
        // leur produit ne garde que le tempo vu par les deux.
        let raw = flatten(curve[...]), span = min(2000, raw.count)
        var seen = [Double](repeating: 0, count: 2 * 1300 + 1101)      // de 55 à 425 BPM par 0,1
        for step in stride(from: 0, to: seen.count, by: 5) {
            let w = 2 * .pi * (55 + Double(step) * 0.1) / 6000
            let c = Float(cos(w)), s = Float(sin(w))
            var sum = 0.0, count = 0.0, start = 0
            while start + span <= raw.count {
                var re: Float = 0, im: Float = 0, cr: Float = 1, ci: Float = 0, all: Float = 1e-6
                for v in raw[start..<start + span] {
                    re += v * cr; im += v * ci; all += v
                    (cr, ci) = (cr * c - ci * s, cr * s + ci * c)
                }
                sum += Double(hypot(re, im) / all); count += 1
                start += 1000
            }
            for k in step..<min(step + 5, seen.count) { seen[k] = sum / count }
        }
        func pulse(_ bpm: Double) -> Double {
            let i = Int((bpm - 55) * 10)
            return seen.indices.contains(i) ? seen[i] : 0
        }
        var best = (bpm: 0.0, score: -1.0)
        for step in 0...1300 {
            let bpm = 55 + Double(step) * 0.1, lag = 6000 / bpm
            let score = (at(lag) + at(2 * lag) + at(4 * lag) + at(8 * lag > 840 ? 4 * lag : 8 * lag)) / 4
            let taste = exp(-0.5 * pow(log2(bpm / 120) / 0.8, 2))
            let both = max(0, score) * (pulse(bpm) + 0.5 * pulse(2 * bpm)) * taste
            if both > best.score { best = (bpm, both) }
        }
        var bpm = best.bpm
        if let hint {
            for k in [0.5, 2.0] where abs(bpm * k / Double(hint) - 1) < 0.04 { bpm *= k }
        }
        let lag = 6000 / bpm
        return (bpm, (at(lag) + at(2 * lag) + at(4 * lag)) / 3)
    }

    /// La grille des temps : période exacte et position d'un temps, en images depuis
    /// le début du fichier. Cherchée sur le morceau entier, où elle est bien plus sûre
    /// que dans une intro ou une fin, et contrôlée sur la moitié utile. nil si elle flotte.
    static func grid(_ curve: [Float], bpm: Double, end: Bool) -> Pulse? {
        let n = curve.count, half = end ? n / 2..<n : 0..<n / 2
        let whole = grid(curve, 0..<n, bpm), part = grid(curve, half, bpm)
        guard let whole, let part else { return whole ?? part }
        // En désaccord de plus de 25 ms au milieu de la moitié : c'est la moitié utile qui compte.
        let at = Double((half.lowerBound + half.upperBound) / 2 * Onsets.hop)
        var gap = (whole.near(at) - part.near(at)) / whole.period
        gap -= gap.rounded()
        return abs(gap) * whole.period <= 0.025 * Double(Decoder.rate) ? whole : part
    }

    /// Le rythme s'entend-il vraiment dans ce passage, et sur la grille ? `flat` : courbe aplanie.
    static func beats(_ flat: [Float], _ g: Pulse, from: Double, length: Double) -> Bool {
        let hop = Double(Onsets.hop), a = Int(from / hop), b = min(flat.count, Int((from + length) / hop))
        guard a >= 0, b - a > 100 else { return false }
        let f = hop / g.period
        for k in [1.0, 2] {       // noires, sinon croches
            var re = 0.0, im = 0.0, all = 1e-9
            for i in a..<b {
                let v = Double(flat[i]), w = 2 * .pi * (Double(i) - g.beat / hop) * f * k
                re += v * cos(w); im += v * sin(w); all += v
            }
            if hypot(re, im) / all >= 0.12 { return abs(atan2(im, re) / (2 * .pi)) <= 0.15 }
        }
        return false
    }

    static func grid(_ curve: [Float], _ range: Range<Int>, _ bpm: Double) -> Pulse? {
        guard range.count > 3000 else { return nil }
        let x = flatten(curve[range]), n = Double(x.count), total = Double(vDSP.sum(x))
        guard total > 0 else { return nil }
        func turn(_ f: Double, _ r: Range<Int>) -> (re: Double, im: Double) {      // f en tours par point
            var re = 0.0, im = 0.0
            let c = cos(2 * .pi * f), s = sin(2 * .pi * f), from = 2 * .pi * f * Double(r.lowerBound)
            var cr = cos(from), ci = sin(from)
            for i in r {
                re += Double(x[i]) * cr; im += Double(x[i]) * ci
                (cr, ci) = (cr * c - ci * s, cr * s + ci * c)
            }
            return (re, im)
        }
        func size(_ v: (re: Double, im: Double)) -> Double { hypot(v.re, v.im) }
        let all = x.indices
        func weight(_ f: Double) -> Double { size(turn(f, all)) + 0.5 * size(turn(2 * f, all)) }
        let f0 = bpm / 6000
        var best = (f: f0, w: -1.0), step = 0.25 / n, f = f0 * 0.99
        while f <= f0 * 1.01 { let w = weight(f); if w > best.w { best = (f, w) }; f += step }
        while step > 1e-8 {
            step /= 2
            for g in [best.f - step, best.f + step] { let w = weight(g); if w > best.w { best = (g, w) } }
        }
        // Nette, et la même partout : les passages de 20 s doivent s'additionner, pas se contredire.
        let h = [1.0, 2, 4].map { turn(best.f * $0, all) }
        // La pulsation peut être portée par les noires ou par les croches.
        let steady = [0, 1].map { k -> Bool in
            let f = best.f * Double(k + 1)
            let parts = stride(from: 0, to: x.count - 1000, by: 2000).map { size(turn(f, $0..<min(x.count, $0 + 2000))) }.reduce(0, +)
            return size(h[k]) / total >= 0.05 && size(h[k]) / parts >= 0.75
        }
        guard steady[0] || steady[1] else { return nil }
        // Position du temps : noires, croches et doubles croches doivent tomber ensemble,
        // au plus près de la noire pour ne pas prendre un contretemps pour un temps.
        var top = (at: 0.0, score: -Double.infinity)
        let quarter = atan2(h[0].im, h[0].re) / (2 * .pi)
        for k in steady[0] ? -200...200 : -500...499 {
            let p = quarter + Double(k) / 1000
            let score = zip([1.0, 2, 4], h).map { $1.re * cos(2 * .pi * $0 * p) + $1.im * sin(2 * .pi * $0 * p) }.reduce(0, +)
            if score > top.score { top = (p, score) }
        }
        let hop = Double(Onsets.hop)
        return Pulse(period: hop / best.f, beat: (Double(range.lowerBound) + top.at / best.f) * hop)
    }
}
