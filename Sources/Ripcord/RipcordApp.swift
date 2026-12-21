import SwiftUI

@main
struct RipcordApp: App {
    @StateObject private var controller = MasteringController()

    var body: some Scene {
        Window("Ripcord", id: "main") {
            ContentView(controller: controller)
                .frame(minWidth: 780, idealWidth: 820, minHeight: 600, idealHeight: 660)
                // Open With, a drop on the Dock icon, `open -a Ripcord track.wav`.
                .onOpenURL { url in
                    guard controller.confirmDiscard() else { return }
                    controller.load(url)
                }
        }
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Open…") { controller.open() }
                    .keyboardShortcut("o")
                Button("New") { controller.requestReset() }
                    .keyboardShortcut("n")
            }
            CommandGroup(replacing: .saveItem) {
                Button("Save WAV…") { controller.save() }
                    .keyboardShortcut("s")
                    .disabled(!controller.canSave)
            }
            CommandGroup(replacing: .undoRedo) {
                Button("Undo") { controller.undo() }
                    .keyboardShortcut("z")
                    .disabled(!controller.canUndo)
                Button("Redo") { controller.redo() }
                    .keyboardShortcut("z", modifiers: [.command, .shift])
                    .disabled(!controller.canRedo)
            }
        }
    }
}
