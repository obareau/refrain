import SwiftUI

/// Demande un nom : nouveau dossier, nouveau set, renommer un set.
struct NameRequest: Identifiable {
    let id = UUID()
    let title: String
    let button: String
    var initial = ""
    let action: (String) throws -> Void
}

struct NameSheet: View {
    @EnvironmentObject var lib: Library
    let request: NameRequest
    @Local private var name = ""
    @Local private var error: String? = nil
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(request.title).font(Theme.mono(14, .bold))
            TextField("Nom", text: $name).textFieldStyle(.plain).font(Theme.mono(14)).focused($focused)
                .padding(8).background(Theme.bg).overlay(Rectangle().stroke(Theme.accent, lineWidth: 1))
                .onSubmit(apply)
            if let error { Text(error).font(Theme.mono(11)).foregroundColor(Theme.accent).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Spacer()
                Button("Annuler") { lib.naming = nil }.buttonStyle(FlatButton()).keyboardShortcut(.cancelAction)
                Button(request.button, action: apply).buttonStyle(FlatButton(active: true)).disabled(Renamer.clean(name).isEmpty)
            }
        }
        .padding(20).frame(width: 420)
        .background(Theme.panel).foregroundColor(Theme.ink)
        .onAppear { name = request.initial; focused = true }
    }

    private func apply() {
        do { try request.action(name); lib.naming = nil } catch { self.error = error.localizedDescription }
    }
}

/// Le contenu d'un set, dans l'ordre de passage.
struct SetView: View {
    @EnvironmentObject var lib: Library
    let set: DJSet

    var body: some View {
        let total = lib.tracks(of: set).compactMap(\.duration).reduce(0, +)
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                Text(set.name).font(Theme.mono(14, .bold)).lineLimit(1)
                Text("\(set.items.count) morceau\(set.items.count > 1 ? "x" : "") · \(long(total))")
                    .font(Theme.mono(11)).foregroundColor(Theme.muted)
                HStack(spacing: 6) {
                    Button("Mixtape…") { lib.export(.mixtape) }.help("Un zip prêt à envoyer : l'audio enchaîné, la cassette, les paroles").disabled(set.items.isEmpty)
                    Button("Pour Mixxx…") { lib.export(.mixxx) }.help("Un dossier de FLAC et sa playlist, dans l'ordre du set").disabled(set.items.isEmpty)
                    Button("Renommer") { lib.askRenameSet(set) }
                }
                .buttonStyle(FlatButton())
                if !set.items.isEmpty {
                    RecordBox(spines: rows.map { .init(id: $0.id, title: $0.track?.name ?? $0.item.title, duration: $0.track?.duration ?? 0, missing: $0.track == nil) },
                              current: lib.currentID, selection: lib.selection,
                              pick: { lib.selection = [$0] }, open: { if lib.track($0) != nil { lib.play($0) } })
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(10)
            Rule()
            ScrollViewReader { reader in
            List(selection: $lib.selection) {
                ForEach(rows) { row in
                    let t = row.track, i = row.index, item = row.item
                    HStack(spacing: 8) {
                        Text("\(i + 1)").font(Theme.mono(11, .bold)).opacity(0.6).frame(width: 22, alignment: .trailing)
                        Sleeve(title: t?.name ?? item.title, lit: t != nil && t?.id == lib.currentID).equatable().frame(width: 32, height: 32)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(t?.name ?? item.title).font(Theme.mono(12, t != nil && t?.id == lib.currentID ? .bold : .regular)).lineLimit(1)
                            if let t {
                                Text(Tags.summary(t)).font(Theme.mono(10)).lineLimit(1)
                                    .foregroundColor(lib.selection.contains(t.id) ? Theme.ink : Theme.accent)
                            } else {
                                Text("Fichier introuvable").font(Theme.mono(10)).opacity(0.6).help(item.path)
                            }
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 5) {
                            Text(clock(t?.duration)).font(Theme.mono(11)).opacity(0.6)
                            if let t, lib.stars(t) > 0 { Stars(count: lib.stars(t), color: lib.selection.contains(t.id) ? Theme.ink : Theme.accent).equatable() }
                        }
                    }
                    .padding(.vertical, 3).opacity(t == nil ? 0.5 : 1)
                }
                .onMove { from, to in lib.edit(set.id) { $0.items.move(fromOffsets: from, toOffset: to) } }
            }
            .scrollContentBackground(.hidden)
            .onDeleteCommand { lib.remove(paths(lib.selection), from: set.id) }
            .contextMenu(forSelectionType: Int.self) { ids in
                if !ids.isEmpty {
                    if ids.count == 1, let id = ids.first, lib.track(id) != nil {
                        Button("Lire") { lib.play(id) }
                        Button("Renommer…") { lib.askRename(id) }
                    }
                    RatingMenu(lib: lib, ids: ids.filter { $0 > 0 })
                    Divider()
                    Button("Monter") { lib.shift(paths(ids), by: -1, in: set.id) }
                    Button("Descendre") { lib.shift(paths(ids), by: 1, in: set.id) }
                    Divider()
                    Button("Retirer du set") { lib.remove(paths(ids), from: set.id) }
                }
            } primaryAction: { ids in
                if let id = ids.first { lib.play(id) }
            }
            .onChange(of: lib.selected) { id in if let id { withAnimation { reader.scrollTo(id) } } }
            }
            .overlay {
                if set.items.isEmpty {
                    Text("Set vide.\nOuvre un dossier, puis glisse des morceaux\nsur « \(set.name) », à gauche.")
                        .multilineTextAlignment(.center).lineSpacing(6).foregroundColor(Theme.muted).padding()
                }
            }
        }
        .background(Theme.bg)
    }

    /// L'identifiant est celui du morceau, du même type que la sélection. Un fichier
    /// introuvable en reçoit un négatif : il reste sélectionnable, pour le retirer.
    private struct Row: Identifiable {
        let index: Int, item: DJSet.Item, track: Track?
        var id: Int { track?.id ?? -1 - index }
    }
    private var rows: [Row] {
        return set.items.enumerated().map { Row(index: $0.offset, item: $0.element, track: lib.byPath[$0.element.path]) }
    }
    private func paths(_ ids: Set<Int>) -> Set<String> {
        Set(rows.filter { ids.contains($0.id) }.map(\.item.path))
    }
}

