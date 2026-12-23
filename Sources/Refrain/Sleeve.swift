import SwiftUI

enum Art {
    /// Le motif tramé d'un titre, encre noire sur papier.
    static func motif(_ ctx: GraphicsContext, _ r: CGRect, seed: String, paper: Color, cell: CGFloat) {
        ctx.fill(Path(r), with: .color(paper))
        var c = ctx
        c.clip(to: Path(r))
        let m = Motif(seed), cols = max(1, Int((r.width / cell).rounded(.up))), rows = max(1, Int((r.height / cell).rounded(.up)))
        var p = Path()
        for y in 0..<rows {
            for x in 0..<cols where m.dot(x, y, of: cols, rows) {
                p.addRect(CGRect(x: r.minX + CGFloat(x) * cell, y: r.minY + CGFloat(y) * cell, width: cell, height: cell))
            }
        }
        c.fill(p, with: .color(Wax.black), style: FillStyle(antialiased: false))
    }
}

/// La pochette d'un morceau, dessinée à partir de son titre. En grand, elle
/// porte le titre ; en petit, dans une liste, seulement son motif.
struct Sleeve: View, Equatable {
    let title: String
    var line = ""
    var lit = false

    var body: some View {
        Canvas { ctx, size in
            let W = size.width, big = W > 60, paper = lit ? Theme.accent : Wax.paper
            Art.motif(ctx, CGRect(origin: .zero, size: size), seed: title, paper: paper, cell: big ? 3 : 2)
            if big {
                let band = CGRect(x: 0, y: W * 0.09, width: W, height: 36)
                ctx.fill(Path(band), with: .color(paper))
                var text = ctx
                text.clip(to: Path(band.insetBy(dx: 7, dy: 0)))
                text.draw(Text(title).font(Theme.mono(11, .bold)).foregroundColor(Wax.black), at: CGPoint(x: 8, y: band.minY + 12), anchor: .leading)
                text.draw(Text(line).font(Theme.mono(9)).foregroundColor(Wax.black.opacity(0.7)), at: CGPoint(x: 8, y: band.minY + 26), anchor: .leading)
                // Le dos de la pochette, à gauche.
                ctx.fill(Path(CGRect(x: 0, y: 0, width: 3, height: size.height)), with: .color(.black.opacity(0.25)))
            }
            ctx.stroke(Path(CGRect(origin: .zero, size: size).insetBy(dx: 0.5, dy: 0.5)), with: .color(.black.opacity(0.4)), lineWidth: 1)
        }
        .accessibilityHidden(true)
    }
}

/// La pochette et son disque, qui dépasse. Quand le morceau est sur la
/// platine, la pochette est vide.
struct SleeveAndRecord: View {
    let track: Track
    let stars: Int
    let onDeck: Bool
    let play: () -> Void
    @Environment(\.accessibilityReduceMotion) private var still
    private let side: CGFloat = 124

    var body: some View {
        Button(action: play) {
            ZStack(alignment: .leading) {
                Record(title: track.name, wave: []).equatable().frame(width: side - 8, height: side - 8)
                    .offset(x: onDeck ? 4 : 44).opacity(onDeck ? 0 : 1)
                Sleeve(title: track.name, line: [clock(track.duration), track.bpm.map { "\($0) BPM" }].compactMap { $0 }.joined(separator: " · "), lit: onDeck)
                    .equatable().frame(width: side, height: side)
                    .overlay(alignment: .bottomLeading) { if stars > 0 { Sticker(count: stars).padding(8) } }
                    .shadow(color: .black.opacity(0.6), radius: 4, x: 3)
            }
            .frame(width: side + 40, height: side, alignment: .leading)
            .contentShape(Rectangle())
            .animation(still ? nil : .easeInOut(duration: 0.35), value: onDeck)
        }
        .buttonStyle(.plain)
        .help(onDeck ? "Ce disque est sur la platine" : "Poser ce disque sur la platine")
        .accessibilityLabel(onDeck ? "Pochette, disque sur la platine" : "Lire \(track.name)")
    }
}

/// La gommette du disquaire : les étoiles du morceau, collées sur sa pochette.
private struct Sticker: View {
    let count: Int
    var body: some View {
        Stars(count: count, cell: 1, gap: 3, color: Theme.accent).equatable()
            .padding(.horizontal, 6).padding(.vertical, 5).background(Wax.black)
    }
}

