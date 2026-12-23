import AVFoundation

struct Cancelled: Error {}

/// Décode n'importe quel morceau en 48 kHz stéréo flottant entrelacé, par paquets.
/// AVAssetReader est la seule voie : AVAudioFile refuse l'Opus en M4A.
enum Decoder {
    static let rate = 48000

    static func read(_ url: URL, _ body: (UnsafeBufferPointer<Float>) throws -> Void) throws {
        let asset = AVURLAsset(url: url)
        let wait = DispatchSemaphore(value: 0)
        var track: AVAssetTrack?, problem: Error?
        asset.loadTracks(withMediaType: .audio) { t, e in track = t?.first; problem = e; wait.signal() }
        wait.wait()
        func fail(_ e: Error?) -> RenameError {
            RenameError(message: "« \(url.lastPathComponent) » ne peut pas être décodé : \(e?.localizedDescription ?? "pas de piste audio").")
        }
        guard let track else { throw fail(problem) }
        let reader = try AVAssetReader(asset: asset)
        let out = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false,
            AVLinearPCMIsBigEndianKey: false,
        ])
        out.alwaysCopiesSampleData = false
        reader.add(out)
        guard reader.startReading() else { throw fail(reader.error) }
        defer { if reader.status == .reading { reader.cancelReading() } }
        var samples: [Float] = []
        while let buffer = out.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            let bytes = CMBlockBufferGetDataLength(block)
            if samples.count < bytes / 4 { samples = [Float](repeating: 0, count: bytes / 4) }
            let status = samples.withUnsafeMutableBytes { CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: bytes, destination: $0.baseAddress!) }
            guard status == noErr else { throw fail(nil) }
            try samples.withUnsafeBufferPointer { try body(UnsafeBufferPointer(rebasing: $0[0..<bytes / 4])) }
        }
        guard reader.status == .completed else { throw fail(reader.error) }
    }
}

/// Volume perçu (LUFS, norme ITU-R BS.1770), crête, et silences du début et de la fin.
struct Analysis {
    var frames = 0
    var first = 0          // première image audible
    var end = 0            // juste après la dernière
    var peak: Float = 0
    var lufs: Double?      // nil : silence
    var onsets: [Float] = []

    static func run(_ url: URL, rhythm: Bool = false, cancelled: () -> Bool) throws -> Analysis {
        var a = Analysis(), onsets = Onsets()
        var k = [KFilter(), KFilter()]
        let hop = Decoder.rate / 10          // blocs de 400 ms avancés de 100 ms
        var hops: [Double] = [], sum = 0.0, filled = 0
        try Decoder.read(url) { s in
            if cancelled() { throw Cancelled() }
            if rhythm { onsets.feed(s) }
            for i in 0..<s.count / 2 {
                let l = s[2 * i], r = s[2 * i + 1], m = max(abs(l), abs(r))
                if m > a.peak { a.peak = m }
                let x = k[0].step(Double(l)), y = k[1].step(Double(r))
                sum += x * x + y * y
                filled += 1
                if filled == hop { hops.append(sum / Double(hop)); sum = 0; filled = 0 }
            }
            a.frames += s.count / 2
        }
        a.end = a.frames
        a.onsets = onsets.curve
        guard hops.count >= 4 else { return a }
        let blocks = (3..<hops.count).map { (hops[$0] + hops[$0 - 1] + hops[$0 - 2] + hops[$0 - 3]) / 4 }
        func loud(_ p: Double) -> Double { -0.691 + 10 * log10(p) }
        func mean(_ b: [Double]) -> Double { b.reduce(0, +) / Double(b.count) }
        let audible = blocks.filter { $0 > 0 && loud($0) > -70 }
        guard !audible.isEmpty else { return a }
        let gate = loud(mean(audible)) - 10
        let lufs = loud(mean(audible.filter { loud($0) > gate }))
        a.lufs = lufs
        // Presque muet : 30 dB sous le volume du morceau. Au volume perçu, et non
        // à la crête, sinon un simple craquement passerait pour de la musique.
        let heard = { (p: Double) in p > 0 && loud(p) > lufs - 30 }
        if let i = hops.firstIndex(where: heard), let j = hops.lastIndex(where: heard) {
            a.first = i * hop
            a.end = j == hops.count - 1 ? a.frames : (j + 1) * hop
        }
        return a
    }

