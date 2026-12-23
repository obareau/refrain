import SwiftUI

/// Les notes, de 1 à 5 étoiles, dans un fichier à part : les morceaux ne sont pas modifiés.
extension Library {
    /// L'identifiant Suno suit le morceau partout, même renommé dans le Finder. À défaut, son chemin.
    static func ratingKey(_ t: Track) -> String { t.suno.isEmpty ? t.audio.path : t.suno }

    func stars(_ t: Track) -> Int { ratings[Library.ratingKey(t)] ?? 0 }

    func rate(_ ids: Set<Int>, _ n: Int) {
        var all = ratings
        for t in tracks where ids.contains(t.id) { all[Library.ratingKey(t)] = (1...5).contains(n) ? n : nil }
        if all != ratings { ratings = all }
    }

    /// Ce que visent les raccourcis : la sélection, sinon le morceau sur la platine.
    var ratable: Set<Int> { selection.isEmpty ? Set([currentID].compactMap { $0 }) : selection.filter { track($0) != nil } }

    /// La note commune à plusieurs morceaux, ou 0 s'ils diffèrent.
    func commonStars(_ ids: Set<Int>) -> Int {
        let all = Set(tracks.filter { ids.contains($0.id) }.map(stars))
        return all.count == 1 ? all.first! : 0
    }
}

enum Star {
    private static let shape = ["....#....", "....#....", "...###...", "#########", ".#######.", "..#####..", "..#####..", ".###.###.", ".#.....#."]
    static let cells = 9

    static func path(at p: CGPoint, cell: CGFloat) -> Path {
        var out = Path()
        for (y, row) in shape.enumerated() {
            for (x, c) in row.enumerated() where c == "#" {
                out.addRect(CGRect(x: p.x + CGFloat(x) * cell, y: p.y + CGFloat(y) * cell, width: cell, height: cell))
            }
        }
        return out
    }
}

/// Une rangée d'étoiles, en pixels comme les pochettes.
struct Stars: View, Equatable {
    let count: Int
    var cell: CGFloat = 1
    var gap: CGFloat = 2
    var color = Theme.accent
    var empty: Color? = nil      // nil : seules les étoiles gagnées se voient

    var step: CGFloat { CGFloat(Star.cells) * cell + gap }
    var body: some View {
        let shown = empty == nil ? count : 5
        Canvas { ctx, _ in
            for i in 0..<shown {
                ctx.fill(Star.path(at: CGPoint(x: CGFloat(i) * step, y: 0), cell: cell), with: .color(i < count ? color : empty ?? .clear), style: FillStyle(antialiased: false))
            }
        }
        .frame(width: max(0, CGFloat(shown) * step - gap), height: CGFloat(Star.cells) * cell)
        .accessibilityLabel("\(count) étoile\(count > 1 ? "s" : "") sur 5").accessibilityHidden(count == 0)
    }
}

/// Les mêmes, à régler : clic ou glissé. Cliquer la note en place l'efface.
struct StarPicker: View {
    let value: Int
    var cell: CGFloat = 2
    var gap: CGFloat = 5
    let label: String
    let set: (Int) -> Void
    @Local private var hover: Int? = nil
    @Local private var drag: Int? = nil

    var body: some View {
        let row = Stars(count: drag ?? hover ?? value, cell: cell, gap: gap, color: drag == nil && hover != nil && hover != value ? Theme.accent.opacity(0.7) : Theme.accent,
                        empty: Theme.ink.opacity(0.2))
        row.padding(.vertical, 5).contentShape(Rectangle())
            .onContinuousHover { phase in
                if case .active(let p) = phase { hover = min(5, max(1, at(p.x, row.step))) } else { hover = nil }
            }
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { drag = at($0.location.x, row.step) }
                .onEnded { g in
                    let n = at(g.location.x, row.step), still = abs(g.translation.width) < 3
                    drag = nil
                    hover = nil
                    set(still && n == value ? 0 : n)
                })
            .accessibilityElement().accessibilityLabel(label).accessibilityValue(value == 0 ? "aucune" : "\(value) sur 5")
            .accessibilityAdjustableAction { set(min(5, max(0, value + ($0 == .increment ? 1 : -1)))) }
    }

    private func at(_ x: CGFloat, _ step: CGFloat) -> Int { x < 0 ? 0 : min(5, Int((x + gap / 2) / step) + 1) }
}

/// Le choix d'une note dans un menu.
struct RatingMenu: View {
    @ObservedObject var lib: Library
    let ids: Set<Int>
    var keys = false
    var body: some View {
        Menu("Note") {
            ForEach([5, 4, 3, 2, 1, 0], id: \.self) { n in
                let b = Button(n == 0 ? "Sans note" : String(repeating: "★", count: n)) { lib.rate(ids, n) }
                if keys { b.keyboardShortcut(KeyEquivalent(Character("\(n)")), modifiers: .command) } else { b }
            }
        }
        .disabled(ids.isEmpty)
    }
}
