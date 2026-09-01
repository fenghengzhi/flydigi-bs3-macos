import AppKit
import BS3Core
import Combine
import ServiceManagement
import SwiftUI

private let loginHelperIdentifier = "dev.flydigi.bs3controller.loginhelper"
private let loginHelperRegistrationPathKey = "BS3LoginHelperRegistrationBundlePath"

final class AppModel: ObservableObject {
    @Published var state = BS3DeviceState()
    @Published var endpoints: [BS3Endpoint] = []
    @Published var selectedEndpointID: UInt?
    @Published var isBusy = false
    @Published var statusMessage = "请通过 USB 连接，或先在系统蓝牙设置中配对"
    @Published var errorMessage: String?

    @Published var selectedFanMode: BS3FanMode = .gear1
    @Published var gearLevels = [2, 2, 2, 2]
    @Published var rgbEnabled = true
    @Published var gearLightEnabled = true
    @Published var autoStartOnPower = false
    @Published var smartStopMode: UInt8 = 0
    @Published var rgbEffect: BS3RGBEffect = .staticSingle
    @Published var rgbColor = Color(red: 0, green: 0.45, blue: 1)
    @Published var rgbBrightness = 80.0
    @Published var rgbSpeed = 50.0
    @Published var fanAccelerationLevel: UInt8
    @Published var launchAtLoginEnabled = false
    @Published var launchAtLoginRequiresApproval = false
    @Published var launchAtLoginStatusMessage: String?
    @Published var isUpdatingLaunchAtLogin = false

    let client = BS3DeviceClient()

    private var fanUpdatePending = false
    private var lastFixedFanMode: BS3FanMode = .gear1
    private var lightingWorkItem: DispatchWorkItem?
    private var lightingUpdatePending = false
    private var applicationActivityCancellable: AnyCancellable?
    private var launchAtLoginMigrationError: String?

