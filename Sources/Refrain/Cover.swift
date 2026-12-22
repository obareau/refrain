import Foundation

/// Pose la pochette et le titre dans un M4A, sans réencoder ni toucher au son.
/// Le M4A écrit par macOS finit par moov › udta › meta › ilst : on ajoute à la
/// toute fin, et on allonge ces quatre boîtes. Rend faux si le fichier est bâti autrement.
enum M4ACover {
    static func write(_ png: Data, title: String, to url: URL) throws -> Bool {
        let f = try FileHandle(forUpdating: url)
        defer { try? f.close() }
        let end = try f.seekToEnd()
        func box(at p: UInt64) throws -> (size: UInt64, type: String)? {
            try f.seek(toOffset: p)
            guard let d = try f.read(upToCount: 16), d.count >= 8 else { return nil }
            let size = d.prefix(4).reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
            let wide = size == 1 && d.count == 16 ? d.suffix(8).reduce(UInt64(0)) { $0 << 8 | UInt64($1) } : size
            return wide >= 8 ? (wide, String(decoding: d[4..<8], as: UTF8.self)) : nil
        }
        // Descendre jusqu'à ilst, chaque boîte devant finir avec le fichier.
        var path: [(at: UInt64, size: UInt64)] = [], p: UInt64 = 0
        for want in ["moov", "udta", "meta", "ilst"] {
            while let b = try box(at: p), b.type != want { p += b.size }
            guard let b = try box(at: p), p + b.size == end else { return false }
            path.append((p, b.size))
            p += want == "meta" ? 12 : 8
        }
        func be(_ n: Int) -> Data { withUnsafeBytes(of: UInt32(n).bigEndian) { Data($0) } }
        // Type 1 : texte UTF-8 ; type 14 : PNG.
        func item(_ name: [UInt8], _ kind: Int, _ value: Data) -> Data {
            let data = be(16 + value.count) + Data("data".utf8) + be(kind) + be(0) + value
            return be(8 + data.count) + Data(name) + data
        }
        let more = item([0xA9] + Array("nam".utf8), 1, Data(title.utf8)) + item(Array("covr".utf8), 14, png)
        try f.seekToEnd()
        try f.write(contentsOf: more)
        for b in path {
            try f.seek(toOffset: b.at)
            try f.write(contentsOf: be(Int(b.size) + more.count))
        }
        return true
    }
}
