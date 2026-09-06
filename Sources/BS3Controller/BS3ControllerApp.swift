import AppKit
import CoreServices
import SwiftUI

private let mainWindowContentSize = NSSize(width: 980, height: 720)

@main
struct BS3ControllerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model: AppModel

    init() {
        let model = AppModel()
        _model = StateObject(wrappedValue: model)
        MenuBarStatusController.shared.configure(model: model)
        AppUpdateController.shared.startAutomaticChecks()
    }

    var body: some Scene {
        Window("BS3 Controller", id: "main") {
            ContentView()
                .environmentObject(model)
                .frame(
                    width: mainWindowContentSize.width,
                    height: mainWindowContentSize.height
                )
                .background(MainWindowTracker())
                .onAppear {
                    MenuBarStatusController.shared.configure(model: model)
                }
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("检查更新…") {
                    AppUpdateController.shared.checkForUpdates()
                }
                .disabled(
                    AppUpdateController.shared.isChecking
                        || AppUpdateController.shared.isInstalling
                )

                Button("Refresh Cooler") { model.refresh() }
                    .keyboardShortcut("r", modifiers: .command)
                    .disabled(!model.state.connected)
            }
        }

    }
}

private final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        let event = NSAppleEventManager.shared().currentAppleEvent
        let launchedByLoginItem = event?.eventID == AEEventID(kAEOpenApplication)
            && event?.paramDescriptor(forKeyword: AEKeyword(keyAELaunchedAsLogInItem)) != nil
        let shouldStartHidden = launchedByLoginItem
            || ProcessInfo.processInfo.arguments.contains("--background")
        AppLaunchContext.shared.shouldStartHidden = shouldStartHidden
        NSApplication.shared.setActivationPolicy(shouldStartHidden ? .accessory : .regular)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}

private final class AppLaunchContext {
    static let shared = AppLaunchContext()

    var shouldStartHidden = false

    private init() {}

    func consumeStartHidden() -> Bool {
        defer { shouldStartHidden = false }
        return shouldStartHidden
    }
}

private final class AppPresentationController {
    static let shared = AppPresentationController()

    private var mainWindow: NSWindow?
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
        window.setContentSize(mainWindowContentSize)
        window.contentMinSize = mainWindowContentSize
        window.contentMaxSize = mainWindowContentSize
        window.styleMask.remove(.resizable)
        window.standardWindowButton(.zoomButton)?.isEnabled = false
        closeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: window,
            queue: .main
        ) { [weak self, weak window] _ in
            guard let self, self.mainWindow === window else { return }
            self.transitionID += 1
            let closingTransition = self.transitionID

            DispatchQueue.main.async { [weak self] in
                guard let self,
                      self.mainWindow?.isVisible != true,
                      self.transitionID == closingTransition else { return }
                NSApplication.shared.setActivationPolicy(.accessory)
            }
        }

        if AppLaunchContext.shared.consumeStartHidden() {
            window.alphaValue = 0
            DispatchQueue.main.async { [weak self, weak window] in
                guard let self, let window, self.mainWindow === window else { return }
                self.transitionID += 1
                window.orderOut(nil)
                window.alphaValue = 1
                NSApplication.shared.setActivationPolicy(.accessory)
            }
        }
    }

    func toggleMainWindow() {
        guard let mainWindow else { return }
        if mainWindow.isVisible && !mainWindow.isMiniaturized {
            transitionID += 1
            mainWindow.orderOut(nil)
            NSApplication.shared.setActivationPolicy(.accessory)
        } else {
            showMainWindow()
        }
    }

    func showMainWindow() {
        transitionID += 1
        NSApplication.shared.setActivationPolicy(.regular)
        if mainWindow?.isMiniaturized == true {
            mainWindow?.deminiaturize(nil)
        }
        mainWindow?.makeKeyAndOrderFront(nil)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }
}

@MainActor
private final class MenuBarStatusController: NSObject, NSMenuDelegate {
    static let shared = MenuBarStatusController()

    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private weak var model: AppModel?
    private var pendingSingleClick: DispatchWorkItem?
    private var isConfigured = false

