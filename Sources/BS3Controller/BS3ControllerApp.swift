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
                .background(MainWindowTracker())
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
            AppPresentationController.shared.prepareToShowMainWindow()
            openWindow(id: "main")
            DispatchQueue.main.async {
                NSApplication.shared.activate(ignoringOtherApps: true)
            }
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

private final class AppPresentationController {
    static let shared = AppPresentationController()

    private weak var mainWindow: NSWindow?
    private var closeObserver: NSObjectProtocol?
    private var transitionID = 0

    private init() {}

    deinit {
        if let closeObserver {
            NotificationCenter.default.removeObserver(closeObserver)
        }
    }

    func observeMainWindow(_ window: NSWindow) {
        guard mainWindow !== window else { return }

        if let closeObserver {
            NotificationCenter.default.removeObserver(closeObserver)
        }

        transitionID += 1
        mainWindow = window
        closeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: window,
            queue: .main
        ) { [weak self, weak window] _ in
            guard let self, self.mainWindow === window else { return }
            self.mainWindow = nil
            self.transitionID += 1
            let closingTransition = self.transitionID

            DispatchQueue.main.async { [weak self] in
                guard let self,
                      self.mainWindow == nil,
                      self.transitionID == closingTransition else { return }
                NSApplication.shared.setActivationPolicy(.accessory)
            }
        }
    }

    func prepareToShowMainWindow() {
        transitionID += 1
        NSApplication.shared.setActivationPolicy(.regular)
    }
}

private final class MainWindowTrackingView: NSView {
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let window {
            AppPresentationController.shared.observeMainWindow(window)
        }
    }
}

private struct MainWindowTracker: NSViewRepresentable {
    func makeNSView(context: Context) -> MainWindowTrackingView {
        MainWindowTrackingView(frame: .zero)
    }

    func updateNSView(_ nsView: MainWindowTrackingView, context: Context) {}
}
