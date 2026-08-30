import BS3Core
import Foundation

private func usage() -> Never {
    print("""
    Usage:
      bs3ctl info
      bs3ctl fan <rpm>
      bs3ctl gear <1-4> [rpm]
      bs3ctl smart
      bs3ctl light <on|off>
      bs3ctl gear-light <on|off>
      bs3ctl auto-start <on|off>
      bs3ctl smart-stop <off|immediate|delayed>
      bs3ctl acceleration <1-4>
      bs3ctl rgb <#RRGGBB> [static|breathing|rainbow|wave|flash|streaming] [brightness] [speed]

    Bluetooth devices must first be paired in macOS System Settings.
    """)
    exit(2)
}

private final class Runner {
    let client = BS3DeviceClient()
    let arguments: [String]
    var actionStarted = false
    var finished = false

    init(arguments: [String]) {
        self.arguments = arguments
    }

    func run() {
        client.onLog = { message in
            if ProcessInfo.processInfo.environment["BS3_DEBUG"] == "1" {
                FileHandle.standardError.write(Data("\(message)\n".utf8))
            }
        }
        client.onEndpointsChanged = { [weak self] endpoints, selected in
            guard let self, selected != nil, !endpoints.isEmpty, !self.actionStarted else { return }
            self.actionStarted = true
            self.performAction()
        }

        do {
            try client.start()
        } catch {
            fail(error)
        }

        Timer.scheduledTimer(withTimeInterval: 8, repeats: false) { [weak self] _ in
            guard let self, !self.finished else { return }
            self.fail(BS3ClientError.commandTimedOut("Device discovery"))
        }
        RunLoop.main.run()
    }

    private func performAction() {
        guard let command = arguments.first else { usage() }
        switch command {
        case "info":
            client.refresh { [weak self] result in
                guard let self else { return }
                switch result {
                case .success: self.printInfoAndExit()
                case .failure(let error): self.fail(error)
                }
            }
        case "fan":
            guard arguments.count == 2, let rpm = UInt16(arguments[1]) else { usage() }
            let mode = client.state.fanMode == .smart ? BS3FanMode.gear1 : client.state.fanMode
            client.setFanMode(mode, rpm: rpm) { [weak self] in self?.finish($0, message: "Fan target set to \(rpm) RPM") }
        case "gear":
            guard arguments.count == 2 || arguments.count == 3,
                  let number = UInt8(arguments[1]),
                  let mode = BS3FanMode(rawValue: number), mode != .smart else { usage() }
            let fallback = client.state.gearSpeeds[Int(number) - 1]
            let rpm = arguments.count == 3 ? UInt16(arguments[2]) ?? fallback : fallback
            client.setFanMode(mode, rpm: rpm) { [weak self] in self?.finish($0, message: "\(mode.description) set to \(rpm) RPM") }
        case "smart":
            client.setFanMode(.smart, rpm: 0) { [weak self] in self?.finish($0, message: "Smart fan mode enabled") }
        case "light", "gear-light":
            guard arguments.count == 2, ["on", "off"].contains(arguments[1]) else { usage() }
            let enabled = arguments[1] == "on"
            let completion: BS3DeviceClient.Completion = { [weak self] in
                self?.finish($0, message: "\(command) \(enabled ? "enabled" : "disabled")")
            }
            if command == "light" {
                client.setRGBLight(enabled, completion: completion)
            } else {
                client.setGearLight(enabled, completion: completion)
            }
        case "auto-start":
            guard arguments.count == 2, ["on", "off"].contains(arguments[1]) else { usage() }
            let enabled = arguments[1] == "on"
            client.setAutoStartOnPower(enabled) { [weak self] in
                self?.finish($0, message: "power-on start \(enabled ? "enabled" : "disabled")")
            }
        case "smart-stop":
            guard arguments.count == 2,
                  let mode = ["off": UInt8(0), "immediate": UInt8(1), "delayed": UInt8(2)][arguments[1]] else { usage() }
            let modeName = arguments[1]
            client.setSmartStopMode(mode) { [weak self] in
                self?.finish($0, message: "intelligent start/stop set to \(modeName)")
            }
        case "acceleration":
            guard arguments.count == 2,
                  let level = UInt8(arguments[1]), (1...4).contains(level) else { usage() }
            client.setFanAccelerationLevel(level - 1) { [weak self] in
                self?.finish($0, message: "fan acceleration set to level \(level)")
            }
        case "rgb":
            guard arguments.count >= 2, let color = BS3RGBColor(hex: arguments[1]) else { usage() }
            let effectName = arguments.count > 2 ? arguments[2] : "static"
            let effect: BS3RGBEffect
            switch effectName {
            case "static": effect = .staticSingle
            case "breathing": effect = .breathing
            case "rainbow": effect = .rainbow
            case "wave": effect = .wave
            case "flash": effect = .flash
            case "streaming": effect = .streaming
            default: usage()
            }
            let brightness = arguments.count > 3 ? UInt8(arguments[3]) ?? 80 : 80
            let speed = arguments.count > 4 ? UInt8(arguments[4]) ?? 50 : 50
            client.setRGB(effect: effect, color: color, brightness: brightness, speed: speed) { [weak self] result in
                switch result {
                case .success: self?.succeed("RGB effect applied")
                case .failure(let error): self?.fail(error)
                }
            }
        default:
            usage()
        }
    }

    private func printInfoAndExit() {
        let state = client.state
        print("Device:       Flydigi BS3 Pro")
        print("Connection:   \(state.transport)")
        print("Firmware:     \(state.firmwareVersion)")
        print("MAC:          \(state.macAddress)")
        print("UUID:         \(state.uuid)")
        print("Fan mode:     \(state.fanMode.description)")
        print("Fan speed:    \(state.currentRPM) RPM (target \(state.targetRPM))")
        print("Gear speeds:  \(state.gearSpeeds.map(String.init).joined(separator: ", ")) RPM")
        print("RGB:          \(state.rgbEnabled ? "on" : "off")")
        succeed(nil)
    }

    private func finish(_ result: Result<BS3Frame, Error>, message: String) {
        switch result {
        case .success: succeed(message)
        case .failure(let error): fail(error)
        }
    }

    private func succeed(_ message: String?) {
        if let message { print(message) }
        finished = true
        client.stop()
        exit(0)
    }

    private func fail(_ error: Error) -> Never {
        finished = true
        FileHandle.standardError.write(Data("Error: \(error.localizedDescription)\n".utf8))
        client.stop()
        exit(1)
    }
}

let arguments = Array(CommandLine.arguments.dropFirst())
guard !arguments.isEmpty else { usage() }
private let runner = Runner(arguments: arguments)
runner.run()
