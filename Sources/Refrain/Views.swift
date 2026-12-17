import SwiftUI
import UniformTypeIdentifiers

func clock(_ s: Double?) -> String {
    guard let s, s.isFinite, s > 0 else { return s == 0 ? "0:00" : "–:––" }
    let n = Int(s)
    return String(format: "%d:%02d", n / 60, n % 60)
}

struct ContentView: View {
    @EnvironmentObject var lib: Library

    var body: some View {
        VStack(spacing: 0) {
            if lib.root == nil { Welcome() } else {
                HSplitView {
                    FolderList().frame(minWidth: 210, idealWidth: 230, maxWidth: 260)
                    ZStack {      // conteneur fixe : les colonnes gardent leur largeur
                        if let set = lib.currentSet { SetView(set: set).id(set.id) } else { TrackList() }
                    }
                    .frame(minWidth: 280, idealWidth: 380, maxWidth: 460)
                    LyricsPane().frame(minWidth: 320, idealWidth: 480, maxWidth: .infinity)
                }
                .frame(maxHeight: .infinity)
            }
            Rule()
            Transport(player: lib.player)
        }
        .frame(minWidth: 860, minHeight: 480)
        .background(Theme.bg)
        .foregroundColor(Theme.ink)
        .font(Theme.mono())
        .tint(Theme.accent)
        .sheet(item: $lib.renaming) { RenameSheet(track: $0).environmentObject(lib) }
        .sheet(item: $lib.naming) { NameSheet(request: $0).environmentObject(lib) }
        .sheet(item: $lib.exporting) { ExportSheet(job: $0).environmentObject(lib) }
        .alert("Refrain", isPresented: Binding(get: { lib.message != nil }, set: { if !$0 { lib.message = nil } })) {
            Button("OK") {}
        } message: { Text(lib.message ?? "") }
    }
}

struct Welcome: View {
    @EnvironmentObject var lib: Library
    var body: some View {
        VStack(spacing: 16) {
            Text("Choisis le dossier qui contient tes morceaux et leurs textes.").foregroundColor(Theme.muted)
            Button("Choisir un dossier…") { lib.choose() }.buttonStyle(FlatButton(active: true))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct FolderList: View {
    @EnvironmentObject var lib: Library
    var body: some View {
        VStack(spacing: 0) {
            List(selection: $lib.folder) {
                FolderRow(name: Library.all, title: "Tous les morceaux", count: lib.tracks.count).tag(Optional(Library.all))
                Section {
                    ForEach(lib.sets, id: \.key) { s in      // même type que la sélection, sinon la ligne n'est pas cliquable
                        FolderRow(name: Library.key(s), title: s.name, count: s.items.count, set: s).tag(Optional(Library.key(s)))
                    }
                } header: { Text("Sets").font(Theme.mono(11, .bold)).foregroundColor(Theme.accent) }
                Section {
                    ForEach(lib.folders, id: \.name) { f in
                        FolderRow(name: f.name, title: f.name.isEmpty ? "(racine)" : f.name, count: f.count).tag(Optional(f.name))
                    }
                } header: { Text("Dossiers").font(Theme.mono(11, .bold)).foregroundColor(Theme.accent) }
            }
            .scrollContentBackground(.hidden)
            .onDeleteCommand { lib.askDeleteChosen() }
            Rule()
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Button("+ Set") { lib.askSet() }.help("Créer un set, une liste ordonnée de morceaux (⌘N)")
                    Button("+ Dossier") { lib.askFolder() }.help("Créer un dossier (⇧⌘N)")
                }
                Button("Supprimer…") { lib.askDeleteChosen() }.disabled(!lib.canDeleteFolder)
                    .help("Supprimer le set ou le dossier choisi, après confirmation")
                HStack(spacing: 6) {
                    Button("Ouvrir…") { lib.choose() }.help(lib.root?.path ?? "")
                    Button("Relire") { lib.reload() }.disabled(lib.loading).help("Relire le contenu du dossier (⇧⌘R)")
                }
            }
            .buttonStyle(FlatButton()).padding(10).frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Theme.panel)
        .background(EmptyView().alert("Supprimer le set « \(lib.deletingSet?.name ?? "") » ?",
                isPresented: Binding(get: { lib.deletingSet != nil }, set: { if !$0 { lib.deletingSet = nil } }),
                presenting: lib.deletingSet) { s in
            Button("Supprimer le set", role: .destructive) { lib.deleteSet(s.id) }
            Button("Annuler", role: .cancel) {}
        } message: { _ in Text("Seule la liste disparaît. Les morceaux restent dans leurs dossiers.") })
        .alert("Supprimer « \(lib.deleting?.folder ?? "") » ?",
               isPresented: Binding(get: { lib.deleting != nil }, set: { if !$0 { lib.deleting = nil } }),
               presenting: lib.deleting) { d in
            Button("Mettre à la corbeille", role: .destructive) { lib.delete(d.folder) }
            Button("Annuler", role: .cancel) {}
        } message: { d in
            Text(d.contents.isEmpty ? "Ce dossier est vide."
                : "Attention, ce dossier contient \(d.contents.summary).\nTout part avec lui à la corbeille, d'où tu peux encore le récupérer.")
        }
    }
}

/// Une ligne de dossier, qui accepte les morceaux glissés.
struct FolderRow: View {
    @EnvironmentObject var lib: Library
    let name: String
    let title: String
    let count: Int
    var set: DJSet? = nil
    @Local private var targeted = false