    private override init() {
        super.init()
    }

    func configure(model: AppModel) {
        self.model = model
        guard !isConfigured, let button = statusItem.button else { return }
        isConfigured = true

        let image = NSImage(systemSymbolName: "fanblades.fill", accessibilityDescription: "BS3 Controller")
            ?? NSImage(systemSymbolName: "wind", accessibilityDescription: "BS3 Controller")
        image?.isTemplate = true
        button.image = image
        button.imagePosition = .imageOnly
        button.toolTip = "BS3 Controller：单击打开菜单，双击显示或隐藏主窗口"
        button.target = self
        button.action = #selector(handleStatusItemClick(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
    }

    @objc private func handleStatusItemClick(_ sender: NSStatusBarButton) {
        guard let event = NSApplication.shared.currentEvent else {
            showMenu()
            return
        }

        if event.type == .rightMouseUp {
            pendingSingleClick?.cancel()
            pendingSingleClick = nil
            showMenu()
            return
        }

        if event.clickCount >= 2 {
            pendingSingleClick?.cancel()
            pendingSingleClick = nil
            if event.clickCount == 2 {
                AppPresentationController.shared.toggleMainWindow()
            }
            return
        }

        pendingSingleClick?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            self?.pendingSingleClick = nil
            self?.showMenu()
        }
        pendingSingleClick = workItem
        DispatchQueue.main.asyncAfter(
            deadline: .now() + NSEvent.doubleClickInterval,
            execute: workItem
        )
    }

    @objc private func showMenu() {
        let menu = NSMenu()
        menu.delegate = self
        let statusTitle: String
        if let model, model.state.connected {
            statusTitle = "\(model.currentGearText) · \(model.state.currentRPM) RPM"
        } else {
            statusTitle = "未连接散热器"
        }

        let status = NSMenuItem(title: statusTitle, action: nil, keyEquivalent: "")
        status.isEnabled = false
        menu.addItem(status)
        menu.addItem(.separator())

        let show = NSMenuItem(
            title: "显示主窗口",
            action: #selector(showMainWindow),
            keyEquivalent: "o"
        )
        show.keyEquivalentModifierMask = [.command]
        show.target = self
        menu.addItem(show)

        let refresh = NSMenuItem(
            title: "刷新散热器",
            action: #selector(refreshCooler),
            keyEquivalent: ""
        )
        refresh.target = self
        refresh.isEnabled = model?.state.connected == true && model?.isBusy != true
        menu.addItem(refresh)
        menu.addItem(.separator())

        let updater = AppUpdateController.shared
        let updateItem: NSMenuItem
        if let release = updater.availableRelease {
            updateItem = NSMenuItem(
                title: "下载并安装 \(release.tagName)…",
                action: #selector(installUpdate),
                keyEquivalent: ""
            )
        } else {
            updateItem = NSMenuItem(
                title: updater.isChecking ? "正在检查更新…" : "检查 GitHub 更新…",
                action: #selector(checkForUpdates),
                keyEquivalent: ""
            )
        }
        updateItem.target = self
        updateItem.isEnabled = !updater.isChecking && !updater.isInstalling
        menu.addItem(updateItem)
        menu.addItem(.separator())

        let quit = NSMenuItem(
            title: "退出 BS3 Controller",
            action: #selector(quitApplication),
            keyEquivalent: "q"
        )
        quit.keyEquivalentModifierMask = [.command]
        quit.target = self
        menu.addItem(quit)

        statusItem.menu = menu
        statusItem.button?.performClick(nil)
    }

    func menuDidClose(_ menu: NSMenu) {
        if statusItem.menu === menu {
            statusItem.menu = nil
        }
    }

    @objc private func showMainWindow() {
        AppPresentationController.shared.showMainWindow()
    }

    @objc private func refreshCooler() {
        model?.refresh()
    }

    @objc private func checkForUpdates() {
        AppUpdateController.shared.checkForUpdates()
    }

    @objc private func installUpdate() {
        AppUpdateController.shared.installAvailableUpdate()
    }

    @objc private func quitApplication() {
        NSApplication.shared.terminate(nil)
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
