import AppKit
import SwiftUI

@main
struct BS3ControllerApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        Window("BS3 Controller", id: "main") {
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

        MenuBarExtra("BS3 Controller", systemImage: "fanblades.fill") {
            MenuBarContent()
                .environmentObject(model)
        }
        .menuBarExtraStyle(.menu)
    }
}

private struct MenuBarContent: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        if model.state.connected {
            Text("\(model.currentGearText) · \(model.state.currentRPM) RPM")
        } else {
            Text("未连接散热器")
        }

        Divider()

        Button("显示主窗口") {
            openWindow(id: "main")
            NSApplication.shared.activate(ignoringOtherApps: true)
        }
        .keyboardShortcut("o", modifiers: .command)

        Button("刷新散热器") {
            model.refresh()
        }
        .disabled(!model.state.connected)

        Divider()

        Button("退出 BS3 Controller") {
            NSApplication.shared.terminate(nil)
        }
        .keyboardShortcut("q", modifiers: .command)
    }
}
