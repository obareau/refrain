import Foundation

/// Tags courts tirés du style Suno. Le texte brut contient surtout des réglages
/// de son (« tape saturation ») : on n'en garde que genre, voix et tempo.
enum Tags {
    static let groups: [(name: String, tags: [String])] = [
        ("Genre", genres.map(\.0)), ("Voix", voices.map(\.0)), ("Tempo", tempos.map(\.0)),
    ]

    // (tag, expression cherchée dans le style normalisé : minuscules, sans tirets)
    private static let genres: [(String, String)] = [
        ("Powernoise", "power ?noise|rhythmic noise"), ("Power electronics", "power electronics"),
        ("EBM", "ebm|electronic body music"), ("Aggrotech", "aggrotech"), ("Dark electro", "dark electro"), ("Electro", "(?<!dark )electro"),
        ("IDM", "idm"), ("Breakcore", "breakcore"), ("Hardcore", "hardcore|gabber"),
        ("Techno", "\\w*techno|tekno|darktek|hardtek"), ("Trance", "\\w*trance"), ("House", "house"),
        ("Drum & bass", "drum ?(and|&|n) ?bass|dnb|jungle"), ("Dubstep", "dubstep"), ("Dub", "dub"),
        ("Industriel", "industrial|industriel(le)?"), ("Dark ambient", "dark ambient"), ("Ambient", "(?<!dark )ambient"),
        ("Darkwave", "dark ?wave"), ("Coldwave", "cold ?wave"), ("Synthwave", "synth ?wave"),
        ("Synth-pop", "synth ?pop|electro ?pop"), ("Post-punk", "post ?punk"), ("Gothique", "goth|gothic"),
        ("Punk", "(?<!post )punk"), ("Metal", "metal"), ("Rock", "(?<!gothic )rock"), ("Disco", "disco"), ("Funk", "funk"),
        ("Trip-hop", "trip ?hop"), ("Hip-hop", "hip ?hop|rap|trap"), ("Jazz", "jazz|bossa( nova)?"), ("Blues", "blues"),
        ("Lounge", "lounge|downtempo|chill ?out"), ("Chanson", "chanson"), ("Latin", "latin"),
        ("Folk", "folk"), ("Oud", "oud"), ("Orchestral", "orchestral|orchestra|symphonic"),
        ("Glitch", "glitch"), ("Noise", "(?<!power )(?<!rhythmic )noise"), ("Expérimental", "experimental|avant ?garde"),
        ("Minimal", "minimal|(ultra )?minimalist(ic)?"),
    ]
    private static let voices: [(String, String)] = [
        ("Voix féminine", "(female|woman|feminine|girl)( \\w+){0,3} (vocals?|voices?|singer)|female"),
        ("Voix masculine", "(male|man|masculine)( \\w+){0,3} (vocals?|voices?|singer)|male"),
        ("Chuchoté", "whisper(ed|s|ing)?"), ("Parlé", "spoken|speech"), ("Vocodeur", "vocoder|vocoded"),
        ("Instrumental", "instrumental|no vocals?"),
    ]
    private static let tempos: [(String, Range<Int>)] = [
        ("Moins de 90 BPM", 0..<90), ("90–119 BPM", 90..<120), ("120–139 BPM", 120..<140), ("140 BPM et plus", 140..<1000),
    ]
    /// Tournures de production qui feraient croire à un genre.
    private static let noise = rx("glitch edits|micro glitch(es)?|industrial noise( layers)?|modular noise bursts"
        + "|(static|mainframe|white|pink|vinyl|tape) noise|noise (rhythm|bursts|layers|gate|floor|sweeps?)|minimal(istic)? instrumentation")
    private static let bpm = try! NSRegularExpression(pattern: "\\b(\\d{2,3}) ?bpm\\b")
    private static let rules = (genres + voices).map { ($0.0, rx($0.1)) }

    private static func rx(_ p: String) -> NSRegularExpression { try! NSRegularExpression(pattern: "\\b(?:\(p))\\b") }

    static func read(_ style: String) -> (tags: [String], bpm: Int?) {
        var s = style.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .replacingOccurrences(of: "\u{2060}", with: "")
        for dash in ["-", "‑", "–", "_"] { s = s.replacingOccurrences(of: dash, with: " ") }
        func all(_ s: String) -> NSRange { NSRange(s.startIndex..., in: s) }
        var tempo: Int?
        if let m = bpm.firstMatch(in: s, range: all(s)), let r = Range(m.range(at: 1), in: s) { tempo = Int(s[r]) }
        s = noise.stringByReplacingMatches(in: s, range: all(s), withTemplate: ",")
        var tags = rules.filter { $0.1.firstMatch(in: s, range: all(s)) != nil }.map(\.0)
        if let t = tempo, let band = tempos.first(where: { $0.1.contains(t) }) { tags.append(band.0) }
        return (tags, tempo)
    }

    /// Pour une ligne de liste : les tags de tempo laissent place au BPM exact.
    static func summary(_ t: Track) -> String {
        let bands = Set(tempos.map(\.0))
        return (t.tags.filter { !bands.contains($0) } + (t.bpm.map { ["\($0) BPM"] } ?? [])).joined(separator: " · ")
    }
}
