import Foundation
import IOKit.hid

public struct BS3Endpoint: Identifiable, Equatable {
    public let id: UInt
    public let transport: String
    public let productName: String
    public let inputReportID: Int
    public let outputReportID: Int
    public let maxInputReportSize: Int
    public let maxOutputReportSize: Int

    public var displayName: String {
        let name = productName.isEmpty ? "Flydigi BS3 Pro" : productName
        return "\(name) · \(transport)"
    }
}

public enum BS3TransportError: LocalizedError {
    case noDevice
    case openFailed(IOReturn)
    case reportTooLarge(required: Int, available: Int)
    case writeFailed(IOReturn)

    public var errorDescription: String? {
        switch self {
        case .noDevice:
            return "No BS3 Pro is connected."
        case .openFailed(let code):
            return String(format: "Could not open the HID device (0x%08x).", code)
        case .reportTooLarge(let required, let available):
            return "The HID command needs \(required) bytes, but this endpoint only accepts \(available)."
        case .writeFailed(let code):
            return String(format: "Could not write the HID report (0x%08x).", code)
        }
    }
}

public final class BS3HIDTransport {
    public var onEndpointsChanged: (([BS3Endpoint]) -> Void)?
    public var onReport: ((BS3Endpoint, [UInt8], Int) -> Void)?
    public var onLog: ((String) -> Void)?

    public private(set) var endpoints: [BS3Endpoint] = []

    private let manager: IOHIDManager
    private var devices: [UInt: IOHIDDevice] = [:]
    private var endpointMap: [UInt: BS3Endpoint] = [:]
    private var started = false

    public init() {
        manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
    }

    deinit {
        stop()
    }

