import BS3Core
import Foundation

private var failures = 0

private func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    if condition() {
        print("✓ \(message)")
    } else {
        failures += 1
        print("✗ \(message)")
    }
}

do {
    let report = try BS3Protocol.encode(BS3Protocol.getFirmwareVersion)
    expect(report.count == 31, "reports have the USB HID body size")
    expect(Array(report.prefix(5)) == [0x5a, 0xa5, 0x01, 0x02, 0x03], "firmware query encodes header and checksum")

    let fanReport = try BS3Protocol.encode(BS3Protocol.setFanSpeed(4000))
    expect(Array(fanReport.prefix(7)) == [0x5a, 0xa5, 0x21, 0x04, 0xa0, 0x0f, 0xd4], "fan speed is little-endian with additive checksum")

    let autoStartReport = try BS3Protocol.encode(BS3Protocol.setAutoStartOnPower(false))
    expect(Array(autoStartReport.prefix(6)) == [0x5a, 0xa5, 0x0c, 0x03, 0x02, 0x11], "power-on start uses firmware value 2 for disabled")

    let smartStopReport = try BS3Protocol.encode(BS3Protocol.setSmartStopMode(2))
    expect(Array(smartStopReport.prefix(6)) == [0x5a, 0xa5, 0x0d, 0x03, 0x02, 0x12], "intelligent start/stop encodes delayed mode")

    let usbOutput = try BS3HIDTransport.makeOutputReport(
        body: fanReport,
        reportID: 0,
        maxOutputReportSize: 31
    )
    expect(usbOutput.count == 31, "USB output keeps the 31-byte body")
    expect(Array(usbOutput.prefix(7)) == Array(fanReport.prefix(7)), "USB output does not add a report ID")

    let bluetoothOutput = try BS3HIDTransport.makeOutputReport(
        body: fanReport,
        reportID: 2,
        maxOutputReportSize: 25
    )
    expect(bluetoothOutput.count == 25, "Bluetooth output matches its HID descriptor")
    expect(Array(bluetoothOutput.prefix(8)) == [0x02, 0x5a, 0xa5, 0x21, 0x04, 0xa0, 0x0f, 0xd4], "Bluetooth output adds report ID 2")

    let body: [UInt8] = [0x5a, 0xa5, 0x22, 0x06, 0xd0, 0x07, 0xa0, 0x0f, 0xae]
    let expected = BS3Frame(commandID: 0x22, payload: [0xd0, 0x07, 0xa0, 0x0f], bytes: body, checksumIsValid: true)
    expect(BS3Protocol.decode(body) == expected, "report without ID decodes")
    expect(BS3Protocol.decode([0x03] + body, reportID: 3) == expected, "Bluetooth-style report ID is normalized")

    let commands = BS3Protocol.rgbCommands(effect: .staticSingle, color: .blue, brightness: 80, speed: 50)
    expect(commands.first?.id == 0x41, "RGB transaction starts with prepare")
    expect(commands.last?.id == 0x43, "RGB transaction ends with apply")
    expect(commands.filter { $0.id == 0x47 }.count == 19, "186-byte RGB data is split into 19 chunks")
    expect(commands.dropFirst().dropLast().allSatisfy { $0.payload.count <= 11 }, "RGB chunks fit in HID frames")

    var state = BS3DeviceState()
    state.vbusStatus = 1
    expect(state.maximumRPM == 2700, "5V power limits fan speed to 2700 RPM")
    expect(state.maximumGearNumber == 2, "5V power exposes only gears 1 and 2")
    expect(!state.supportsFanMode(.gear3), "5V power rejects gear 3")

    state.vbusStatus = 2
    expect(state.maximumRPM == 3300, "QC power limits fan speed to 3300 RPM")
    expect(state.maximumGearNumber == 3, "QC power exposes gears 1 through 3")

    state.vbusStatus = 3
    expect(state.maximumRPM == 4000, "PD power unlocks 4000 RPM")
    expect(state.maximumGearNumber == 4, "PD power exposes all four gears")
} catch {
    failures += 1
    print("✗ Unexpected error: \(error)")
}

if failures > 0 {
    print("\n\(failures) protocol test(s) failed")
    exit(1)
}
print("\nAll protocol tests passed")
