import Foundation

public enum BS3ProtocolError: LocalizedError, Equatable {
    case payloadTooLarge(Int)
    case invalidFrame

    public var errorDescription: String? {
        switch self {
        case .payloadTooLarge(let count):
            return "Payload is too large for a BS3 HID report (\(count) bytes)."
        case .invalidFrame:
            return "The cooler returned an invalid protocol frame."
        }
    }
}

public struct BS3Command: Equatable {
    public let id: UInt8
    public let payload: [UInt8]
    public let name: String

    public init(id: UInt8, payload: [UInt8] = [], name: String) {
        self.id = id
        self.payload = payload
        self.name = name
    }
}

public struct BS3Frame: Equatable {
    public let commandID: UInt8
    public let payload: [UInt8]
    public let bytes: [UInt8]
    public let checksumIsValid: Bool

    public init(commandID: UInt8, payload: [UInt8], bytes: [UInt8], checksumIsValid: Bool) {
        self.commandID = commandID
        self.payload = payload
        self.bytes = bytes
        self.checksumIsValid = checksumIsValid
    }
}

public enum BS3FanMode: UInt8, CaseIterable, Identifiable, CustomStringConvertible {
    case smart = 0
    case gear1 = 1
    case gear2 = 2
    case gear3 = 3
    case gear4 = 4

    public var id: UInt8 { rawValue }

    public var description: String {
        switch self {
        case .smart: return "Smart"
        case .gear1: return "Gear 1"
        case .gear2: return "Gear 2"
        case .gear3: return "Gear 3"
        case .gear4: return "Gear 4"
        }
    }
}

public enum BS3RGBEffect: String, CaseIterable, Identifiable, CustomStringConvertible {
    case staticSingle
    case breathing
    case rainbow
    case wave
    case flash
    case streaming

    public var id: String { rawValue }

    public var description: String {
        switch self {
        case .staticSingle: return "Static"
        case .breathing: return "Breathing"
        case .rainbow: return "Rainbow"
        case .wave: return "Wave"
        case .flash: return "Flash"
        case .streaming: return "Streaming"
        }
    }
}

public struct BS3RGBColor: Equatable {
    public var red: UInt8
    public var green: UInt8
    public var blue: UInt8

    public init(red: UInt8, green: UInt8, blue: UInt8) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    public init?(hex: String) {
        let value = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard value.count == 6, let number = UInt32(value, radix: 16) else { return nil }
        red = UInt8((number >> 16) & 0xff)
        green = UInt8((number >> 8) & 0xff)
        blue = UInt8(number & 0xff)
    }

    public static let blue = BS3RGBColor(red: 0, green: 116, blue: 255)
    public static let black = BS3RGBColor(red: 0, green: 0, blue: 0)
}

public enum BS3Protocol {
    public static let vendorID = 0x37d7
    public static let productID = 0x1004
    public static let reportBodySize = 31

    public static func encode(_ command: BS3Command) throws -> [UInt8] {
        guard command.payload.count <= 25 else {
            throw BS3ProtocolError.payloadTooLarge(command.payload.count)
        }

        var report = [UInt8](repeating: 0, count: reportBodySize)
        report[0] = 0x5a
        report[1] = 0xa5
        report[2] = command.id
        report[3] = UInt8(command.payload.count + 2)
        if !command.payload.isEmpty {
            report.replaceSubrange(4..<(4 + command.payload.count), with: command.payload)
        }
        let checksumIndex = 4 + command.payload.count
        report[checksumIndex] = report[2..<checksumIndex].reduce(0, &+)
        return report
    }

