import Foundation
import zlib

/// Un zip sans compression (l'audio n'y gagnerait rien), aux noms en UTF-8
/// déclaré : les accents restent lisibles aussi sous Windows.
enum Zip {
    struct TooBig: LocalizedError {
        var errorDescription: String? { "La mixtape dépasse 4 Go, la limite d'un zip. Choisis M4A, ou fais-en deux." }
    }

    /// Met les fichiers, dans cet ordre, dans un dossier `folder` du zip.
    static func write(_ files: [URL], folder: String, to zip: URL, progress: (Double) -> Void, cancelled: () -> Bool) throws {
        let sizes = try files.map { try $0.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0 }
        let total = sizes.reduce(0, +)
        guard total < Int(UInt32.max) - 1_000_000 else { throw TooBig() }
        FileManager.default.createFile(atPath: zip.path, contents: nil)
        let out = try FileHandle(forWritingTo: zip)
        defer { try? out.close() }
        let c = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day, .hour, .minute, .second], from: Date())
        let time = UInt16(c.hour! << 11 | c.minute! << 5 | c.second! / 2), day = UInt16((c.year! - 1980) << 9 | c.month! << 5 | c.day!)
        var directory = Data(), offset = 0, done = 0
        for (file, size) in Swift.zip(files, sizes) {
            let name = Data("\(folder)/\(file.lastPathComponent)".precomposedStringWithCanonicalMapping.utf8)
            // Version 2.0, noms en UTF-8 (bit 11), sans compression. La somme de contrôle vient après lecture.
            func fields(_ crc: UInt32) -> Data {
                le(UInt16(20)) + le(UInt16(0x0800)) + le(UInt16(0)) + le(time) + le(day) + le(crc) + le(UInt32(size)) + le(UInt32(size)) + le(UInt16(name.count)) + le(UInt16(0))
            }
            try out.write(contentsOf: le(UInt32(0x0403_4B50)) + fields(0) + name)
            let source = try FileHandle(forReadingFrom: file)
            defer { try? source.close() }
            var crc = uLong(0), read = 0
            while let block = try source.read(upToCount: 1 << 20), !block.isEmpty {
                if cancelled() { throw Cancelled() }
                crc = block.withUnsafeBytes { crc32(crc, $0.bindMemory(to: Bytef.self).baseAddress, uInt(block.count)) }
                try out.write(contentsOf: block)
                read += block.count; done += block.count
                progress(Double(done) / Double(max(1, total)))
            }
            guard read == size else { throw CocoaError(.fileReadCorruptFile) }
            try out.seek(toOffset: UInt64(offset + 14))
            try out.write(contentsOf: le(UInt32(crc)))
            try out.seekToEnd()
            // Droits 644, pour que Unix et macOS rendent des fichiers lisibles.
            directory += le(UInt32(0x0201_4B50)) + le(UInt16(3 << 8 | 20)) + fields(UInt32(crc)) + le(UInt16(0)) + le(UInt16(0)) + le(UInt16(0))
                + le(UInt32(0o100644 << 16)) + le(UInt32(offset)) + name
            offset += 30 + name.count + size
        }
        try out.write(contentsOf: directory + le(UInt32(0x0605_4B50)) + le(UInt16(0)) + le(UInt16(0)) + le(UInt16(files.count)) + le(UInt16(files.count))
            + le(UInt32(directory.count)) + le(UInt32(offset)) + le(UInt16(0)))
    }

    private static func le<T: FixedWidthInteger>(_ v: T) -> Data { withUnsafeBytes(of: v.littleEndian) { Data($0) } }
}
