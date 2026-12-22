import SwiftUI

enum Wax {
    static let paper = Color(hex: 0xE8E4DC), black = Color(hex: 0x0B0A09), wood = Color(hex: 0x1A1817)
    static let metal = LinearGradient(colors: [Color(white: 0.55), Color(white: 0.92), Color(white: 0.5)], startPoint: .leading, endPoint: .trailing)
}

// MARK: - La platine

struct Turntable: View {
    @EnvironmentObject var lib: Library
    @ObservedObject var player: Player

    var body: some View {
        HStack(spacing: 16) {
            Platter(title: lib.current?.name, wave: player.groove?.wave ?? [], player: player,
                    load: { lib.toggle() }).frame(width: 190, height: 164)
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 14) {
                    keys
                    VStack(alignment: .leading, spacing: 5) {
                        Text(player.error ?? lib.current?.name ?? "Pose un disque").font(Theme.mono(15, .bold))
                            .foregroundColor(player.error == nil ? Theme.ink : Theme.accent).lineLimit(1).help(lib.current?.name ?? "")
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(clock(player.time)).font(Theme.mono(26, .bold))
                                .foregroundColor(player.playing ? Theme.accent : lib.currentID == nil ? Theme.line : Theme.ink)
                            Text("/ \(clock(player.duration))").font(Theme.mono(12)).foregroundColor(Theme.muted)
                        }
                        .fixedSize()
                    }
                    Spacer(minLength: 0)
                }
                GrooveStrip(player: player, enabled: lib.currentID != nil).frame(height: 52)
            }
            VStack(spacing: 12) {
                Needles(player: player)
                Fader(value: $player.volume)
            }
            .frame(width: 292)
        }
        .padding(.leading, 10).padding(.trailing, 16).padding(.vertical, 10)
        .background(Color(hex: 0x100F0E))
    }

    private var keys: some View {
        HStack(spacing: 7) {
            key("backward.fill", "Précédent (⌘←)", 46) { lib.step(-1) }.disabled(lib.currentID == nil)
            key(player.playing ? "pause.fill" : "play.fill", player.playing ? "Pause (espace)" : "Lecture (espace)", 62, lit: player.playing) { lib.toggle() }
                .disabled(lib.tracks.isEmpty)
            key("forward.fill", "Suivant (⌘→)", 46) { lib.step(1) }.disabled(lib.currentID == nil)
        }
    }

    private func key(_ symbol: String, _ help: String, _ w: CGFloat, lit: Bool = false, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.system(size: 16, weight: .bold)).frame(width: w, height: 50) }
            .buttonStyle(DeckKey(lit: lit)).help(help).accessibilityLabel(help)
    }
}

/// Le disque du morceau et son bras. On pose l'aiguille où on veut ; la ramener
/// hors du disque met en pause, cliquer l'étiquette aussi.
private struct Platter: View {
    let title: String?
    let wave: [Float]
    @ObservedObject var player: Player
    let load: () -> Void
    @Local private var drag: Double? = nil