    public func start() throws {
        guard !started else { return }
        started = true

        let matching: [String: Any] = [
            kIOHIDVendorIDKey as String: BS3Protocol.vendorID,
            kIOHIDProductIDKey as String: BS3Protocol.productID,
        ]
        IOHIDManagerSetDeviceMatching(manager, matching as CFDictionary)

        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(manager, bs3DeviceMatched, context)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, bs3DeviceRemoved, context)
        IOHIDManagerRegisterInputReportCallback(manager, bs3InputReport, context)
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)

        let result = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        guard result == kIOReturnSuccess else {
            started = false
            throw BS3TransportError.openFailed(result)
        }
    }

    public func stop() {
        guard started else { return }
        IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        devices.removeAll()
        endpointMap.removeAll()
        endpoints.removeAll()
        started = false
    }

    public func write(_ body: [UInt8], to endpointID: UInt) throws {
        guard let device = devices[endpointID], let endpoint = endpointMap[endpointID] else {
            throw BS3TransportError.noDevice
        }

        let report = try Self.makeOutputReport(
            body: body,
            reportID: endpoint.outputReportID,
            maxOutputReportSize: endpoint.maxOutputReportSize
        )

        let result = report.withUnsafeBufferPointer { buffer in
            IOHIDDeviceSetReport(
                device,
                kIOHIDReportTypeOutput,
                CFIndex(endpoint.outputReportID),
                buffer.baseAddress!,
                CFIndex(buffer.count)
            )
        }
        guard result == kIOReturnSuccess else {
            throw BS3TransportError.writeFailed(result)
        }

        onLog?("TX [\(endpoint.transport)] " + report.prefix(16).map { String(format: "%02X", $0) }.joined(separator: " "))
    }

    /// Shapes an application frame for the selected HID endpoint. USB accepts
    /// a 31-byte body with no report ID, while the BS3 Pro BLE descriptor uses
    /// report ID 2 and a 24-byte body (25 bytes including the ID). Commands are
    /// much shorter than either body; only their zero padding is resized.
    public static func makeOutputReport(
        body: [UInt8],
        reportID: Int,
        maxOutputReportSize: Int
    ) throws -> [UInt8] {
        let reportIDSize = reportID == 0 ? 0 : 1
        let targetSize = maxOutputReportSize > 0
            ? maxOutputReportSize
            : body.count + reportIDSize
        let bodyCapacity = max(0, targetSize - reportIDSize)

        // BS3 frame length includes command, length, payload, and checksum.
        // The 5A A5 header is outside the length field.
        let meaningfulBodySize: Int
        if body.count >= 4, body[0] == 0x5a, body[1] == 0xa5 {
            meaningfulBodySize = 3 + Int(body[3])
        } else {
            meaningfulBodySize = body.count
        }
        guard meaningfulBodySize <= bodyCapacity else {
            throw BS3TransportError.reportTooLarge(
                required: meaningfulBodySize + reportIDSize,
                available: targetSize
            )
        }

        var report = Array(body.prefix(bodyCapacity))
        if report.count < bodyCapacity {
            report += [UInt8](repeating: 0, count: bodyCapacity - report.count)
        }
        if reportID != 0 {
            report.insert(UInt8(truncatingIfNeeded: reportID), at: 0)
        }
        return report
    }

    fileprivate func didMatch(_ device: IOHIDDevice) {
        let key = deviceKey(device)
        guard devices[key] == nil else { return }

        let openResult = IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone))
        guard openResult == kIOReturnSuccess || openResult == kIOReturnExclusiveAccess else {
            onLog?(String(format: "HID open failed: 0x%08x", openResult))
            return
        }

        let descriptor = propertyData(device, key: kIOHIDReportDescriptorKey)
        let reportIDs = descriptor.enumerated().compactMap { index, byte -> Int? in
            guard byte == 0x85, descriptor.indices.contains(index + 1) else { return nil }
            return Int(descriptor[index + 1])
        }
        let inputReportID = reportIDs.first ?? 0
        let outputReportID = reportIDs.last ?? 0
        let advertisedOutputSize = propertyInt(device, key: kIOHIDMaxOutputReportSizeKey)
        let endpoint = BS3Endpoint(
            id: key,
            transport: propertyString(device, key: kIOHIDTransportKey).isEmpty ? "HID" : propertyString(device, key: kIOHIDTransportKey),
            productName: propertyString(device, key: kIOHIDProductKey),
            inputReportID: inputReportID,
            outputReportID: outputReportID,
            maxInputReportSize: max(32, propertyInt(device, key: kIOHIDMaxInputReportSizeKey)),
            maxOutputReportSize: advertisedOutputSize > 0
                ? advertisedOutputSize
                : BS3Protocol.reportBodySize + (outputReportID == 0 ? 0 : 1)
        )

        devices[key] = device
        endpointMap[key] = endpoint
        publishEndpoints()
        onLog?("Connected \(endpoint.displayName), reports in=\(endpoint.inputReportID) out=\(endpoint.outputReportID), max in=\(endpoint.maxInputReportSize) out=\(endpoint.maxOutputReportSize)")
    }

    fileprivate func didRemove(_ device: IOHIDDevice) {
        let key = deviceKey(device)
        devices.removeValue(forKey: key)
        endpointMap.removeValue(forKey: key)
        publishEndpoints()
        onLog?("Disconnected HID endpoint \(key)")
    }

    fileprivate func didReceive(sender: UnsafeMutableRawPointer?, reportID: Int, report: UnsafeMutablePointer<UInt8>, length: Int) {
        guard let sender, length > 0 else { return }
        let device = Unmanaged<IOHIDDevice>.fromOpaque(sender).takeUnretainedValue()
        let key = deviceKey(device)
        guard let endpoint = endpointMap[key] else { return }
        let bytes = Array(UnsafeBufferPointer(start: report, count: length))
        onLog?("RX [\(endpoint.transport)] " + bytes.prefix(16).map { String(format: "%02X", $0) }.joined(separator: " "))
        onReport?(endpoint, bytes, reportID)
    }

    private func publishEndpoints() {
        endpoints = endpointMap.values.sorted {
            if $0.transport == $1.transport { return $0.id < $1.id }
            return $0.transport == "USB"
        }
        onEndpointsChanged?(endpoints)
    }

    private func deviceKey(_ device: IOHIDDevice) -> UInt {
        UInt(bitPattern: Unmanaged.passUnretained(device).toOpaque())
    }

    private func propertyString(_ device: IOHIDDevice, key: String) -> String {
        IOHIDDeviceGetProperty(device, key as CFString) as? String ?? ""
    }

    private func propertyInt(_ device: IOHIDDevice, key: String) -> Int {
        (IOHIDDeviceGetProperty(device, key as CFString) as? NSNumber)?.intValue ?? 0
    }

    private func propertyData(_ device: IOHIDDevice, key: String) -> [UInt8] {
        guard let data = IOHIDDeviceGetProperty(device, key as CFString) as? Data else { return [] }
        return [UInt8](data)
    }
}

private func bs3DeviceMatched(
    context: UnsafeMutableRawPointer?,
    result: IOReturn,
    sender: UnsafeMutableRawPointer?,
    device: IOHIDDevice
) {
    guard result == kIOReturnSuccess, let context else { return }
    Unmanaged<BS3HIDTransport>.fromOpaque(context).takeUnretainedValue().didMatch(device)
}

private func bs3DeviceRemoved(
    context: UnsafeMutableRawPointer?,
    result: IOReturn,
    sender: UnsafeMutableRawPointer?,
    device: IOHIDDevice
) {
    guard let context else { return }
    Unmanaged<BS3HIDTransport>.fromOpaque(context).takeUnretainedValue().didRemove(device)
}

private func bs3InputReport(
    context: UnsafeMutableRawPointer?,
    result: IOReturn,
    sender: UnsafeMutableRawPointer?,
    type: IOHIDReportType,
    reportID: UInt32,
    report: UnsafeMutablePointer<UInt8>,
    reportLength: CFIndex
) {
    guard result == kIOReturnSuccess, let context else { return }
    Unmanaged<BS3HIDTransport>.fromOpaque(context).takeUnretainedValue().didReceive(
        sender: sender,
        reportID: Int(reportID),
        report: report,
        length: Int(reportLength)
    )
}
