import AppKit
import BS3Core
import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var updater = AppUpdateController.shared

    private let pageBackground = Color(red: 0.051, green: 0.059, blue: 0.071)
    private let panelBackground = Color(red: 0.075, green: 0.084, blue: 0.10)
    private let lineColor = Color.white.opacity(0.10)
    private let gears: [BS3FanMode] = [.gear1, .gear2, .gear3, .gear4]

    var body: some View {
        ZStack {
            pageBackground.ignoresSafeArea()

            ScrollView([.vertical, .horizontal]) {
                VStack(spacing: 0) {
                    hero

                    if let error = model.errorMessage {
                        errorBanner(error)
                            .padding(.horizontal, 24)
                            .padding(.top, 14)
                    }

                    configurationArea
                }
                .frame(minWidth: 980, minHeight: 720, alignment: .top)
            }
        }
        .preferredColorScheme(.dark)
        #if DEBUG
        .task {
            guard let path = ProcessInfo.processInfo.environment["BS3_SNAPSHOT_PATH"] else { return }
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            writeDebugSnapshot(to: path)
        }
        #endif
    }

    private var hero: some View {
        ZStack {
            LinearGradient(
                colors: [Color(red: 0.10, green: 0.115, blue: 0.13), pageBackground],
                startPoint: .top,
                endPoint: .bottom
            )

            Ellipse()
                .fill(Color.blue.opacity(0.28))
                .frame(width: 560, height: 90)
                .blur(radius: 45)
                .offset(y: 116)

            productImage
                .frame(width: 500, height: 245)
                .offset(y: 2)

            VStack {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 9) {
                            Text("BS3 Pro")
                                .font(.system(size: 24, weight: .semibold, design: .rounded))
                            Circle()
                                .fill(model.state.connected ? Color.green : Color.gray)
                                .frame(width: 8, height: 8)
                        }
                        Text(model.statusMessage)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    if model.endpoints.count > 1 {
                        Picker("连接", selection: Binding(
                            get: { model.selectedEndpointID ?? model.endpoints.first?.id ?? 0 },
                            set: { model.selectEndpoint($0) }
                        )) {
                            ForEach(model.endpoints) { endpoint in
                                Text(endpoint.transport.localizedCaseInsensitiveContains("Bluetooth") ? "蓝牙" : endpoint.transport)
                                    .tag(endpoint.id)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 90)
                    }

                    Button { model.refresh() } label: {
                        Image(systemName: "arrow.clockwise")
                            .frame(width: 28, height: 24)
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .disabled(!model.state.connected || model.isBusy)

                    VStack(alignment: .trailing, spacing: 5) {
                        Text("最大超频转速")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        Text("\(model.maximumRPM) rpm")
                            .font(.system(size: 25, weight: .medium, design: .rounded))
                            .foregroundStyle(Color.blue)
                            .monospacedDigit()
                    }
                    .frame(width: 150, alignment: .trailing)
                }
                .padding(.horizontal, 26)
                .padding(.top, 20)

                Spacer()

                HStack(spacing: 130) {
                    metric("当前转速", "\(model.state.currentRPM) RPM")
                    metric("当前档位", model.currentGearText)
                }
                .padding(.bottom, 18)
            }
        }
        .frame(height: 340)
        .clipped()
    }

    private var productImage: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 38, style: .continuous)
                .fill(Color(red: 0.09, green: 0.10, blue: 0.12))
                .overlay(
                    RoundedRectangle(cornerRadius: 38, style: .continuous)
                        .stroke(Color.white.opacity(0.62), lineWidth: 2)
                )
                .frame(width: 420, height: 205)

            HStack(spacing: 106) {
                ventBank
                ventBank
            }

            ZStack {
                Circle()
                    .fill(Color(red: 0.075, green: 0.08, blue: 0.095))
                    .overlay(Circle().stroke(Color.white.opacity(0.40), lineWidth: 1.5))
                    .frame(width: 135, height: 135)
                Circle()
                    .stroke(Color.blue.opacity(0.45), lineWidth: 3)
                    .frame(width: 104, height: 104)
                Image(systemName: "fanblades.fill")
                    .font(.system(size: 54, weight: .light))
                    .foregroundStyle(Color.blue.opacity(0.82))
            }
        }
        .shadow(color: Color.blue.opacity(0.32), radius: 22)
    }

    private var ventBank: some View {
        HStack(spacing: 9) {
            ForEach(0..<2, id: \.self) { _ in
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [Color.blue.opacity(0.78), Color.indigo.opacity(0.28)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: 18, height: 92)
            }
        }
    }

    #if DEBUG
    @MainActor
    private func writeDebugSnapshot(to path: String) {
        guard let view = NSApplication.shared.windows.first(where: { $0.isVisible })?.contentView else { return }
        view.layoutSubtreeIfNeeded()
        if URL(fileURLWithPath: path).pathExtension.lowercased() == "pdf" {
            try? view.dataWithPDF(inside: view.bounds).write(to: URL(fileURLWithPath: path))
            NSApplication.shared.terminate(nil)
            return
        }
        guard let representation = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: representation)
        guard let data = representation.representation(using: .png, properties: [:]) else { return }
        try? data.write(to: URL(fileURLWithPath: path))
        NSApplication.shared.terminate(nil)
    }
    #endif

    private func metric(_ title: String, _ value: String) -> some View {
        VStack(spacing: 6) {
            Text(title)
                .font(.callout)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 22, weight: .medium, design: .rounded))
                .foregroundStyle(Color.blue)
                .monospacedDigit()
        }
        .frame(width: 180)
    }

    private var configurationArea: some View {
        ZStack {
            HStack(alignment: .top, spacing: 28) {
                coolingColumn
                    .frame(width: 360, alignment: .topLeading)

                columnDivider

                lightingColumn
                    .frame(width: 240, alignment: .topLeading)

                columnDivider

                ScrollView(.vertical) {
                    functionColumn
                        .padding(.trailing, 8)
                }
                .scrollIndicators(.automatic)
                .frame(width: 233, height: 357, alignment: .topLeading)
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 24)
            .frame(maxWidth: .infinity, minHeight: 405, alignment: .top)

            if !model.state.connected || !model.state.isPoweredOn {
                Color.black.opacity(0.72)
                    .overlay {
                        VStack(spacing: 13) {
                            Image(systemName: "power.circle")
                                .font(.system(size: 38, weight: .light))
                            Text(model.state.connected ? "设备已待机，请按开机键重连" : "尚未连接 BS3 Pro")
                                .font(.headline)
                        }
                        .foregroundStyle(.secondary)
                    }
            }
        }
        .background(panelBackground)
    }

    private var columnDivider: some View {
        Rectangle()
            .fill(
                LinearGradient(
                    colors: [.clear, lineColor, lineColor, .clear],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .frame(width: 1, height: 350)
    }

    private var coolingColumn: some View {
        VStack(alignment: .leading, spacing: 18) {
            sectionTitle("散热模式", systemImage: "wind")

            HStack(spacing: 4) {
                modeButton("智能变频", active: model.selectedFanMode == .smart) {
                    model.selectCoolingMode(smart: true)
                }
                modeButton("固定转速", active: model.selectedFanMode != .smart) {
                    model.selectCoolingMode(smart: false)
                }
            }
            .padding(4)
            .frame(height: 38)
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(lineColor))

            if model.selectedFanMode == .smart {
                smartModePanel
            } else {
                fixedModePanel
            }
        }
        .disabled(!model.state.connected || model.isBusy)
    }

    private func modeButton(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 14, weight: active ? .semibold : .regular))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(active ? Color.white.opacity(0.10) : .clear)
                .clipShape(RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .foregroundStyle(active ? Color.white : Color.secondary)
    }

    private var smartModePanel: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("智能变频模式")
                .font(.callout)
                .foregroundStyle(.secondary)

            HStack(spacing: 14) {
                Image(systemName: "gauge.with.dots.needle.50percent")
                    .font(.system(size: 34, weight: .light))
                    .foregroundStyle(Color.blue)
                VStack(alignment: .leading, spacing: 5) {
                    Text("自动调节转速")
                        .font(.headline)
                    Text("散热器根据当前智能策略运行。切换到固定转速可手动选择档位与等级。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(16)
            .background(Color.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
        }
    }

    private var fixedModePanel: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("固定模式下转速设置")
                .font(.callout)
                .foregroundStyle(.secondary)

            HStack(spacing: 10) {
                ForEach(gears) { mode in
                    gearCard(mode)
                }
            }

            ZStack {
                Capsule()
                    .fill(Color.white.opacity(0.08))
                    .frame(height: 5)
                    .offset(y: -10)

                HStack(spacing: 2) {
                    ForEach(gears) { mode in
                        levelGroup(mode)
                    }
                }
            }

            if model.state.maximumGearNumber < 4 {
                Label(
                    "当前供电仅开放 1～\(model.state.maximumGearNumber) 档，提升供电功率可解锁更高档位",
                    systemImage: "bolt.trianglebadge.exclamationmark"
                )
                .font(.caption)
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func gearCard(_ mode: BS3FanMode) -> some View {
        let color = gearColor(mode)
        let active = model.selectedFanMode == mode
        let available = model.isFanModeAvailable(mode)

        return VStack(spacing: 7) {
            Button { model.selectGear(mode) } label: {
                Text(model.gearName(mode))
                    .font(.system(size: 14, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(active ? color : .clear)
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(color, lineWidth: active ? 2 : 1.5))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            .buttonStyle(.plain)

            Text("\(model.gearSpeed(mode)) RPM")
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(available ? color : Color.secondary)
        }
        .frame(maxWidth: .infinity)
        .opacity(available ? 1 : 0.35)
        .disabled(!available)
        .help(available ? "点击后立即应用" : "当前供电功率不足")
    }

    private func levelGroup(_ mode: BS3FanMode) -> some View {
        let activeLevel = model.gearLevel(mode)
        let color = gearColor(mode)
        let available = model.isFanModeAvailable(mode)

        return VStack(spacing: 7) {
            HStack(spacing: 3) {
                ForEach(1...3, id: \.self) { level in
                    Button { model.selectGearLevel(mode, level: level) } label: {
                        Circle()
                            .fill(level == activeLevel ? color : Color(red: 0.23, green: 0.23, blue: 0.23))
                            .overlay(Circle().stroke(level == activeLevel ? Color.white : lineColor, lineWidth: level == activeLevel ? 3 : 1))
                            .frame(width: level == activeLevel ? 19 : 13, height: level == activeLevel ? 19 : 13)
                            .frame(width: 22, height: 22)
                    }
                    .buttonStyle(.plain)
                }
            }
            Text("Lv\(activeLevel)")
                .font(.caption2)
                .foregroundStyle(color)
        }
        .frame(maxWidth: .infinity)
        .opacity(available ? 1 : 0.30)
        .disabled(!available)
    }

    private var lightingColumn: some View {
        VStack(alignment: .leading, spacing: 18) {
            sectionTitle("灯效设置", systemImage: "lightbulb.led")

            settingLabel("灯光模式")
            Picker("灯光模式", selection: Binding<BS3RGBEffect?>(
                get: { model.rgbEnabled ? model.rgbEffect : nil },
                set: { model.setLightingEffect($0) }
            )) {
                Text("关闭").tag(BS3RGBEffect?.none)
                ForEach(BS3RGBEffect.allCases) { effect in
                    Text(effectName(effect)).tag(Optional(effect))
                }
            }
            .labelsHidden()
            .frame(maxWidth: .infinity)

            if model.rgbEnabled {
                settingLabel("颜色设置")
                ColorPicker("颜色", selection: Binding(
                    get: { model.rgbColor },
                    set: { model.updateRGBColor($0) }
                ), supportsOpacity: false)
                .labelsHidden()

                valueSlider(
                    title: "亮度",
                    value: Binding(get: { model.rgbBrightness }, set: { model.updateRGBBrightness($0) }),
                    range: 0...100,
                    step: 5
                )

                if model.rgbEffect != .staticSingle {
                    valueSlider(
                        title: "速度",
                        value: Binding(get: { model.rgbSpeed }, set: { model.updateRGBSpeed($0) }),
                        range: 10...100,
                        step: 10
                    )
                }
            }
        }
        .disabled(!model.state.connected || model.isBusy)
    }

    private var functionColumn: some View {
        VStack(alignment: .leading, spacing: 18) {
            sectionTitle("功能设置", systemImage: "gearshape")

            Group {
                settingLabel("智能启停")
                Picker("智能启停", selection: Binding(
                    get: { model.smartStopMode },
                    set: { model.setSmartStopMode($0) }
                )) {
                    Text("关闭").tag(UInt8(0))
                    Text("即时运行").tag(UInt8(1))
                    Text("延迟运行").tag(UInt8(2))
                }
                .labelsHidden()

                settingsToggle("档位灯显示", isOn: Binding(
                    get: { model.gearLightEnabled },
                    set: { model.setGearLightEnabled($0) }
                ))

                settingsToggle("通电自启", isOn: Binding(
                    get: { model.autoStartOnPower },
                    set: { model.setAutoStartOnPower($0) }
                ))

                settingLabel("风扇加速度等级")
                HStack(spacing: 6) {
                    ForEach(1...4, id: \.self) { level in
                        Button("\(level)") {
                            model.setFanAccelerationLevel(UInt8(level))
                        }
                        .buttonStyle(.plain)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(model.fanAccelerationLevel == UInt8(level) ? Color.blue.opacity(0.28) : .clear)
                        .overlay(
                            RoundedRectangle(cornerRadius: 7)
                                .stroke(model.fanAccelerationLevel == UInt8(level) ? Color.blue : lineColor)
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 7))
                    }
                }
            }
            .disabled(!model.state.connected || model.isBusy)

            Divider()

            settingsToggle("随 macOS 登录启动", isOn: Binding(
                get: { model.launchAtLoginEnabled },
                set: { model.setLaunchAtLogin($0) }
            ))
            .disabled(model.isUpdatingLaunchAtLogin)

            Text("登录启动时仅驻留菜单栏，不显示主窗口或 Dock 图标")
                .font(.caption)
                .foregroundStyle(.tertiary)

            if let message = model.launchAtLoginStatusMessage {
                VStack(alignment: .leading, spacing: 6) {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.orange)
                    if model.launchAtLoginRequiresApproval {
                        Button("打开登录项设置") {
                            model.openLoginItemsSettings()
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }

            Divider()

            settingsToggle("自动检查 GitHub 更新", isOn: Binding(
                get: { updater.automaticallyChecksForUpdates },
                set: { updater.setAutomaticallyChecksForUpdates($0) }
            ))

            if let release = updater.availableRelease {
                Button("下载并安装 \(release.tagName)") {
                    updater.installAvailableUpdate()
                }
                .buttonStyle(.borderedProminent)
                .disabled(updater.isInstalling)

                Button("查看发布说明") {
                    updater.openReleasePage()
                }
                .buttonStyle(.borderless)
            } else {
                Button(updater.isChecking ? "正在检查更新…" : "立即检查更新") {
                    updater.checkForUpdates()
                }
                .buttonStyle(.borderless)
                .disabled(updater.isChecking || updater.isInstalling)
            }

            Text(updater.statusMessage)
                .font(.caption)
                .foregroundStyle(
                    updater.statusMessage.hasPrefix("更新失败")
                        || updater.statusMessage.hasPrefix("检查更新失败")
                        ? Color.orange
                        : Color.secondary
                )

            Spacer(minLength: 10)

            VStack(alignment: .leading, spacing: 4) {
                Text("固件 \(model.state.firmwareVersion)")
                Text(model.state.macAddress)
                Text(powerDescription)
            }
            .font(.caption)
            .foregroundStyle(.tertiary)
        }
    }

    private func sectionTitle(_ title: String, systemImage: String) -> some View {
        Label(title, systemImage: systemImage)
            .font(.system(size: 16, weight: .medium))
            .foregroundStyle(.white)
    }

    private func settingLabel(_ title: String) -> some View {
        Text(title)
            .font(.callout)
            .foregroundStyle(.secondary)
    }

    private func settingsToggle(_ title: String, isOn: Binding<Bool>) -> some View {
        Toggle(title, isOn: isOn)
            .toggleStyle(.switch)
    }

    private func valueSlider(
        title: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        step: Double
    ) -> some View {
        VStack(spacing: 6) {
            HStack {
                settingLabel(title)
                Spacer()
                Text("\(Int(value.wrappedValue))%")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Slider(value: value, in: range, step: step)
        }
    }

    private func gearColor(_ mode: BS3FanMode) -> Color {
        switch mode {
        case .smart: return .blue
        case .gear1: return Color(red: 0.063, green: 0.725, blue: 0.506)
        case .gear2: return Color(red: 0.231, green: 0.510, blue: 0.965)
        case .gear3: return Color(red: 0.659, green: 0.333, blue: 0.969)
        case .gear4: return Color(red: 0.976, green: 0.451, blue: 0.086)
        }
    }

    private func effectName(_ effect: BS3RGBEffect) -> String {
        switch effect {
        case .staticSingle: return "单色常亮"
        case .breathing: return "呼吸"
        case .rainbow: return "彩虹"
        case .wave: return "波浪"
        case .flash: return "闪烁"
        case .streaming: return "流光"
        }
    }

    private var powerDescription: String {
        switch model.state.vbusStatus {
        case 3: return "供电：PD · 四档可用"
        case 2: return "供电：QC · 三档可用"
        default: return "供电：5V · 两档可用"
        }
    }

    private func errorBanner(_ error: String) -> some View {
        HStack {
            Image(systemName: "exclamationmark.triangle.fill")
            Text(error)
            Spacer()
            Button { model.errorMessage = nil } label: { Image(systemName: "xmark") }
                .buttonStyle(.plain)
        }
        .foregroundStyle(.orange)
        .padding(11)
        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 9))
    }
}