    var body: some View {
        GeometryReader { g in
            let R = g.size.height / 2 - 6
            let c = CGPoint(x: R + 8, y: g.size.height / 2)
            ZStack {
                RoundedRectangle(cornerRadius: 6).fill(Wax.wood)
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.white.opacity(0.1), lineWidth: 1))
                Mat().equatable().frame(width: 2 * R, height: 2 * R).position(c)
                if let title {
                    Spinner(spinning: player.playing) {
                        Record(title: title, wave: wave).equatable().drawingGroup()
                    }
                    .frame(width: 2 * R, height: 2 * R).position(c)
                    Sheen().equatable().frame(width: 2 * R, height: 2 * R).position(c).allowsHitTesting(false)
                }
                // Le voyant de la platine.
                Circle().fill(player.playing ? Theme.accent : Theme.line).frame(width: 6, height: 6)
                    .shadow(color: player.playing ? Theme.accent : .clear, radius: 4)
                    .position(x: g.size.width - 12, y: g.size.height - 12)
                Arm(R: R, r: drag.map(DeckMath.radius) ?? (title == nil ? 1.16 : DeckMath.radius(player.part(player.time)))).equatable()
                    .animation(.easeInOut(duration: drag == nil ? 0.4 : 0.05), value: drag == nil)
                .position(x: c.x + DeckMath.pivot.x * R, y: c.y + DeckMath.pivot.y * R).allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { v in
                    guard title != nil, from(v.startLocation, c, R) >= DeckMath.label else { return }
                    drag = min(1, max(-0.35, DeckMath.place(from(v.location, c, R))))
                }
                .onEnded { v in
                    drag = nil
                    let start = from(v.startLocation, c, R)
                    guard title != nil, start >= DeckMath.label else { if start <= 1 { load() }; return }
                    let x = DeckMath.place(from(v.location, c, R))
                    if x < 0 { if player.playing, start <= 1 { player.toggle() } } else {
                        player.seek(min(x, 0.999) * player.duration)
                        if !player.playing { player.toggle() }
                    }
                })
        }
        .help(title == nil ? "Clique pour lancer un morceau" : "Pose l'aiguille où tu veux. Sortir l'aiguille du disque met en pause.")
        .accessibilityElement().accessibilityLabel(title.map { "Platine : \($0)" } ?? "Platine vide")
        .accessibilityAction { load() }
    }

    private func from(_ p: CGPoint, _ c: CGPoint, _ R: CGFloat) -> Double { hypot(p.x - c.x, p.y - c.y) / R }
}

/// Rend son contenu à chaque image pendant la lecture, avec la position exacte.
struct Ticking<Content: View>: View {
    @ObservedObject var player: Player
    @ViewBuilder let content: (Double) -> Content
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !player.playing)) { _ in
            content(player.playing ? player.now : player.time)
        }
    }
}

/// Fait tourner son contenu à 45 tours, sans le redessiner. À l'arrêt, le
/// disque finit son tour et se remet droit.
private struct Spinner<Content: View>: View {
    let spinning: Bool
    @ViewBuilder let content: Content
    @Local private var since: Date? = nil
    @Local private var rest = 0.0
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 40, paused: since == nil)) { t in
            content.rotationEffect(.degrees(rest + (since.map { max(0, t.date.timeIntervalSince($0)) * 270 } ?? 0)))
        }
        .onAppear { if spinning && !still { since = Date() } }
        .onChange(of: spinning) { on in
            if on { if !still { since = Date() } } else if let s = since {
                rest = (rest + Date().timeIntervalSince(s) * 270).truncatingRemainder(dividingBy: 360)
                since = nil
                withAnimation(.easeOut(duration: 0.9)) { rest = 360 }
            }
        }
    }
}

private struct Mat: View, Equatable {
    var body: some View {
        Canvas { ctx, size in
            let R = size.width / 2
            ctx.fill(Path(ellipseIn: CGRect(origin: .zero, size: size).insetBy(dx: -3, dy: -3)), with: .color(Color(white: 0.30)))
            ctx.fill(Path(ellipseIn: CGRect(origin: .zero, size: size)), with: .color(Color(white: 0.09)))
            for k in 1..<8 {
                let r = R * Double(k) / 8
                ctx.stroke(Path(ellipseIn: CGRect(x: R - r, y: R - r, width: 2 * r, height: 2 * r)), with: .color(.white.opacity(0.06)), lineWidth: 1)
            }
            ctx.fill(Path(ellipseIn: CGRect(x: R - 3, y: R - 3, width: 6, height: 6)), with: .color(Color(white: 0.75)))
        }
    }
}

/// Un 45 tours : une seule spirale, qui tremble comme le vrai son du morceau.
struct Record: View, Equatable {
    let title: String
    let wave: [Float]