    public static func decode(_ rawReport: [UInt8], reportID: Int = 0) -> BS3Frame? {
        guard !rawReport.isEmpty else { return nil }

        let report: [UInt8]
        if rawReport.count >= 3, rawReport[0] == 0x5a, rawReport[1] == 0xa5 {
            report = rawReport
        } else if rawReport.count >= 4,
                  reportID != 0,
                  rawReport[0] == UInt8(truncatingIfNeeded: reportID),
                  rawReport[1] == 0x5a,
                  rawReport[2] == 0xa5 {
            report = Array(rawReport.dropFirst())
        } else if let header = rawReport.indices.dropLast().first(where: {
            rawReport[$0] == 0x5a && rawReport[$0 + 1] == 0xa5
        }) {
            report = Array(rawReport[header...])
        } else {
            return nil
        }

        guard report.count >= 4 else { return nil }
        let declaredLength = Int(report[3])
        guard declaredLength >= 2 else { return nil }
        let checksumIndex = 2 + declaredLength
        guard checksumIndex < report.count else {
            return BS3Frame(
                commandID: report[2],
                payload: Array(report.dropFirst(4)),
                bytes: report,
                checksumIsValid: false
            )
        }

        let payloadLength = declaredLength - 2
        let payloadEnd = min(4 + payloadLength, report.count)
        let payload = payloadEnd > 4 ? Array(report[4..<payloadEnd]) : []
        let checksum = report[2..<checksumIndex].reduce(0, &+)
        return BS3Frame(
            commandID: report[2],
            payload: payload,
            bytes: report,
            checksumIsValid: checksum == report[checksumIndex]
        )
    }

    public static let getFirmwareVersion = BS3Command(id: 0x01, name: "Get firmware version")
    public static let getMACAddress = BS3Command(id: 0x04, name: "Get MAC address")
    public static let getDeviceType = BS3Command(id: 0x09, name: "Get device type")
    public static let getUUID = BS3Command(id: 0x0b, name: "Get UUID")
    public static let getFanSpeed = BS3Command(id: 0x22, name: "Get fan speed")
    public static let getFanMode = BS3Command(id: 0x25, name: "Get fan mode")
    public static let getGearSpeeds = BS3Command(id: 0x27, name: "Get gear speeds")
    public static let getRGBStatus = BS3Command(id: 0x45, name: "Get RGB status")

    public static func setAutoStartOnPower(_ enabled: Bool) -> BS3Command {
        // The firmware uses 1 for enabled and 2 for disabled.
        BS3Command(
            id: 0x0c,
            payload: [enabled ? 1 : 2],
            name: enabled ? "Enable power-on start" : "Disable power-on start"
        )
    }

    public static func setSmartStopMode(_ mode: UInt8) -> BS3Command {
        BS3Command(
            id: 0x0d,
            payload: [min(mode, 2)],
            name: "Set intelligent start/stop"
        )
    }

    public static func setFanAccelerationLevel(_ level: UInt8) -> BS3Command {
        BS3Command(
            id: 0x2a,
            payload: [min(level, 3)],
            name: "Set fan acceleration level"
        )
    }

    public static func setFanSpeed(_ rpm: UInt16) -> BS3Command {
        BS3Command(
            id: 0x21,
            payload: [UInt8(rpm & 0xff), UInt8(rpm >> 8)],
            name: "Set fan speed"
        )
    }

    public static func setFanMode(_ mode: BS3FanMode, rpm: UInt16) -> BS3Command {
        if mode == .smart {
            return BS3Command(id: 0x23, name: "Enter smart fan mode")
        }
        return BS3Command(
            id: 0x26,
            payload: [mode.rawValue - 1, UInt8(rpm & 0xff), UInt8(rpm >> 8)],
            name: "Set \(mode.description)"
        )
    }

    public static func setRGBLight(_ enabled: Bool) -> BS3Command {
        BS3Command(id: 0x46, payload: [enabled ? 1 : 0], name: enabled ? "Turn RGB on" : "Turn RGB off")
    }

    public static func setGearLight(_ enabled: Bool) -> BS3Command {
        BS3Command(id: 0x48, payload: [enabled ? 1 : 0], name: enabled ? "Turn gear light on" : "Turn gear light off")
    }

