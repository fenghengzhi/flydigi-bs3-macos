import SwiftUI

@main
struct BS3ControllerApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup("BS3 Controller") {
            ContentView()
                .environmentObject(model)
                .frame(minWidth: 980, minHeight: 720)
        }
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Refresh Cooler") { model.refresh() }
                    .keyboardShortcut("r", modifiers: .command)
                    .disabled(!model.state.connected)
            }
        }
    }
}