    var body: some View {
        Canvas { ctx, size in
            let R = size.width / 2, c = CGPoint(x: R, y: R)
            func disc(_ r: Double) -> Path { Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)) }
            ctx.fill(disc(R), with: .color(Wax.black))
            ctx.stroke(disc(R - 0.5), with: .color(.white.opacity(0.18)), lineWidth: 1)
            let out = R * DeckMath.edge, inn = R * DeckMath.inner
            let turns = max(4, ((out - inn) / 2.6).rounded()), pitch = (out - inn) / turns, steps = Int(turns * 420)
            var p = Path()
            for k in 0...steps {
                let f = Double(k) / Double(steps)
                let v = wave.isEmpty ? 0 : pow(Double(wave[min(wave.count - 1, Int(f * Double(wave.count)))]), 1.3)
                let q = out - (out - inn) * f + (k % 2 == 0 ? 1 : -1) * v * pitch * 0.6, a = Double(k) / 420 * 2 * .pi
                let at = CGPoint(x: c.x + q * cos(a), y: c.y + q * sin(a))
                if k == 0 { p.move(to: at) } else { p.addLine(to: at) }
            }
            ctx.stroke(p, with: .color(Wax.paper.opacity(wave.isEmpty ? 0.22 : 0.62)), style: StrokeStyle(lineWidth: 0.6, lineJoin: .round))
            // L'étiquette.
            let l = R * DeckMath.label, box = CGRect(x: c.x - l, y: c.y - l, width: 2 * l, height: 2 * l)
            var art = ctx
            art.clip(to: disc(l))
            Art.motif(art, box, seed: title, paper: Theme.accent, cell: max(1.5, l / 18))
            ctx.fill(disc(l * 0.36), with: .color(Theme.accent))
            ctx.fill(disc(l * 0.15), with: .color(Wax.black))
            ctx.stroke(disc(l), with: .color(Wax.black), lineWidth: 1)
        }
        .accessibilityHidden(true)
    }
}

/// Le reflet ne tourne pas : c'est la lumière de la pièce.
private struct Sheen: View, Equatable {
    var body: some View {
        let l = Color.white
        Circle().fill(AngularGradient(stops: [
            .init(color: l.opacity(0), location: 0.03), .init(color: l.opacity(0.17), location: 0.115), .init(color: l.opacity(0), location: 0.20),
            .init(color: l.opacity(0), location: 0.53), .init(color: l.opacity(0.13), location: 0.615), .init(color: l.opacity(0), location: 0.70),
        ], center: .center))
        .mask { GeometryReader { g in Circle().strokeBorder(.white, lineWidth: g.size.width / 2 * (1 - DeckMath.label)) } }
    }
}

private struct Arm: View, Equatable {
    let R: CGFloat
    let r: Double

    var body: some View {
        let L = R * DeckMath.arm
        ZStack {
            Circle().fill(Color(white: 0.16)).overlay(Circle().strokeBorder(Color(white: 0.36), lineWidth: 1.5)).frame(width: R * 0.30, height: R * 0.30)
            ZStack {
                RoundedRectangle(cornerRadius: 2).fill(Color(white: 0.30)).frame(width: R * 0.12, height: R * 0.15).offset(y: -R * 0.15)
                Capsule().fill(Wax.metal).frame(width: max(2.5, R * 0.03), height: L + R * 0.14).offset(y: (L - R * 0.14) / 2)
                RoundedRectangle(cornerRadius: 2).fill(Theme.accent).frame(width: R * 0.085, height: R * 0.17).offset(y: L - R * 0.07)
            }
            .rotationEffect(.radians(DeckMath.armAngle(r)))
            .shadow(color: .black.opacity(0.5), radius: 1.5, x: 1, y: 2)
            Circle().fill(Wax.metal).frame(width: R * 0.11, height: R * 0.11)
        }
        .frame(width: 1, height: 1)
    }
}

// MARK: - Le sillon déroulé : on clique ou on glisse pour se déplacer

private struct GrooveStrip: View {
    @ObservedObject var player: Player
    let enabled: Bool
    @Local private var drag: Double? = nil
    @Local private var hover: Double? = nil