    /// Filtre K de la norme, coefficients pour 48 kHz.
    private struct KFilter {
        var a1 = 0.0, a2 = 0.0, b1 = 0.0, b2 = 0.0
        mutating func step(_ x: Double) -> Double {
            let y = 1.53512485958697 * x + a1
            a1 = -2.69169618940638 * x + 1.69065929318241 * y + a2
            a2 = 1.19839281085285 * x - 0.73248077421585 * y
            let z = y + b1
            b1 = -2 * y + 1.99004745483398 * z + b2
            b2 = y - 0.99007225036621 * z
            return z
        }
    }
}

enum AudioFormat: String, CaseIterable, Identifiable {
    case m4a, mp3, flac
    var id: String { rawValue }
    var label: String {
        switch self {
        case .m4a: return "M4A (léger)"
        case .mp3: return "MP3 (partout)"
        case .flac: return "FLAC (sans perte)"
        }
    }
    /// Réglages AAC ; le FLAC est décrit dans Writer, le MP3 dans MP3Encoder.
    var settings: [String: Any] {
        [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: Decoder.rate, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 256_000]
    }
}

/// Écrit des échantillons stéréo entrelacés. Le fichier est complet après finish(), une fois l'objet libéré.
final class Writer {
    private var file: AVAudioFile?
    private var flac: ExtAudioFileRef?
    private var mp3: MP3Encoder?
    private let buffer: AVAudioPCMBuffer
    private(set) var frames = 0

    init(_ url: URL, _ format: AudioFormat) throws {
        let pcm = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(Decoder.rate), channels: 2, interleaved: true)!
        buffer = AVAudioPCMBuffer(pcmFormat: pcm, frameCapacity: 16384)!
        if format == .mp3 { mp3 = try MP3Encoder(url); return }
        guard format == .flac else {
            file = try AVAudioFile(forWriting: url, settings: format.settings, commonFormat: .pcmFormatFloat32, interleaved: true)
            return
        }
        // AVAudioFile n'écrit le FLAC qu'en 24 bits : passer par ExtAudioFile pour 16.
        var asbd = AudioStreamBasicDescription()
        asbd.mSampleRate = Double(Decoder.rate)
        asbd.mFormatID = kAudioFormatFLAC
        asbd.mFormatFlags = kAppleLosslessFormatFlag_16BitSourceData
        asbd.mChannelsPerFrame = 2
        try Writer.check(ExtAudioFileCreateWithURL(url as CFURL, kAudioFileFLACType, &asbd, nil, AudioFileFlags.eraseFile.rawValue, &flac))
        var client = pcm.streamDescription.pointee
        try Writer.check(ExtAudioFileSetProperty(flac!, kExtAudioFileProperty_ClientDataFormat, UInt32(MemoryLayout.size(ofValue: client)), &client))
    }

    deinit { if let flac { ExtAudioFileDispose(flac) } }

    private static func check(_ s: OSStatus) throws {
        if s != noErr { throw RenameError(message: "L'écriture audio a échoué (erreur \(s)). Le disque est peut-être plein.") }
    }

    func finish() throws { try mp3?.finish() }

    func write(_ s: UnsafeBufferPointer<Float>) throws {
        if let mp3 { try mp3.write(s); frames += s.count / 2; return }
        var at = 0
        while at < s.count {
            let n = min(s.count - at, Int(buffer.frameCapacity) * 2)
            buffer.floatChannelData![0].update(from: s.baseAddress! + at, count: n)
            buffer.frameLength = AVAudioFrameCount(n / 2)
            if let flac {
                try Writer.check(ExtAudioFileWrite(flac, AVAudioFrameCount(n / 2), buffer.audioBufferList))
            } else { try file!.write(from: buffer) }
            at += n
        }
        frames += s.count / 2
    }
    func write(_ s: [Float]) throws { try s.withUnsafeBufferPointer { try write($0) } }
}