func long(_ seconds: Double) -> String {
    let m = Int(seconds / 60)
    return m >= 60 ? "\(m / 60) h \(String(format: "%02d", m % 60))" : "\(m) min"
}

struct ExportSheet: View {
    @EnvironmentObject var lib: Library
    let job: ExportJob
    @StateObject private var run = ExportRun()
    @AppStorage("mixFade") private var fade = 8.0
    @AppStorage("mixLevel") private var level = true
    @AppStorage("mixSort") private var sort = false
    @AppStorage("mixTrim") private var trim = true
    @AppStorage("mixSync") private var sync = true
    @AppStorage("mixFormat") private var format = AudioFormat.m4a

    private var mixtape: Bool { job.kind == .mixtape }

    var body: some View {
        let sum = job.tracks.compactMap(\.duration).reduce(0, +)
        let total = mixtape ? max(0, sum - fade * Double(max(0, job.tracks.count - 1))) : sum
        VStack(alignment: .leading, spacing: 14) {
            Text(mixtape ? "Mixtape « \(job.name) »" : "« \(job.name) » pour Mixxx").font(Theme.mono(14, .bold)).lineLimit(2)
            Text("\(job.tracks.count) morceau\(job.tracks.count > 1 ? "x" : ""), environ \(long(total))"
                + (job.missing > 0 ? " · \(job.missing) introuvable\(job.missing > 1 ? "s" : ""), ignoré\(job.missing > 1 ? "s" : "")" : ""))
                .font(Theme.mono(11)).foregroundColor(job.missing > 0 ? Theme.accent : Theme.muted)
            object(total)
            switch run.state {
            case .ready, .failed:
                if mixtape { options } else {
                    note("Crée un dossier avec les morceaux en FLAC, numérotés et tagués, et une playlist .m3u8 dans l'ordre. Tes fichiers d'origine ne changent pas.")
                    note("Place : environ \(max(1, Int(sum * 0.11))) Mo. Mixxx mesurera lui-même BPM et tonalité.")
                }
                if case .failed(let why) = run.state { note(why).foregroundColor(Theme.accent) }
                buttons("Annuler", close: { lib.exporting = nil }) {
                    Button("Choisir où enregistrer…", action: choose).buttonStyle(FlatButton(active: true)).disabled(job.tracks.isEmpty)
                }
            case .running:
                note("\(Int(run.progress * 100)) % · \(run.step)").lineLimit(1)
                buttons("Arrêter", close: run.cancel) { EmptyView() }
            case .done(let made):
                note("Terminé : \(made.url.lastPathComponent)")
                if !made.note.isEmpty { note(made.note) }
                buttons("Fermer", close: { lib.exporting = nil }) {
                    if mixtape { ShareLink("Envoyer…", item: made.url).labelStyle(.titleOnly).buttonStyle(FlatButton()).help("AirDrop, Mail, Messages…") }
                    Button("Afficher dans le Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([made.url])
                        lib.exporting = nil
                    }
                    .buttonStyle(FlatButton(active: true))
                }
            }
        }
        .padding(20).frame(width: 500)
        .background(Theme.panel).foregroundColor(Theme.ink)
        .interactiveDismissDisabled()
    }