    var body: some View {
        GeometryReader { g in
            let w = g.size.width, wave = player.groove?.wave ?? []
            ZStack(alignment: .leading) {
                Bars(wave: wave, color: Wax.paper.opacity(0.42)).equatable()
                let x = w * (drag ?? player.part(player.time))
                Bars(wave: wave, color: Theme.accent).equatable()
                    .mask(alignment: .leading) { Rectangle().frame(width: max(0, x)) }
                if enabled { Rectangle().fill(Theme.accent).frame(width: 2).offset(x: min(w - 2, max(0, x - 1))) }
                if enabled, let at = drag ?? hover {
                    Text(clock(at * player.duration)).font(Theme.mono(10, .bold)).foregroundColor(Theme.bg)
                        .padding(.horizontal, 5).padding(.vertical, 2).background(Wax.paper)
                        .offset(x: min(w - 40, max(2, w * at + 5)), y: -g.size.height / 2 + 9).allowsHitTesting(false)
                }
                if enabled, wave.isEmpty, player.error == nil {
                    Text("lecture du sillon…").font(Theme.mono(10)).foregroundColor(Theme.muted).padding(.leading, 8).allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { p in
                if case .active(let q) = p { hover = min(1, max(0, q.x / w)) } else { hover = nil }
            }
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { drag = min(1, max(0, $0.location.x / w)) }
                .onEnded { _ in if let d = drag { player.seek(d * player.duration) }; drag = nil })
        }
        .background(Color(hex: 0x191614))
        .overlay(Rectangle().strokeBorder(Theme.line, lineWidth: 1))
        .disabled(!enabled)
        .accessibilityElement().accessibilityLabel("Position").accessibilityValue(clock(player.time))
        .accessibilityAdjustableAction { player.seek(player.time + ($0 == .increment ? 10 : -10)) }
    }

    private struct Bars: View, Equatable {
        let wave: [Float]
        let color: Color
        var body: some View {
            Canvas { ctx, size in
                let n = max(1, Int(size.width / 3)), mid = size.height / 2
                var p = Path()
                for i in 0..<n {
                    let a = i * wave.count / n, z = min(wave.count, max(a + 1, (i + 1) * wave.count / n))
                    let v = a < z ? Double(wave[a..<z].max() ?? 0) : 0
                    let h = max(1.5, (size.height - 8) * pow(v, 1.3))
                    p.addRect(CGRect(x: Double(i) * 3, y: mid - h / 2, width: 2, height: h))
                }
                ctx.fill(p, with: .color(color))
            }
        }
    }
}

// MARK: - Vumètres

/// Gauche et droite de ce qui sort, à l'instant exact de la lecture.
private struct Needles: View {
    @ObservedObject var player: Player
    var body: some View {
        Ticking(player: player) { t in
            HStack(spacing: 8) {
                ForEach([false, true], id: \.self) { side in
                    VUMeter(db: player.playing ? player.groove?.level(t, right: side) ?? -120 : -120,
                            name: side ? "droite" : "gauche", falling: !player.playing)
                }
            }
        }
        .frame(height: 96)
    }
}

/// Vumètre à aiguille, en crête (dBFS). Le cadran ne se redessine jamais :
/// seule l'aiguille bouge.
struct VUMeter: View {
    let db: Double
    let name: String
    let falling: Bool

    private static let half = 0.62

    var body: some View {
        GeometryReader { g in
            let H = g.size.height, L = H * 0.95
            ZStack {
                Face(name: name).equatable()
                Rectangle().fill(Theme.bg).frame(width: 2, height: L).offset(y: -L / 2)
                    .rotationEffect(.radians((DeckMath.needle(db) * 2 - 1) * Self.half))
                    .animation(falling ? .easeOut(duration: 0.5) : nil, value: db)
                    .position(x: g.size.width / 2, y: H * 1.12)
                VStack {
                    Spacer()
                    HStack {
                        Text(name.uppercased()).foregroundColor(Theme.ink)
                        Spacer()
                        Text(db <= -100 ? "-∞" : "\(Int(db.rounded())) dB").foregroundColor(db > -3 ? Theme.accent : Theme.muted)
                    }
                    .font(Theme.mono(9, .bold)).padding(.horizontal, 8).frame(height: 19).background(Theme.bg)
                }
            }
        }
        .background(Wax.paper)
        .clipShape(RoundedRectangle(cornerRadius: 5))
        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color(white: 0.30), lineWidth: 2))
        .help("Niveau du morceau en crête, avant le réglage de volume")
        .accessibilityElement().accessibilityLabel("Niveau \(name)")
    }

    private struct Face: View, Equatable {
        let name: String
        var body: some View {
            Canvas { ctx, size in
                let c = CGPoint(x: size.width / 2, y: size.height * 1.12), R = size.height * 0.90
                func angle(_ x: Double) -> Double { -Double.pi / 2 + (x * 2 - 1) * VUMeter.half }
                func at(_ x: Double, _ r: Double) -> CGPoint { CGPoint(x: c.x + r * cos(angle(x)), y: c.y + r * sin(angle(x))) }
                func arc(_ a: Double, _ b: Double, _ color: Color, _ w: Double) {
                    var p = Path()
                    p.addArc(center: c, radius: R, startAngle: .radians(angle(a)), endAngle: .radians(angle(b)), clockwise: false)
                    ctx.stroke(p, with: .color(color), lineWidth: w)
                }
                let hot = DeckMath.needle(-3)
                arc(0, hot, Theme.bg, 1.5); arc(hot, 1, Theme.accent, 4)
                for m in [-60, -40, -20, -12, -6, -3, 0] {
                    let x = DeckMath.needle(Double(m)), color = m >= -3 ? Color(hex: 0xC2500A) : Theme.bg
                    var p = Path(); p.move(to: at(x, R)); p.addLine(to: at(x, R + 5))
                    ctx.stroke(p, with: .color(color), lineWidth: 1.5)
                    ctx.draw(Text("\(abs(m))").font(Theme.mono(8, .bold)).foregroundColor(color), at: at(x, R + 11))
                }
            }
        }
    }
}