    var body: some View {
        let row = HStack {
            Text(title).font(Theme.mono(12)).lineLimit(1).help(title)
            Spacer()
            Text("\(count)").font(Theme.mono(11)).opacity(0.6)
        }
        .padding(.vertical, 4).contentShape(Rectangle())
        if name == Library.all { row } else {
            row.foregroundColor(targeted ? Theme.bg : Theme.ink)
                .background(Rectangle().fill(targeted ? Theme.accent : .clear).padding(.horizontal, -6))
                .onDrop(of: set == nil ? [TrackDrag.type, .fileURL] : [TrackDrag.type], isTargeted: $targeted) {
                    TrackDrag.receive($0, in: name, set: set?.id, lib)
                }
                .contextMenu {
                    Button("Mixtape…") { lib.export(.mixtape, folder: name) }.disabled(count == 0)
                    Button("Exporter pour Mixxx…") { lib.export(.mixxx, folder: name) }.disabled(count == 0)
                    Divider()
                    if let set {
                        Button("Renommer le set…") { lib.askRenameSet(set) }
                        Button("Supprimer le set…", role: .destructive) { lib.deletingSet = set }
                    } else { folderMenu }
                }
        }
    }

    @ViewBuilder private var folderMenu: some View {
        Button("Créer un set avec ce dossier…") { lib.askSet(with: lib.tracks.filter { $0.folder == name }, name: title) }
            .disabled(count == 0)
        Button("Afficher dans le Finder") { if let u = lib.url(of: name) { NSWorkspace.shared.activateFileViewerSelecting([u]) } }
        if !name.isEmpty {
            Divider()
            Button("Supprimer…", role: .destructive) { lib.askDelete(name) }
        }
    }
}

/// Glisser d'un ou plusieurs morceaux. Réservé à Refrain : lâcher la ligne dans
/// une autre app ne fait rien, plutôt que d'y envoyer le morceau sans son texte.
enum TrackDrag {
    static let type = UTType(exportedAs: "com.robotariis.refrain.track")

    static func provider(_ t: Track, _ lib: Library) -> NSItemProvider {
        let ids = lib.selection.contains(t.id) ? lib.selection : [t.id]
        let data = Data(ids.map(String.init).joined(separator: ",").utf8)
        let p = NSItemProvider()
        p.registerDataRepresentation(forTypeIdentifier: type.identifier, visibility: .ownProcess) { done in
            done(data, nil)
            return nil
        }
        return p
    }