    init() {
        let savedLevel = UserDefaults.standard.object(forKey: "BS3FanAccelerationLevel") as? NSNumber
        fanAccelerationLevel = UInt8(clamping: savedLevel?.intValue ?? 4)
        migrateLegacyLaunchAtLoginRegistration()
        refreshLaunchAtLoginStatus()
        applicationActivityCancellable = NotificationCenter.default.publisher(
            for: NSApplication.didBecomeActiveNotification
        ).sink { [weak self] _ in
            self?.refreshLaunchAtLoginStatus()
        }

        client.onStateChanged = { [weak self] state in
            DispatchQueue.main.async {
                guard let self else { return }
                self.state = state
                if !state.connected {
                    self.fanUpdatePending = false
                }
                if !self.fanUpdatePending {
                    self.syncFanControls(from: state)
                }
                if !self.lightingUpdatePending {
                    self.rgbEnabled = state.rgbEnabled
                }
                self.gearLightEnabled = state.gearLightEnabled
                self.autoStartOnPower = state.autoStartOnPower
                self.smartStopMode = state.smartStopMode
                self.statusMessage = state.connected
                    ? "已通过\(self.transportName(state.transport))连接"
                    : "请通过 USB 连接，或先在系统蓝牙设置中配对"
            }
        }
        client.onEndpointsChanged = { [weak self] endpoints, selected in
            DispatchQueue.main.async {
                self?.endpoints = endpoints
                self?.selectedEndpointID = selected
            }
        }
        client.onBusyChanged = { [weak self] busy in
            DispatchQueue.main.async { self?.isBusy = busy }
        }
        client.onLog = { message in
            #if DEBUG
            print("[BS3] \(message)")
            #endif
        }

        do {
            try client.start()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    deinit {
        lightingWorkItem?.cancel()
        client.stop()
    }

    var maximumRPM: UInt16 { state.maximumRPM }

    var currentGearText: String {
        guard state.fanMode != .smart else { return "智能变频" }
        return "\(gearName(state.fanMode)) Lv\(closestLevel(for: state.fanMode, speed: state.targetRPM))"
    }

    func gearName(_ mode: BS3FanMode) -> String {
        switch mode {
        case .smart: return "智能变频"
        case .gear1: return "静音"
        case .gear2: return "标准"
        case .gear3: return "强劲"
        case .gear4: return "超频"
        }
    }

    func gearOptions(_ mode: BS3FanMode) -> [UInt16] {
        switch mode {
        case .smart: return []
        case .gear1: return [1300, 1700, 1900]
        case .gear2: return [2100, 2400, 2700]
        case .gear3: return [2800, 3000, 3300]
        case .gear4: return [3500, 3700, 4000]
        }
    }

    func gearLevel(_ mode: BS3FanMode) -> Int {
        guard mode != .smart else { return 1 }
        return gearLevels[Int(mode.rawValue) - 1]
    }

    func gearSpeed(_ mode: BS3FanMode) -> UInt16 {
        let options = gearOptions(mode)
        guard !options.isEmpty else { return 0 }
        return options[min(max(gearLevel(mode), 1), options.count) - 1]
    }

    func isFanModeAvailable(_ mode: BS3FanMode) -> Bool {
        state.supportsFanMode(mode)
    }

    func selectEndpoint(_ id: UInt) {
        client.selectEndpoint(id: id)
    }

    func refresh() {
        errorMessage = nil
        client.refresh { [weak self] result in self?.handle(result) }
    }

    func selectCoolingMode(smart: Bool) {
        if smart {
            guard selectedFanMode != .smart else { return }
            fanUpdatePending = true
            selectedFanMode = .smart
            client.setFanMode(.smart, rpm: 0) { [weak self] result in
                self?.finishFanUpdate(result, mode: .smart)
            }
        } else {
            let fallback = BS3FanMode(rawValue: min(lastFixedFanMode.rawValue, state.maximumGearNumber)) ?? .gear1
            selectGear(fallback)
        }
    }

    func selectGear(_ mode: BS3FanMode) {
        guard mode != .smart, isFanModeAvailable(mode) else { return }
        applyGear(mode, speed: min(gearSpeed(mode), maximumRPM))
    }

    func selectGearLevel(_ mode: BS3FanMode, level: Int) {
        guard mode != .smart, isFanModeAvailable(mode) else { return }
        let index = Int(mode.rawValue) - 1
        gearLevels[index] = min(max(level, 1), 3)
        applyGear(mode, speed: min(gearSpeed(mode), maximumRPM))
    }

    func setLightingEffect(_ effect: BS3RGBEffect?) {
        lightingWorkItem?.cancel()
        guard let effect else {
            rgbEnabled = false
            lightingUpdatePending = true
            client.setRGBLight(false) { [weak self] result in
                self?.finishLightingUpdate(result, enabled: false)
            }
            return
        }
        rgbEffect = effect
        rgbEnabled = true
        scheduleRGBUpdate(delay: 0)
    }

    func updateRGBColor(_ color: Color) {
        rgbColor = color
        scheduleRGBUpdate()
    }

    func updateRGBBrightness(_ value: Double) {
        rgbBrightness = value
        scheduleRGBUpdate()
    }

    func updateRGBSpeed(_ value: Double) {
        rgbSpeed = value
        scheduleRGBUpdate()
    }

    func setGearLightEnabled(_ enabled: Bool) {
        gearLightEnabled = enabled
        client.setGearLight(enabled) { [weak self] result in self?.handle(result) }
    }

    func setAutoStartOnPower(_ enabled: Bool) {
        let previous = autoStartOnPower
        autoStartOnPower = enabled
        client.setAutoStartOnPower(enabled) { [weak self] result in
            self?.finishSettingUpdate(result, revert: { self?.autoStartOnPower = previous })
        }
    }

    func setSmartStopMode(_ mode: UInt8) {
        let previous = smartStopMode
        smartStopMode = mode
        client.setSmartStopMode(mode) { [weak self] result in
            self?.finishSettingUpdate(result, revert: { self?.smartStopMode = previous })
        }
    }

    func setFanAccelerationLevel(_ displayedLevel: UInt8) {
        let previous = fanAccelerationLevel
        let level = min(max(displayedLevel, 1), 4)
        fanAccelerationLevel = level
        client.setFanAccelerationLevel(level - 1) { [weak self] result in
            DispatchQueue.main.async {
                guard let self else { return }
                switch result {
                case .success:
                    UserDefaults.standard.set(Int(level), forKey: "BS3FanAccelerationLevel")
                    self.errorMessage = nil
                case .failure(let error):
                    self.fanAccelerationLevel = previous
                    self.errorMessage = error.localizedDescription
                }
            }
        }
    }

    func refreshLaunchAtLoginStatus() {
        switch loginItemService.status {
        case .enabled:
            launchAtLoginEnabled = true
            launchAtLoginRequiresApproval = false
            launchAtLoginStatusMessage = nil
        case .requiresApproval:
            launchAtLoginEnabled = false
            launchAtLoginRequiresApproval = true
            launchAtLoginStatusMessage = "需要在系统设置的“登录项与扩展”中允许此应用"
        case .notRegistered, .notFound:
            if SMAppService.mainApp.status == .enabled {
                launchAtLoginEnabled = true
                launchAtLoginRequiresApproval = false
                launchAtLoginStatusMessage = launchAtLoginMigrationError
                    ?? "当前仍在使用旧登录项；关闭后重新开启可切换为仅菜单栏启动"
            } else {
                launchAtLoginEnabled = false
                launchAtLoginRequiresApproval = false
                launchAtLoginStatusMessage = launchAtLoginMigrationError
            }
        @unknown default:
            launchAtLoginEnabled = false
            launchAtLoginRequiresApproval = false
            launchAtLoginStatusMessage = nil
        }
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        guard !isUpdatingLaunchAtLogin else { return }
        isUpdatingLaunchAtLogin = true
        launchAtLoginStatusMessage = nil

        do {
            let service = loginItemService
            if enabled {
                try registerLoginItemIfNeeded()
                try unregisterLegacyLoginItemIfNeeded()
            } else {
                if service.status != .notRegistered && service.status != .notFound {
                    try service.unregister()
                }
                try unregisterLegacyLoginItemIfNeeded()
                UserDefaults.standard.removeObject(forKey: loginHelperRegistrationPathKey)
            }

            refreshLaunchAtLoginStatus()
            if enabled && launchAtLoginRequiresApproval {
                SMAppService.openSystemSettingsLoginItems()
            }
        } catch {
            refreshLaunchAtLoginStatus()
            launchAtLoginStatusMessage = "无法更新登录项：\(error.localizedDescription)"
            errorMessage = launchAtLoginStatusMessage
        }

        isUpdatingLaunchAtLogin = false
    }

    func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    private var loginItemService: SMAppService {
        SMAppService.loginItem(identifier: loginHelperIdentifier)
    }

    private func migrateLegacyLaunchAtLoginRegistration() {
        let legacyService = SMAppService.mainApp
        let helperService = loginItemService
        let registeredPath = UserDefaults.standard.string(forKey: loginHelperRegistrationPathKey)
        let helperNeedsPathRefresh = helperService.status == .enabled
            && registeredPath != currentAppBundlePath
        let legacyNeedsMigration = legacyService.status == .enabled
            || legacyService.status == .requiresApproval
        guard helperNeedsPathRefresh || legacyNeedsMigration else {
            return
        }

        do {
            try registerLoginItemIfNeeded()
            if legacyNeedsMigration {
                try legacyService.unregister()
            }
            launchAtLoginMigrationError = nil
        } catch {
            launchAtLoginMigrationError = "迁移登录项失败：\(error.localizedDescription)"
        }
    }

    private var currentAppBundlePath: String {
        Bundle.main.bundleURL.standardizedFileURL.path
    }

    private func registerLoginItemIfNeeded() throws {
        let service = loginItemService
        let registeredPath = UserDefaults.standard.string(forKey: loginHelperRegistrationPathKey)

        if service.status == .enabled && registeredPath != currentAppBundlePath {
            try service.unregister()
        }

        switch service.status {
        case .enabled:
            break
        case .requiresApproval:
            SMAppService.openSystemSettingsLoginItems()
        case .notRegistered, .notFound:
            try service.register()
        @unknown default:
            try service.register()
        }

        UserDefaults.standard.set(currentAppBundlePath, forKey: loginHelperRegistrationPathKey)
    }

    private func unregisterLegacyLoginItemIfNeeded() throws {
        let legacyService = SMAppService.mainApp
        if legacyService.status != .notRegistered && legacyService.status != .notFound {
            try legacyService.unregister()
        }
    }

    private func applyGear(_ mode: BS3FanMode, speed: UInt16) {
        errorMessage = nil
        selectedFanMode = mode
        lastFixedFanMode = mode
        fanUpdatePending = true
        client.setFanMode(mode, rpm: speed) { [weak self] result in
            self?.finishFanUpdate(result, mode: mode)
        }
    }

    private func scheduleRGBUpdate(delay: TimeInterval = 0.2) {
        lightingWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in self?.applyRGB() }
        lightingWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: workItem)
    }