// MARK: - Volume et touches

/// Potentiomètre à glissière.
private struct Fader: View {
    @Binding var value: Float

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: value == 0 ? "speaker.slash.fill" : "speaker.fill").font(.system(size: 10)).foregroundColor(Theme.muted).frame(width: 14)
            GeometryReader { g in
                let w = g.size.width - 18, mid = g.size.height / 2
                ZStack(alignment: .leading) {
                    Canvas { ctx, size in
                        for k in 0...20 {
                            let x = 9 + w * Double(k) / 20, h = k % 5 == 0 ? 12.0 : 7.0
                            ctx.fill(Path(CGRect(x: x - 0.5, y: mid - h / 2, width: 1, height: h)), with: .color(.white.opacity(k % 5 == 0 ? 0.4 : 0.2)))
                        }
                        ctx.fill(Path(CGRect(x: 9, y: mid - 1.5, width: w, height: 3)), with: .color(.black))
                        ctx.fill(Path(CGRect(x: 9, y: mid - 1.5, width: w * Double(value), height: 3)), with: .color(Theme.accent))
                    }
                    RoundedRectangle(cornerRadius: 2).fill(LinearGradient(colors: [Color(white: 0.62), Color(white: 0.34)], startPoint: .top, endPoint: .bottom))
                        .overlay(Rectangle().fill(Wax.paper).frame(width: 2))
                        .frame(width: 18, height: 24).offset(x: w * Double(value))
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { value = Float(min(1, max(0, ($0.location.x - 9) / w))) })
            }
            Text("\(Int((value * 100).rounded()))").font(Theme.mono(10, .bold)).foregroundColor(Theme.muted).frame(width: 24, alignment: .trailing)
        }
        .frame(height: 28)
        .accessibilityElement().accessibilityLabel("Volume").accessibilityValue("\(Int(value * 100)) %")
        .accessibilityAdjustableAction { value = min(1, max(0, value + ($0 == .increment ? 0.05 : -0.05))) }
    }
}

/// Touche de platine : épaisse, elle s'enfonce sous le doigt.
struct DeckKey: ButtonStyle {
    var lit = false
    func makeBody(configuration: Configuration) -> some View { Cap(configuration: configuration, lit: lit) }

    private struct Cap: View {
        let configuration: ButtonStyleConfiguration
        let lit: Bool
        @Environment(\.isEnabled) private var enabled
        var body: some View {
            let down = configuration.isPressed || lit
            configuration.label
                .foregroundColor(lit ? Theme.bg : Theme.ink)
                .background(lit ? Theme.accent : Color(hex: 0x232120))
                .overlay(alignment: .top) { Rectangle().fill(Color.white.opacity(down ? 0 : 0.14)).frame(height: 1) }
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .offset(y: down ? 5 : 0)
                .background { RoundedRectangle(cornerRadius: 4).fill(lit ? Color(hex: 0x7A380B) : Color(hex: 0x3A3735)).offset(y: 6) }
                .opacity(enabled ? 1 : 0.5)
                .padding(.bottom, 6).contentShape(Rectangle())
        }
    }
}