    static func receive(_ providers: [NSItemProvider], in folder: String, set: UUID?, _ lib: Library) -> Bool {
        var ids = Set<Int>(), urls: [URL] = []
        let group = DispatchGroup(), lock = NSLock()
        for p in providers {
            group.enter()
            if p.hasItemConformingToTypeIdentifier(type.identifier) {
                _ = p.loadDataRepresentation(forTypeIdentifier: type.identifier) { data, _ in
                    let found = String(decoding: data ?? Data(), as: UTF8.self).split(separator: ",").compactMap { Int($0) }
                    lock.lock(); ids.formUnion(found); lock.unlock()
                    group.leave()
                }
            } else {
                _ = p.loadObject(ofClass: URL.self) { url, _ in
                    if let url, url.isFileURL { lock.lock(); urls.append(url.standardizedFileURL); lock.unlock() }
                    group.leave()
                }
            }
        }
        group.notify(queue: .main) {
            if let set { lib.add(ids, to: set) } else if !ids.isEmpty { lib.move(ids, to: folder) } else if !urls.isEmpty { lib.drop(urls, to: folder) }
        }
        return !providers.isEmpty
    }
}

struct TrackList: View {
    @EnvironmentObject var lib: Library
    var body: some View {
        let list = lib.visible
        VStack(spacing: 0) {
            TextField("Chercher un titre, des paroles, un style", text: $lib.search)
                .textFieldStyle(.plain).padding(8)
                .background(Theme.panel).overlay(Rectangle().stroke(Theme.line, lineWidth: 1))
                .padding([.horizontal, .top], 10)
            TagBar(list: list)
            Rule()
            List(list, selection: $lib.selection) { t in
                HStack(spacing: 8) {
                    Image(systemName: "speaker.wave.2.fill").font(.system(size: 10))
                        .opacity(t.id == lib.currentID ? 1 : 0).frame(width: 14)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(t.name).font(Theme.mono(12, t.id == lib.currentID ? .bold : .regular)).lineLimit(1)
                        if lib.folder == Library.all {
                            Text(t.folder).font(Theme.mono(10)).opacity(0.6).lineLimit(1)
                        }
                        if !t.tags.isEmpty {
                            Text(Tags.summary(t)).font(Theme.mono(10)).lineLimit(1)
                                .foregroundColor(lib.selection.contains(t.id) ? Theme.ink : Theme.accent)
                                .help(Tags.summary(t))
                        }
                    }
                    Spacer()
                    if !t.lyrics.isEmpty {
                        Image(systemName: "text.quote").font(.system(size: 10)).opacity(0.6).help("Avec paroles")
                    }
                    Text(clock(t.duration)).font(Theme.mono(11)).opacity(0.6)
                }
                .padding(.vertical, 3)
                .itemProvider { TrackDrag.provider(t, lib) }
            }
            .scrollContentBackground(.hidden)
            .contextMenu(forSelectionType: Int.self) { ids in
                if let id = ids.first {
                    if ids.count == 1 {
                        Button("Lire") { lib.play(id) }
                        Button("Renommer…") { lib.askRename(id) }
                    }
                    Menu("Ajouter au set") {
                        ForEach(lib.sets) { s in Button(s.name) { lib.add(ids, to: s.id) } }
                        if !lib.sets.isEmpty { Divider() }
                        Button("Nouveau set…") { lib.askSet(with: lib.visible.filter { ids.contains($0.id) }) }
                    }
                    Menu(ids.count == 1 ? "Déplacer vers" : "Déplacer les \(ids.count) morceaux vers") {
                        ForEach(lib.folders.map(\.name), id: \.self) { f in
                            Button(f.isEmpty ? "(racine)" : f) { lib.move(ids, to: f) }
                        }
                    }
                    Button("Afficher dans le Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting(ids.compactMap { lib.track($0)?.audio })
                    }
                }
            } primaryAction: { ids in
                if let id = ids.first { lib.play(id) }
            }
            .overlay {
                if list.isEmpty {
                    Text(lib.loading ? "Lecture du dossier…" : lib.search.isEmpty ? "Aucun morceau ici" : "Rien ne correspond")
                        .foregroundColor(Theme.muted)
                }
            }
        }
        .background(Theme.bg)
    }
}

/// Bouton « Tags » et tags actifs (un clic les retire).
struct TagBar: View {
    @EnvironmentObject var lib: Library
    let list: [Track]
    @Local private var open = false

    var body: some View {
        HStack(spacing: 6) {
            Button("Tags…") { open.toggle() }.buttonStyle(FlatButton())
                .popover(isPresented: $open, arrowEdge: .bottom) { TagPicker().environmentObject(lib) }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(lib.tags.sorted(), id: \.self) { tag in
                        Button("\(tag) ✕") { lib.toggleTag(tag) }.buttonStyle(FlatButton(active: true))
                            .help("Retirer ce tag du filtre")
                    }
                }
            }
            Text("\(list.count)").font(Theme.mono(11)).foregroundColor(Theme.muted).help("Morceaux affichés")
        }
        .frame(height: 28).padding(.horizontal, 10).padding(.vertical, 8)
    }
}

