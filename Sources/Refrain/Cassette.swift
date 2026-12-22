import SwiftUI

/// La mixtape qu'on enregistre : étiquette tramée tirée de son nom. La bande
/// passe d'un moyeu à l'autre à mesure que l'export avance.
struct Cassette: View {
    let title: String
    let line: String
    let seed: String
    var star = false
    var progress = 0.0       // 0…1
    var angle = 0.0          // degrés

    var body: some View {
        GeometryReader { g in
            let W = g.size.width, H = g.size.height, r = H * 0.105
            let y = H * 0.575, xs = [W * 0.32, W * 0.68]
            ZStack {
                CassetteShell(title: title, line: line, seed: seed, star: star).equatable()
                // Fenêtre : la bande passe d'un moyeu à l'autre.
                Canvas { ctx, _ in
                    let win = Path(roundedRect: CGRect(x: W * 0.21, y: y - H * 0.135, width: W * 0.58, height: H * 0.27), cornerRadius: H * 0.135)
                    ctx.fill(win, with: .color(Theme.bg))
                    ctx.clip(to: win)
                    for (x, f) in zip(xs, [1 - progress, progress]) {
                        let p = r * 1.15 + (H * 0.30 - r * 1.15) * max(0, min(1, f)).squareRoot()
                        ctx.fill(Path(ellipseIn: CGRect(x: x - p, y: y - p, width: 2 * p, height: 2 * p)), with: .color(Color(hex: 0x4A3226)))
                    }
                }
                ForEach(0..<2, id: \.self) { i in
                    Hub().equatable().frame(width: 2 * r, height: 2 * r).rotationEffect(.degrees(-angle)).position(x: xs[i], y: y)
                }
            }
        }
        .aspectRatio(1.58, contentMode: .fit)
    }

    static let coverSide = 1512
    /// L'image de la cassette enregistrée, telle qu'à l'écran, en grand.
    /// Carrée pour la pochette du fichier audio, que les lecteurs recadrent.
    static func png(title: String, line: String, square: Bool = false) throws -> Data {
        func draw() -> Data? {
            MainActor.assumeIsolated {
                let r = ImageRenderer(content: Cassette(title: title, line: line, seed: title, star: true, progress: 1)
                    .frame(width: 224, height: 224 / 1.58).padding(14).frame(height: square ? 252 : nil).background(Theme.bg))
                r.scale = square ? CGFloat(coverSide) / 252 : 8
                return r.cgImage.flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
            }
        }
        // SwiftUI ne dessine que sur le fil principal ; l'export tourne à côté.
        guard let d = Thread.isMainThread ? draw() : DispatchQueue.main.sync(execute: draw) else { throw CocoaError(.fileWriteUnknown) }
        return d
    }

    private struct Hub: View, Equatable {
        var body: some View {
            Canvas { ctx, size in
                let R = size.width / 2
                var p = Path(ellipseIn: CGRect(x: 0, y: 0, width: 2 * R, height: 2 * R))
                p.addPath(Path(ellipseIn: CGRect(x: R * 0.35, y: R * 0.35, width: R * 1.3, height: R * 1.3)))
                ctx.fill(p, with: .color(Theme.ink), style: FillStyle(eoFill: true))
                for k in 0..<6 {
                    let a = Double(k) * .pi / 3
                    var t = Path()
                    t.move(to: CGPoint(x: R + cos(a) * R * 0.75, y: R + sin(a) * R * 0.75))
                    t.addLine(to: CGPoint(x: R + cos(a) * R * 0.36, y: R + sin(a) * R * 0.36))
                    ctx.stroke(t, with: .color(Theme.ink), lineWidth: max(1.5, R * 0.18))
                }
            }
        }
    }
}

/// Coque et étiquette, redessinées seulement si le nom change.
private struct CassetteShell: View, Equatable {
    let title: String
    let line: String
    let seed: String
    let star: Bool

    var body: some View {
        Canvas { ctx, size in
            let W = size.width, H = size.height, cream = Color(hex: 0xE8E4DC)
            let shell = Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: H * 0.055)
            ctx.fill(shell, with: .color(Color(hex: 0x262422)))
            ctx.stroke(shell, with: .color(.white.opacity(0.2)), lineWidth: 1)
            let label = CGRect(x: W * 0.06, y: H * 0.07, width: W * 0.88, height: H * 0.69)
            Art.motif(ctx, label, seed: seed, paper: star ? Theme.accent : cream, cell: 3)
            let head = CGRect(x: label.minX, y: label.minY, width: label.width, height: H * 0.27)
            ctx.fill(Path(head), with: .color(cream))
            var text = ctx
            text.clip(to: Path(head.insetBy(dx: 5, dy: 0)))
            // Un nom long s'écrit plus petit, plutôt que d'être coupé.
            let fit = min(H * 0.095, max(H * 0.04, (head.width - 14) / (0.66 * CGFloat(max(1, title.count)))))
            text.draw(Text(title).font(Theme.mono(fit, .bold)).foregroundColor(Theme.bg),
                      at: CGPoint(x: head.minX + 7, y: head.minY + H * 0.085), anchor: .leading)
            text.draw(Text(line).font(Theme.mono(H * 0.07)).foregroundColor(Theme.bg.opacity(0.7)),
                      at: CGPoint(x: head.minX + 7, y: head.minY + H * 0.195), anchor: .leading)
            // Bas de coque et vis.
            var foot = Path()
            foot.move(to: CGPoint(x: W * 0.24, y: H)); foot.addLine(to: CGPoint(x: W * 0.28, y: H * 0.82))
            foot.addLine(to: CGPoint(x: W * 0.72, y: H * 0.82)); foot.addLine(to: CGPoint(x: W * 0.76, y: H))
            ctx.stroke(foot, with: .color(.white.opacity(0.22)), lineWidth: 1)
            for x in [0.36, 0.64] {
                ctx.fill(Path(ellipseIn: CGRect(x: W * x - 3, y: H * 0.90 - 3, width: 6, height: 6)), with: .color(Theme.bg))
            }
            for x in [0.03, 0.97] {
                for y in [0.05, 0.95] {
                    ctx.fill(Path(ellipseIn: CGRect(x: W * x - 1.5, y: H * y - 1.5, width: 3, height: 3)), with: .color(.white.opacity(0.35)))
                }
            }
        }
    }
}