    public static func rgbCommands(
        effect: BS3RGBEffect,
        color: BS3RGBColor,
        brightness: UInt8,
        speed: UInt8
    ) -> [BS3Command] {
        let data = rgbFirmwareData(
            effect: effect,
            color: color,
            brightness: min(brightness, 100),
            speed: min(max(speed, 10), 100)
        )
        let chunks = stride(from: 0, to: data.count, by: 10).map {
            Array(data[$0..<min($0 + 10, data.count)])
        }

        var commands = [BS3Command(id: 0x41, name: "Prepare RGB configuration")]
        commands += chunks.enumerated().map { index, chunk in
            BS3Command(id: 0x47, payload: [UInt8(index)] + chunk, name: "Send RGB frame \(index + 1)/\(chunks.count)")
        }
        commands.append(BS3Command(id: 0x43, name: "Apply RGB configuration"))
        return commands
    }

    static func rgbFirmwareData(
        effect: BS3RGBEffect,
        color: BS3RGBColor,
        brightness: UInt8,
        speed: UInt8
    ) -> [UInt8] {
        let loopEnd: UInt8
        let loopTime: UInt8
        switch effect {
        case .staticSingle:
            loopEnd = 0
            loopTime = 0
        case .breathing:
            loopEnd = 1
            loopTime = max(1, speed / 10)
        case .rainbow:
            loopEnd = 6
            loopTime = max(1, speed / 10)
        case .wave:
            loopEnd = 5
            loopTime = max(1, speed / 10)
        case .flash:
            loopEnd = 1
            loopTime = max(1, speed / 10)
        case .streaming:
            loopEnd = 5
            loopTime = max(1, speed / 10)
        }

        var data: [UInt8] = [0, 2, 0, loopEnd, 11 - min(loopTime, 10), brightness]
        for led in 0..<6 {
            for frame in 0..<10 {
                let frameColor = rgbFrameColor(
                    effect: effect,
                    base: color,
                    led: led,
                    frame: frame,
                    frameCount: Int(loopEnd) + 1
                )
                data += [frameColor.red, frameColor.green, frameColor.blue]
            }
        }
        return data
    }

    private static func rgbFrameColor(
        effect: BS3RGBEffect,
        base: BS3RGBColor,
        led: Int,
        frame: Int,
        frameCount: Int
    ) -> BS3RGBColor {
        switch effect {
        case .staticSingle:
            return base
        case .breathing:
            return frame.isMultiple(of: 2) ? .black : base
        case .rainbow:
            guard frame < 7 else { return .black }
            let colors = [
                BS3RGBColor(red: 255, green: 0, blue: 0),
                BS3RGBColor(red: 255, green: 127, blue: 0),
                BS3RGBColor(red: 255, green: 255, blue: 0),
                BS3RGBColor(red: 0, green: 255, blue: 0),
                BS3RGBColor(red: 0, green: 0, blue: 255),
                BS3RGBColor(red: 75, green: 0, blue: 130),
                BS3RGBColor(red: 148, green: 0, blue: 211),
            ]
            return colors[(frame + led) % colors.count]
        case .wave:
            guard frame < frameCount, frameCount > 1 else { return .black }
            let position = (frame + led) % frameCount
            let half = max(1, frameCount / 2)
            let scale = position < half
                ? Double(position) / Double(half)
                : Double(frameCount - position) / Double(half)
            return BS3RGBColor(
                red: UInt8(clamping: Int(Double(base.red) * max(0, scale))),
                green: UInt8(clamping: Int(Double(base.green) * max(0, scale))),
                blue: UInt8(clamping: Int(Double(base.blue) * max(0, scale)))
            )
        case .flash:
            return frame.isMultiple(of: 2) ? base : .black
        case .streaming:
            guard frame < 6 else { return .black }
            let colors = [
                BS3RGBColor(red: 0, green: 0, blue: 255),
                BS3RGBColor(red: 0, green: 127, blue: 127),
                BS3RGBColor(red: 0, green: 255, blue: 0),
                BS3RGBColor(red: 127, green: 127, blue: 0),
                BS3RGBColor(red: 255, green: 0, blue: 0),
                BS3RGBColor(red: 127, green: 0, blue: 127),
            ]
            return colors[(frame + led) % colors.count]
        }
    }
}