enum Mixer {
    static let target = -14.0            // LUFS
    static let ceiling: Float = 0.891    // −1 dB

    /// Enchaîne les morceaux avec un fondu à puissance constante. Les silences du
    /// début et de la fin sont coupés, sinon le fondu tomberait dans le vide.
    /// `hints` : BPM demandés à Suno, pour trancher entre simple et double tempo.
    static func mix(_ urls: [URL], hints: [Int?], fade seconds: Double, level: Bool, automix: Automix, to writer: Writer,
                    progress: @escaping (Double) -> Void, cancelled: @escaping () -> Bool) throws -> MixResult {
        // 1. Analyse, plusieurs morceaux à la fois.
        var infos = [(Analysis, Double?)?](repeating: nil, count: urls.count), failure: Error?, done = 0
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: urls.count) { i in
            lock.lock(); let stop = failure != nil; lock.unlock()
            if stop { return }
            let r = Result { () -> (Analysis, Double?) in
                let a = try Analysis.run(urls[i], rhythm: automix.on, cancelled: cancelled)
                let t = automix.on ? Tempo.global(a.onsets, hint: hints[i]) : nil
                return (a, t.flatMap { $0.strength >= Planner.clear ? $0.bpm : nil })
            }
            lock.lock()
            switch r {
            case .success(let a): infos[i] = a
            case .failure(let e): if failure == nil { failure = e }
            }
            done += 1
            let p = Double(done) / Double(urls.count) * 0.4
            lock.unlock()
            progress(p)
        }
        if let failure { throw failure }
        let order = automix.sort ? Planner.order(infos.map { $0!.1 }) : Array(urls.indices)
        let all = order.map { infos[$0]!.0 }
        var result = MixResult(order: order, bpm: order.map { infos[$0]!.1 })
        let (lanes, synced) = Planner.lanes(all, bpm: result.bpm, fade: seconds, sync: automix.sync, trim: automix.trim)
        result.synced = synced
        // 2. Mixage au fil de l'eau : seule la fin d'un morceau reste en mémoire.
        let total = max(1, lanes.map { $0.end - $0.start }.reduce(0, +))
        var tail: [Float] = [], before = 0.0
        for (i, lane) in lanes.enumerated() {
            let a = all[i], fout = Float(lane.fadeOut)
            var gain = level ? a.lufs.map { Float(pow(10, (target - $0) / 20)) } ?? 1 : 1
            // Une crête ne dépasse jamais le plafond, même pour un morceau peu fort.
            if a.peak * gain > ceiling { gain = ceiling / a.peak }
            result.starts.append(writer.frames)
            var head = tail                      // fin du précédent, déjà atténuée
            let fin = head.count / 2
            tail = []
            tail.reserveCapacity(Int(fout) * 2 + 4)
            var p = 0, out: [Float] = [], reader = Resampler(lane), seen = 0
            let body = { (pos: Double, x: Float, y: Float) throws in
                let l = x * gain, r = y * gain
                if p < fin {
                    let g = sin(Float(p) / Float(fin) * .pi / 2)
                    head[2 * p] += l * g; head[2 * p + 1] += r * g
                    if p == fin - 1 { limit(&head); try writer.write(head); head = [] }
                } else if fout > 0, pos >= lane.tail {
                    let g = cos(min(1, Float(tail.count / 2) / fout) * .pi / 2)
                    tail.append(l * g); tail.append(r * g)
                } else { out.append(l); out.append(r) }
                p += 1
            }
            try Decoder.read(urls[order[i]]) { s in
                if cancelled() { throw Cancelled() }
                out.removeAll(keepingCapacity: true)
                try reader.feed(s, body)
                if !out.isEmpty { try writer.write(out) }
                seen += s.count / 2
                progress(0.4 + 0.6 * (before + min(max(0, Double(seen) - lane.start), lane.end - lane.start)) / total)
            }
            out.removeAll()
            try reader.finish(body)
            if !head.isEmpty { limit(&head); try writer.write(head) }
            if !out.isEmpty { try writer.write(out) }
            before += lane.end - lane.start
        }
        return result
    }

    /// Deux morceaux superposés peuvent dépasser le plafond : baisse le volume
    /// juste autour des crêtes, en douceur.
    static func limit(_ s: inout [Float]) {
        let n = s.count / 2, half = Decoder.rate / 200        // 5 ms de chaque côté
        var need = [Float](repeating: 1, count: n), over = false
        for i in 0..<n {
            let m = max(abs(s[2 * i]), abs(s[2 * i + 1]))
            if m > ceiling { need[i] = ceiling / m; over = true }
        }
        guard over else { return }
        // Minimum glissant, puis moyenne sur la même largeur.
        var low = [Float](repeating: 1, count: n), queue: [Int] = [], first = 0
        for i in 0..<(n + half) {
            if i < n {
                while queue.count > first, need[queue[queue.count - 1]] >= need[i] { queue.removeLast() }
                queue.append(i)
            }
            let c = i - half
            if c >= 0 {
                while queue[first] < c - half { first += 1 }
                low[c] = need[queue[first]]
            }
        }
        var sum = 0.0
        func at(_ i: Int) -> Double { i < 0 || i >= n ? 1 : Double(low[i]) }
        for i in -half...half { sum += at(i) }
        for i in 0..<n {
            let g = Float(sum / Double(2 * half + 1))
            s[2 * i] *= g; s[2 * i + 1] *= g
            sum += at(i + half + 1) - at(i - half)
        }
    }
}

