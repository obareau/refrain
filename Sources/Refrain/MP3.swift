import CLame
import Foundation

/// Encode en MP3 320 kbit/s avec LAME : macOS sait lire ce format, pas l'écrire.
final class MP3Encoder {
    private let lame: OpaquePointer
    private let file: FileHandle
    private var out = [UInt8](repeating: 0, count: 65536)

    init(_ url: URL) throws {
        guard FileManager.default.createFile(atPath: url.path, contents: nil), let l = lame_init() else { throw MP3Encoder.failure(-1) }
        lame = l
        do { file = try FileHandle(forUpdating: url) } catch { lame_close(l); throw error }
        lame_set_in_samplerate(l, Int32(Decoder.rate))
        lame_set_out_samplerate(l, Int32(Decoder.rate))
        lame_set_num_channels(l, 2)
        lame_set_mode(l, JOINT_STEREO)
        lame_set_VBR(l, vbr_off)
        lame_set_brate(l, 320)
        lame_set_quality(l, 2)
        lame_set_write_id3tag_automatic(l, 0)      // posés à la fin par ID3
        lame_set_bWriteVbrTag(l, 1)                // durée exacte, sans blanc ajouté
        let r = lame_init_params(l)
        if r < 0 { throw MP3Encoder.failure(r) }
    }

    deinit { lame_close(lame); try? file.close() }

    private static func failure(_ code: Int32) -> RenameError { RenameError(message: "L'encodage MP3 a échoué (erreur \(code)).") }

    private func put(_ n: Int32) throws {
        if n < 0 { throw MP3Encoder.failure(n) }
        if n > 0 { try file.write(contentsOf: Data(out[0..<Int(n)])) }
    }

    func write(_ s: UnsafeBufferPointer<Float>) throws {
        var at = 0
        while at < s.count {
            let n = min(s.count - at, 32768)       // LAME demande 1,25 octet par échantillon + 7200
            try put(lame_encode_buffer_interleaved_ieee_float(lame, s.baseAddress! + at, Int32(n / 2), &out, Int32(out.count)))
            at += n
        }
    }

    /// Vide l'encodeur, puis remplit la première trame, laissée libre pour la durée exacte.
    func finish() throws {
        try put(lame_encode_flush(lame, &out, Int32(out.count)))
        let n = lame_get_lametag_frame(lame, &out, out.count)
        if n > 0, n <= out.count {
            try file.seek(toOffset: 0)
            try file.write(contentsOf: Data(out[0..<n]))
        }
        try file.close()
    }
}

/// Titre, genre et pochette d'un MP3 : une étiquette ID3v2.3, la plus largement lue, en tête du fichier.
enum ID3 {
    static func write(title: String, genre: String, cover png: Data, to url: URL) throws {
        func be(_ n: Int) -> Data { withUnsafeBytes(of: UInt32(n).bigEndian) { Data($0) } }
        func frame(_ id: String, _ body: Data) -> Data { Data(id.utf8) + be(body.count) + Data([0, 0]) + body }
        // Encodage 1 : UTF-16 avec sa marque d'ordre.
        func text(_ s: String) -> Data { Data([1, 0xFF, 0xFE]) + s.utf16.reduce(into: Data()) { $0 += [UInt8($1 & 255), UInt8($1 >> 8)] } }
        let frames = frame("TIT2", text(title)) + frame("TCON", text(genre))
            + frame("APIC", Data([0]) + Data("image/png".utf8) + Data([0, 3, 0]) + png)
        // La taille de l'étiquette n'utilise que 7 bits par octet.
        let size = Data([21, 14, 7, 0].map { UInt8(frames.count >> $0 & 127) })
        let tmp = url.appendingPathExtension("tmp")
        guard FileManager.default.createFile(atPath: tmp.path, contents: Data("ID3".utf8) + Data([3, 0, 0]) + size + frames) else {
            throw RenameError(message: "Impossible d'écrire le MP3. Le disque est peut-être plein.")
        }
        let from = try FileHandle(forReadingFrom: url), to = try FileHandle(forUpdating: tmp)
        defer { try? from.close(); try? to.close() }
        try to.seekToEnd()
        while let d = try from.read(upToCount: 1 << 20), !d.isEmpty { try to.write(contentsOf: d) }
        _ = try FileManager.default.replaceItemAt(url, withItemAt: tmp)
    }
}