struct TagChip: View {
    static let columns = [GridItem(.adaptive(minimum: 150), spacing: 6, alignment: .leading)]
    @EnvironmentObject var lib: Library
    let tag: String
    var count: Int? = nil
    var body: some View {
        Button { lib.toggleTag(tag) } label: {
            HStack {
                Text(tag).lineLimit(1)
                Spacer(minLength: 4)
                if let count { Text("\(count)").fontWeight(.regular).opacity(0.7) }
            }
        }
        .buttonStyle(FlatButton(active: lib.tags.contains(tag)))
        .help(lib.tags.contains(tag) ? "Retirer du filtre" : "Ne montrer que « \(tag) »")
    }
}

/// Les tags présents dans la liste affichée, avec leur nombre de morceaux.
struct TagPicker: View {
    @EnvironmentObject var lib: Library
    var body: some View {
        let counts = Dictionary(lib.visible.flatMap(\.tags).map { ($0, 1) }, uniquingKeysWith: +)
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(Tags.groups, id: \.name) { g in
                        let present = g.tags.filter { counts[$0] != nil || lib.tags.contains($0) }
                        if !present.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(g.name).font(Theme.mono(11, .bold)).foregroundColor(Theme.muted)
                                LazyVGrid(columns: TagChip.columns, alignment: .leading, spacing: 6) {
                                    ForEach(present, id: \.self) { TagChip(tag: $0, count: counts[$0] ?? 0) }
                                }
                            }
                        }
                    }
                }
                .padding(14)
            }
            Rule()
            Button("Tout retirer") { lib.tags = [] }.buttonStyle(FlatButton()).disabled(lib.tags.isEmpty).padding(10)
        }
        .frame(width: 520, height: 460).background(Theme.bg).foregroundColor(Theme.ink).preferredColorScheme(.dark)
    }
}

struct LyricsPane: View {
    @EnvironmentObject var lib: Library
    @AppStorage("lyricsSize") private var size = 15.0

    var body: some View {
        if let t = lib.track(lib.selected) ?? (lib.selection.isEmpty ? lib.current : nil) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(t.name).font(Theme.mono(18, .bold)).lineLimit(2)
                        Text(t.audio.lastPathComponent).font(Theme.mono(10)).foregroundColor(Theme.muted)
                            .lineLimit(1).truncationMode(.middle).help(t.audio.path)
                    }
                    Spacer()
                    Button("A−") { size = max(11, size - 1) }.help("Paroles plus petites")
                    Button("A+") { size = min(32, size + 1) }.help("Paroles plus grandes")
                    Button("Renommer") { lib.askRename(t.id) }.help("Renommer le morceau et ses paroles (⌘R)")
                }
                .buttonStyle(FlatButton()).padding(16)
                Rule()
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        if t.lyrics.isEmpty {
                            Text(t.text == nil ? "Aucun fichier texte pour ce morceau." : "Pas de paroles dans le fichier texte.")
                                .foregroundColor(Theme.muted)
                        } else {
                            Text(styled(t.lyrics)).font(Theme.mono(size)).lineSpacing(size * 0.45)
                                .textSelection(.enabled)
                        }
                        if !t.style.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("Style").font(Theme.mono(11, .bold)).foregroundColor(Theme.muted)
                                if !t.tags.isEmpty {
                                    LazyVGrid(columns: TagChip.columns, alignment: .leading, spacing: 6) {
                                        ForEach(t.tags, id: \.self) { TagChip(tag: $0) }
                                    }
                                }
                                Text(t.style).font(Theme.mono(11)).foregroundColor(Theme.muted).lineSpacing(4)
                                    .textSelection(.enabled)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).padding(16)
                }
                .id(t.id)   // chaque morceau repart en haut de ses paroles
            }
            .background(Theme.bg)
        } else {
            Text(lib.selection.count > 1 ? "\(lib.selection.count) morceaux sélectionnés\nGlisse-les vers un set ou un dossier"
                : "Choisis un morceau pour voir ses paroles").multilineTextAlignment(.center).lineSpacing(6).foregroundColor(Theme.muted)
                .frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.bg)
        }
    }

    /// Les repères de structure, [Refrain] ou [Couplet], en orange.
    private func styled(_ s: String) -> AttributedString {
        var out = AttributedString()
        for (i, line) in s.components(separatedBy: "\n").enumerated() {
            var a = AttributedString((i == 0 ? "" : "\n") + line)
            let l = line.trimmingCharacters(in: .whitespaces)
            if l.hasPrefix("["), l.hasSuffix("]") { a.foregroundColor = Theme.accent }
            out += a
        }
        return out
    }
}