/// Tags d'un FLAC : remplace le bloc de commentaires, sans toucher au son.
enum FlacTags {
    static func write(_ tags: [(String, String)], cover: (png: Data, side: Int)? = nil, to url: URL) throws {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        let bad = RenameError(message: "Le FLAC produit est inattendu : « \(url.lastPathComponent) ».")
        guard data.count > 8, data.prefix(4) == Data("fLaC".utf8) else { throw bad }
        var blocks: [(type: UInt8, body: Data)] = [], at = 4, last = false
        while !last {
            guard at + 4 <= data.count else { throw bad }
            let h = data[at], size = Int(data[at + 1]) << 16 | Int(data[at + 2]) << 8 | Int(data[at + 3])
            guard at + 4 + size <= data.count else { throw bad }
            last = h & 0x80 != 0
            if h & 0x7F != 4, h & 0x7F != 1 { blocks.append((h & 0x7F, data.subdata(in: at + 4..<at + 4 + size))) }
            at += 4 + size
        }
        func le(_ n: Int) -> Data { withUnsafeBytes(of: UInt32(n).littleEndian) { Data($0) } }
        var c = le(7) + Data("Refrain".utf8) + le(tags.count)
        for (k, v) in tags { let b = Data("\(k)=\(v)".utf8); c += le(b.count) + b }
        guard c.count < 1 << 24 else { throw bad }
        blocks.insert((4, c), at: min(1, blocks.count))
        if let cover {
            // Bloc PICTURE : pochette de face (type 3), en PNG 24 bits.
            func be(_ n: Int) -> Data { withUnsafeBytes(of: UInt32(n).bigEndian) { Data($0) } }
            let mime = Data("image/png".utf8)
            let p = be(3) + be(mime.count) + mime + be(0) + be(cover.side) + be(cover.side) + be(24) + be(0) + be(cover.png.count) + cover.png
            guard p.count < 1 << 24 else { throw bad }
            blocks.insert((6, p), at: min(2, blocks.count))
        }
        var out = Data("fLaC".utf8)
        for (i, b) in blocks.enumerated() {
            out.append(b.type | (i == blocks.count - 1 ? 0x80 : 0))
            out.append(contentsOf: [UInt8(b.body.count >> 16 & 255), UInt8(b.body.count >> 8 & 255), UInt8(b.body.count & 255)])
            out += b.body
        }
        out += data.subdata(in: at..<data.count)
        try out.write(to: url, options: .atomic)
    }
}