    private func applyRGB() {
        errorMessage = nil
        lightingUpdatePending = true
        let nsColor = NSColor(rgbColor).usingColorSpace(.deviceRGB) ?? .systemBlue
        let color = BS3RGBColor(
            red: UInt8(clamping: Int(nsColor.redComponent * 255)),
            green: UInt8(clamping: Int(nsColor.greenComponent * 255)),
            blue: UInt8(clamping: Int(nsColor.blueComponent * 255))
        )
        client.setRGB(
            effect: rgbEffect,
            color: color,
            brightness: UInt8(clamping: Int(rgbBrightness)),
            speed: UInt8(clamping: Int(rgbSpeed))
        ) { [weak self] result in self?.finishLightingUpdate(result, enabled: true) }
    }

    private func finishLightingUpdate<T>(_ result: Result<T, Error>, enabled: Bool) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.lightingUpdatePending = false
            switch result {
            case .success:
                self.rgbEnabled = enabled
                self.errorMessage = nil
            case .failure(let error):
                self.rgbEnabled = self.state.rgbEnabled
                self.errorMessage = error.localizedDescription
            }
        }
    }

    private func finishSettingUpdate<T>(_ result: Result<T, Error>, revert: @escaping () -> Void) {
        DispatchQueue.main.async { [weak self] in
            switch result {
            case .success:
                self?.errorMessage = nil
            case .failure(let error):
                revert()
                self?.errorMessage = error.localizedDescription
            }
        }
    }

    private func finishFanUpdate<T>(_ result: Result<T, Error>, mode: BS3FanMode) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.fanUpdatePending = false
            switch result {
            case .success:
                self.selectedFanMode = mode
                self.errorMessage = nil
            case .failure(let error):
                self.syncFanControls(from: self.state)
                self.errorMessage = error.localizedDescription
            }
        }
    }

    private func handle<T>(_ result: Result<T, Error>) {
        DispatchQueue.main.async { [weak self] in
            switch result {
            case .success:
                self?.errorMessage = nil
            case .failure(let error):
                self?.errorMessage = error.localizedDescription
            }
        }
    }

    private func syncFanControls(from state: BS3DeviceState) {
        selectedFanMode = state.fanMode
        if state.fanMode != .smart {
            lastFixedFanMode = state.fanMode
        }
        for index in gearLevels.indices where state.gearSpeeds.indices.contains(index) {
            guard let mode = BS3FanMode(rawValue: UInt8(index + 1)) else { continue }
            gearLevels[index] = closestLevel(for: mode, speed: state.gearSpeeds[index])
        }
    }

    private func closestLevel(for mode: BS3FanMode, speed: UInt16) -> Int {
        let options = gearOptions(mode)
        guard !options.isEmpty else { return 1 }
        return options.enumerated().min {
            abs(Int($0.element) - Int(speed)) < abs(Int($1.element) - Int(speed))
        }.map { $0.offset + 1 } ?? 1
    }

    private func transportName(_ transport: String) -> String {
        transport.localizedCaseInsensitiveContains("Bluetooth") ? "蓝牙" : transport
    }
}