    /// La mixtape s'enregistre sur une cassette, l'export pour Mixxx remplit un bac.
    @ViewBuilder private func object(_ total: Double) -> some View {
        if mixtape {
            Cassette(title: job.name, line: "\(job.tracks.count) titres · \(long(total))", seed: job.name, star: isDone,
                     progress: made, angle: made * total * 2)
                .frame(width: 224).frame(maxWidth: .infinity)
        } else if !job.tracks.isEmpty {
            RecordBox(spines: job.tracks.map { .init(id: $0.id, title: $0.name, duration: $0.duration ?? 0, missing: false) }, done: made)
                .allowsHitTesting(false)
        }
    }
    private var isDone: Bool { if case .done = run.state { return true } else { return false } }
    private var made: Double {
        switch run.state {
        case .running: return run.progress
        case .done: return 1
        default: return 0
        }
    }

    private var options: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                ForEach(AudioFormat.allCases) { f in
                    Button(f.label) { format = f }.buttonStyle(FlatButton(active: format == f))
                }
            }
            HStack(spacing: 10) {
                Text("Fondu").font(Theme.mono(12))
                Slider(value: $fade, in: 0...20, step: 1).controlSize(.small).accessibilityLabel("Durée du fondu")
                Text(fade == 0 ? "aucun" : "\(Int(fade)) s").font(Theme.mono(12)).frame(width: 52, alignment: .trailing)
            }
            Toggle("Égaliser les volumes entre morceaux", isOn: $level).font(Theme.mono(12))
            Text("Automix").font(Theme.mono(12, .bold)).foregroundColor(Theme.accent)
            Toggle("Caler les rythmes pendant les fondus", isOn: $sync).font(Theme.mono(12)).disabled(fade == 0)
            Toggle("Couper les intros et fins sans rythme (30 s au plus)", isOn: $trim).font(Theme.mono(12)).disabled(fade == 0 || !sync)
            Toggle("Ranger les morceaux par tempo", isOn: $sort).font(Theme.mono(12))
            if sync || sort {
                note([sync && fade > 0 ? "Calés si les deux rythmes sont nets et à moins de 6 %, sinon fondu simple." : nil,
                      sort ? "Les morceaux sans rythme net ouvrent, puis le tempo monte. Ton set garde son ordre." : nil]
                    .compactMap { $0 }.joined(separator: " ")).foregroundColor(Theme.muted)
            }
            note("Un seul zip, prêt à envoyer : la mixtape avec la cassette en pochette, le visuel, les paroles et la tracklist minutée. Les silences de début et de fin sont coupés.")
        }
    }

    private func note(_ s: String) -> some View { Text(s).font(Theme.mono(11)).fixedSize(horizontal: false, vertical: true) }

    private func buttons<V: View>(_ title: String, close: @escaping () -> Void, @ViewBuilder _ more: () -> V) -> some View {
        HStack {
            Spacer()
            Button(title, action: close).buttonStyle(FlatButton()).keyboardShortcut(.cancelAction)
            more()
        }
    }

    private func choose() {
        // `-exportFolder <dossier>` au lancement : pour les essais, sans passer par le panneau.
        if let p = UserDefaults.standard.string(forKey: "exportFolder") { return export(to: URL(fileURLWithPath: p, isDirectory: true)) }
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.canCreateDirectories = true
        p.prompt = "Enregistrer ici"
        p.message = mixtape ? "Choisis le dossier où enregistrer la mixtape" : "Choisis où créer le dossier pour Mixxx"
        if p.runModal() == .OK, let dir = p.url { export(to: dir) }
    }

    private func export(to dir: URL) {
        let job = job, format = format, fade = fade, level = level, automix = Automix(sort: sort, sync: sync, trim: trim)
        run.start { progress, cancelled in
            job.kind == .mixtape
                ? try Exporter.mixtape(job, in: dir, format: format, fade: fade, level: level, automix: automix, progress: progress, cancelled: cancelled)
                : try Exporter.mixxx(job, in: dir, progress: progress, cancelled: cancelled)
        }
    }
}