/// Un bac de disques vu de face : une tranche par morceau, dans l'ordre, aussi
/// large que le morceau est long. Clic pour choisir, double clic pour écouter.
struct RecordBox: View {
    struct Spine: Equatable, Identifiable {
        let id: Int, title: String, duration: Double, missing: Bool
    }
    let spines: [Spine]
    var current: Int? = nil
    var selection: Set<Int> = []
    /// Pendant un export : part déjà faite (0…1).
    var done: Double? = nil
    var pick: (Int) -> Void = { _ in }
    var open: (Int) -> Void = { _ in }
    @Local private var hover: Int? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            GeometryReader { g in
                let widths = DeckMath.spines(spines.map(\.duration), width: g.size.width - 12)
                ZStack(alignment: .bottom) {
                    Rectangle().fill(.black)
                    HStack(alignment: .bottom, spacing: 0) {
                        ForEach(Array(zip(spines.indices, spines)), id: \.0) { i, s in
                            let up = selection.contains(s.id) || hover == i || current == s.id
                            SpineView(spine: s, lit: done.map { Double(i) < $0 * Double(spines.count) } ?? (current == s.id), width: widths[i]).equatable()
                                .frame(width: widths[i], height: g.size.height - 16)
                                .offset(y: up ? 0 : 7)
                                .contentShape(Rectangle())
                                .onHover { hover = $0 ? i : hover == i ? nil : hover }
                                .gesture(TapGesture(count: 2).onEnded { open(s.id) })
                                .simultaneousGesture(TapGesture().onEnded { pick(s.id) })
                                .accessibilityElement().accessibilityLabel("\(i + 1), \(s.title)").accessibilityAddTraits(.isButton)
                                .accessibilityAction { open(s.id) }
                        }
                    }
                    .padding(.horizontal, 6).padding(.bottom, 6)
                    // Le devant du bac.
                    Rectangle().fill(Color(hex: 0x2A2624)).frame(height: 13)
                        .overlay(alignment: .top) { Rectangle().fill(.white.opacity(0.18)).frame(height: 1) }
                        .overlay(Capsule().fill(.black).frame(width: 34, height: 4)).allowsHitTesting(false)
                }
                .clipped()
                .animation(.easeOut(duration: 0.12), value: hover)
            }
            .overlay(Rectangle().strokeBorder(Color(hex: 0x4A3F37), lineWidth: 1))
            .frame(height: 126)
            if done == nil {
                Text(hover.flatMap { spines.indices.contains($0) ? "\($0 + 1). \(spines[$0].title) · \(clock(spines[$0].duration))" : nil } ?? " ")
                    .font(Theme.mono(10)).foregroundColor(Theme.muted).lineLimit(1)
            }
        }
    }

    private struct SpineView: View, Equatable {
        let spine: Spine
        let lit: Bool
        let width: Double

        var body: some View {
            Canvas { ctx, size in
                let r = CGRect(x: 0.5, y: 0, width: max(1, size.width - 1), height: size.height)
                if spine.missing {
                    ctx.stroke(Path(r.insetBy(dx: 1, dy: 1)), with: .color(Theme.muted), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    return
                }
                let paper = lit ? Theme.accent : Wax.paper, art = 20.0
                ctx.fill(Path(r), with: .color(paper))
                Art.motif(ctx, CGRect(x: r.minX, y: 0, width: r.width, height: art), seed: spine.title, paper: paper, cell: 2)
                ctx.fill(Path(CGRect(x: r.maxX - 1, y: 0, width: 1, height: size.height)), with: .color(.black.opacity(0.3)))
                guard size.width >= 11 else { return }
                var text = ctx
                text.clip(to: Path(CGRect(x: 0, y: art + 2, width: size.width, height: size.height - art - 12)))
                text.translateBy(x: size.width / 2, y: art + 5)
                text.rotate(by: .degrees(90))
                text.draw(Text(spine.title).font(Theme.mono(min(10, size.width - 3), .bold)).foregroundColor(Wax.black), at: .zero, anchor: .leading)
            }
        }
    }
}

/// Devant le nom d'un dossier : un petit bac, plus ou moins plein.
struct CrateIcon: View, Equatable {
    let count: Int
    let set: Bool
    var body: some View {
        Canvas { ctx, size in
            let W = size.width, H = size.height, n = count == 0 ? 0 : min(6, 1 + Int(log2(Double(count))))
            for k in 0..<n {
                ctx.fill(Path(CGRect(x: 2.5 + Double(k) * 2.8, y: k % 3 == 1 ? 1 : 2.5, width: 1.8, height: H - 5)), with: .color(set ? Theme.accent : Wax.paper))
            }
            ctx.fill(Path(CGRect(x: 0, y: H - 7, width: W, height: 7)), with: .color(Color(hex: 0x4A3F37)))
            ctx.fill(Path(CGRect(x: W / 2 - 3, y: H - 4.5, width: 6, height: 1.5)), with: .color(.black))
        }
        .frame(width: 21, height: 15).accessibilityHidden(true)
    }
}
