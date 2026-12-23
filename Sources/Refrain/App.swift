import SwiftUI
import MediaPlayer

struct RefrainApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Window("Refrain", id: "main") {
            ContentView().environmentObject(delegate.lib).preferredColorScheme(.dark)
        }
        .defaultSize(width: 1180, height: 740)
        .commands { RefrainCommands(lib: delegate.lib) }
    }
}

struct RefrainCommands: Commands {
    @ObservedObject var lib: Library
    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Choisir un dossier…") { lib.choose() }.keyboardShortcut("o")
            Button("Nouveau set…") { lib.askSet() }.keyboardShortcut("n").disabled(lib.root == nil)
            Button("Nouveau dossier…") { lib.askFolder() }.keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(lib.root == nil)
            Button("Supprimer le set ou le dossier choisi…") { lib.askDeleteChosen() }.disabled(!lib.canDeleteFolder)
            Divider()
            Button("Mixtape…") { lib.export(.mixtape) }.keyboardShortcut("m", modifiers: [.command, .shift]).disabled(lib.folder == Library.all || lib.visible.isEmpty)
            Button("Exporter pour Mixxx…") { lib.export(.mixxx) }.keyboardShortcut("e").disabled(lib.folder == Library.all || lib.visible.isEmpty)
            Divider()
            Button("Relire le dossier") { lib.reload() }.keyboardShortcut("r", modifiers: [.command, .shift])
        }
        CommandMenu("Morceau") {
            Button("Lecture / pause") { lib.toggle() }
            Button("Précédent") { lib.step(-1) }.keyboardShortcut(.leftArrow)
            Button("Suivant") { lib.step(1) }.keyboardShortcut(.rightArrow)
            Divider()
            Button("Renommer…") { lib.askRename() }.keyboardShortcut("r")
                .disabled(lib.selected == nil && (lib.currentID == nil || !lib.selection.isEmpty))
            RatingMenu(lib: lib, ids: lib.ratable, keys: true)
            Button("Annuler le dernier renommage ou déplacement") { lib.undo() }
                .keyboardShortcut("z", modifiers: [.command, .option]).disabled(!lib.canUndo)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    let lib = Library()

    func applicationDidFinishLaunching(_ n: Notification) {
        lib.start()
        // Espace = lecture / pause, sauf quand on écrit dans un champ.
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [lib] e in
            guard e.keyCode == 49, e.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty,
                  lib.renaming == nil, NSApp.keyWindow?.identifier?.rawValue.hasPrefix("main") == true,
                  (NSApp.keyWindow?.firstResponder as? NSTextView)?.isEditable != true else { return e }
            if !e.isARepeat { lib.toggle() }
            return nil
        }
        let c = MPRemoteCommandCenter.shared()
        func on(_ cmd: MPRemoteCommand, _ f: @escaping () -> Void) {
            cmd.addTarget { _ in DispatchQueue.main.async(execute: f); return .success }
        }
        on(c.togglePlayPauseCommand) { [lib] in lib.toggle() }
        on(c.playCommand) { [lib] in if !lib.player.playing { lib.toggle() } }
        on(c.pauseCommand) { [lib] in if lib.player.playing { lib.toggle() } }
        on(c.nextTrackCommand) { [lib] in lib.step(1) }
        on(c.previousTrackCommand) { [lib] in lib.step(-1) }
        c.changePlaybackPositionCommand.addTarget { [lib] e in
            guard let e = e as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            DispatchQueue.main.async { lib.player.seek(e.positionTime) }
            return .success
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { true }
}