struct Transport: View {
    @EnvironmentObject var lib: Library
    @ObservedObject var player: Player
    @Local private var drag: Double? = nil

    var body: some View {
        HStack(spacing: 14) {
            HStack(spacing: 6) {
                icon("backward.fill", "Précédent (⌘←)") { lib.step(-1) }.disabled(lib.currentID == nil)
                Button { lib.toggle() } label: {
                    Image(systemName: player.playing ? "pause.fill" : "play.fill").frame(width: 26, height: 18)
                }
                .buttonStyle(FlatButton(active: true)).help("Lecture / pause (espace)")
                .accessibilityLabel(player.playing ? "Pause" : "Lecture")
                .disabled(lib.tracks.isEmpty)
                icon("forward.fill", "Suivant (⌘→)") { lib.step(1) }.disabled(lib.currentID == nil)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(player.error ?? lib.current?.name ?? "Rien en lecture").font(Theme.mono(11, .bold))
                    .foregroundColor(player.error == nil ? Theme.ink : Theme.accent).lineLimit(1)
                HStack(spacing: 8) {
                    Text(clock(drag ?? player.time)).frame(width: 44, alignment: .trailing)
                    Slider(value: Binding(get: { min(drag ?? player.time, max(player.duration, 1)) }, set: { v in
                        if drag != nil { drag = v } else { player.seek(v) }
                    }), in: 0...max(player.duration, 1)) { editing in
                        if editing { drag = player.time } else if let d = drag { player.seek(d); drag = nil }
                    }
                    .controlSize(.small).disabled(lib.currentID == nil).accessibilityLabel("Position")
                    Text(clock(player.duration)).frame(width: 44, alignment: .leading)
                }
                .font(Theme.mono(11)).foregroundColor(Theme.muted)
            }
            Image(systemName: "speaker.fill").font(.system(size: 10)).foregroundColor(Theme.muted)
            Slider(value: $player.volume, in: 0...1).controlSize(.small).frame(width: 90).accessibilityLabel("Volume")
        }
        .padding(.horizontal, 16).padding(.vertical, 10).background(Theme.panel)
    }

    private func icon(_ name: String, _ help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: name).frame(width: 18, height: 18) }
            .buttonStyle(FlatButton()).help(help).accessibilityLabel(help)
    }
}

struct RenameSheet: View {
    @EnvironmentObject var lib: Library
    let track: Track
    @Local private var name = ""
    @Local private var error: String? = nil
    @FocusState private var focused: Bool

    var body: some View {
        let base = Renamer.clean(name)
        VStack(alignment: .leading, spacing: 12) {
            Text("Renommer le morceau").font(Theme.mono(14, .bold))
            TextField("Nouveau nom", text: $name).textFieldStyle(.plain).font(Theme.mono(14)).focused($focused)
                .padding(8).background(Theme.bg).overlay(Rectangle().stroke(Theme.accent, lineWidth: 1))
                .onSubmit(apply)
            VStack(alignment: .leading, spacing: 4) {
                let file = "\(base.isEmpty ? "…" : base).\(track.audio.pathExtension)"
                Text(file)
                if track.text != nil { Text("\(file).txt") }
            }
            .font(Theme.mono(11)).foregroundColor(Theme.muted).lineLimit(1).truncationMode(.middle)
            if let error { Text(error).font(Theme.mono(11)).foregroundColor(Theme.accent).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Spacer()
                Button("Annuler") { lib.renaming = nil }.buttonStyle(FlatButton()).keyboardShortcut(.cancelAction)
                Button("Renommer", action: apply).buttonStyle(FlatButton(active: true)).disabled(base.isEmpty)
            }
        }
        .padding(20).frame(width: 480)
        .background(Theme.panel).foregroundColor(Theme.ink)
        .onAppear { name = track.name; focused = true }
    }

    private func apply() {
        do { try lib.rename(track, to: name); lib.renaming = nil } catch { self.error = error.localizedDescription }
    }
}
