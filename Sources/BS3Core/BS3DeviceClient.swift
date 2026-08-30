import Foundation

public struct BS3DeviceState: Equatable {
    public var connected = false
    public var transport = ""
    public var firmwareVersion = "—"
    public var macAddress = "—"
    public var uuid = "—"
    public var fanMode: BS3FanMode = .gear1
    public var currentRPM: UInt16 = 0
    public var targetRPM: UInt16 = 0
    public var gearSpeeds: [UInt16] = [1700, 2400, 3300, 4000]
    public var rgbEnabled = true
    public var gearLightEnabled = true
    public var autoStartOnPower = false
    public var smartStopMode: UInt8 = 0
    public var isPoweredOn = true
    public var vbusStatus: UInt8 = 0

    public var maximumRPM: UInt16 {
        switch vbusStatus {
        case 3: return 4000
        case 2: return 3300
        default: return 2700
        }
    }

    public var maximumGearNumber: UInt8 {
        switch vbusStatus {
        case 3: return 4
        case 2: return 3
        default: return 2
        }
    }

    public func supportsFanMode(_ mode: BS3FanMode) -> Bool {
        mode == .smart || mode.rawValue <= maximumGearNumber
    }

    public init() {}
}

public enum BS3ClientError: LocalizedError {
    case commandTimedOut(String)
    case commandRejected(String)

    public var errorDescription: String? {
        switch self {
        case .commandTimedOut(let name): return "\(name) timed out."
        case .commandRejected(let name): return "The cooler rejected \(name)."
        }
    }
}

public final class BS3DeviceClient {
    public typealias Completion = (Result<BS3Frame, Error>) -> Void

    public var onStateChanged: ((BS3DeviceState) -> Void)?
    public var onEndpointsChanged: (([BS3Endpoint], UInt?) -> Void)?
    public var onBusyChanged: ((Bool) -> Void)?
    public var onLog: ((String) -> Void)? {
        didSet { transport.onLog = onLog }
    }

    public private(set) var state = BS3DeviceState()
    public private(set) var selectedEndpointID: UInt?
    public var endpoints: [BS3Endpoint] { transport.endpoints }
    public var isBusy: Bool { current != nil || !queue.isEmpty }

    private final class Pending {
        let command: BS3Command
        let batchID: UUID
        let completion: Completion?
        var attempt = 0

        init(command: BS3Command, batchID: UUID, completion: Completion?) {
            self.command = command
            self.batchID = batchID
            self.completion = completion
        }
    }

    private let transport: BS3HIDTransport
    private var queue: [Pending] = []
    private var current: Pending?
    private var timeoutWorkItem: DispatchWorkItem?

    public init(transport: BS3HIDTransport = BS3HIDTransport()) {
        self.transport = transport
        transport.onEndpointsChanged = { [weak self] endpoints in
            self?.handleEndpoints(endpoints)
        }
        transport.onReport = { [weak self] endpoint, bytes, reportID in
            self?.handleReport(endpoint: endpoint, bytes: bytes, reportID: reportID)
        }
    }

    public func start() throws {
        try transport.start()
    }

    public func stop() {
        timeoutWorkItem?.cancel()
        queue.removeAll()
        current = nil
        transport.stop()
    }

    public func selectEndpoint(id: UInt) {
        guard transport.endpoints.contains(where: { $0.id == id }) else { return }
        selectedEndpointID = id
        let endpoint = transport.endpoints.first { $0.id == id }
        state.connected = true
        state.transport = endpoint?.transport ?? "HID"
        publishState()
        onEndpointsChanged?(transport.endpoints, selectedEndpointID)
        refresh()
    }

    public func refresh(completion: ((Result<Void, Error>) -> Void)? = nil) {
        let commands = [
            BS3Protocol.getFirmwareVersion,
            BS3Protocol.getDeviceType,
            BS3Protocol.getGearSpeeds,
            BS3Protocol.getMACAddress,
            BS3Protocol.getUUID,
            BS3Protocol.getFanSpeed,
            BS3Protocol.getFanMode,
            BS3Protocol.getRGBStatus,
        ]
        enqueue(commands: commands) { result in completion?(result.map { _ in () }) }
    }

    public func setFanSpeed(_ rpm: UInt16, completion: Completion? = nil) {
        enqueue(command: BS3Protocol.setFanSpeed(rpm)) { [weak self] result in
            if case .success = result {
                self?.state.targetRPM = rpm
                self?.publishState()
            }
            completion?(result)
        }
    }

    public func setFanMode(_ mode: BS3FanMode, rpm: UInt16, completion: Completion? = nil) {
        enqueue(command: BS3Protocol.setFanMode(mode, rpm: rpm)) { [weak self] result in
            if case .success = result {
                self?.state.fanMode = mode
                if mode != .smart {
                    self?.state.targetRPM = rpm
                    let index = Int(mode.rawValue) - 1
                    if self?.state.gearSpeeds.indices.contains(index) == true {
                        self?.state.gearSpeeds[index] = rpm
                    }
                }
                self?.publishState()
            }
            completion?(result)
        }
    }

    public func setRGBLight(_ enabled: Bool, completion: Completion? = nil) {
        enqueue(command: BS3Protocol.setRGBLight(enabled)) { [weak self] result in
            if case .success = result {
                self?.state.rgbEnabled = enabled
                self?.publishState()
            }
            completion?(result)
        }
    }

    public func setGearLight(_ enabled: Bool, completion: Completion? = nil) {
        enqueue(command: BS3Protocol.setGearLight(enabled)) { [weak self] result in
            if case .success = result {
                self?.state.gearLightEnabled = enabled
                self?.publishState()
            }
            completion?(result)
        }
    }

    public func setAutoStartOnPower(_ enabled: Bool, completion: Completion? = nil) {
        enqueue(command: BS3Protocol.setAutoStartOnPower(enabled)) { [weak self] result in
            if case .success = result {
                self?.state.autoStartOnPower = enabled
                self?.publishState()
            }
            completion?(result)
        }
    }

    public func setSmartStopMode(_ mode: UInt8, completion: Completion? = nil) {
        let value = min(mode, 2)
        enqueue(command: BS3Protocol.setSmartStopMode(value)) { [weak self] result in
            if case .success = result {
                self?.state.smartStopMode = value
                self?.publishState()
            }
            completion?(result)
        }
    }

    public func setFanAccelerationLevel(_ level: UInt8, completion: Completion? = nil) {
        enqueue(command: BS3Protocol.setFanAccelerationLevel(level), completion: completion)
    }

    public func setRGB(
        effect: BS3RGBEffect,
        color: BS3RGBColor,
        brightness: UInt8,
        speed: UInt8,
        completion: ((Result<Void, Error>) -> Void)? = nil
    ) {
        var commands = BS3Protocol.rgbCommands(
            effect: effect,
            color: color,
            brightness: brightness,
            speed: speed
        )
        // Space Station turns the lamp on after a non-off configuration when
        // it was previously disabled. Sending the idempotent command every
        // time also makes CLI behavior independent from cached app state.
        commands.append(BS3Protocol.setRGBLight(true))
        enqueue(commands: commands) { [weak self] result in
            if case .success = result {
                self?.state.rgbEnabled = true
                self?.publishState()
            }
            completion?(result.map { _ in () })
        }
    }

    public func enqueue(command: BS3Command, completion: Completion? = nil) {
        enqueue(commands: [command]) { result in completion?(result) }
    }

    private func enqueue(commands: [BS3Command], completion: Completion?) {
        guard !commands.isEmpty else { return }
        let batchID = UUID()
        for (index, command) in commands.enumerated() {
            let isLast = index == commands.count - 1
            queue.append(Pending(command: command, batchID: batchID, completion: isLast ? completion : nil))
        }
        publishBusy()
        sendNextIfNeeded()
    }

    private func sendNextIfNeeded() {
        guard current == nil, !queue.isEmpty else { return }
        guard selectedEndpointID != nil else {
            let pending = queue.removeFirst()
            pending.completion?(.failure(BS3TransportError.noDevice))
            sendNextIfNeeded()
            return
        }
        current = queue.removeFirst()
        sendCurrent()
    }

    private func sendCurrent() {
        guard let current, let endpointID = selectedEndpointID else { return }
        current.attempt += 1
        do {
            let report = try BS3Protocol.encode(current.command)
            try transport.write(report, to: endpointID)
        } catch {
            failCurrent(error)
            return
        }

        timeoutWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self, weak current] in
            guard let self, let current, self.current === current else { return }
            if current.attempt < 3 {
                self.onLog?("Retry \(current.command.name) (\(current.attempt + 1)/3)")
                self.sendCurrent()
            } else {
                self.failCurrent(BS3ClientError.commandTimedOut(current.command.name))
            }
        }
        timeoutWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: workItem)
    }

    private func failCurrent(_ error: Error) {
        guard let failed = current else { return }
        timeoutWorkItem?.cancel()
        queue.removeAll { $0.batchID == failed.batchID }
        current = nil
        failed.completion?(.failure(error))
        publishBusy()
        sendNextIfNeeded()
    }

    private func handleEndpoints(_ endpoints: [BS3Endpoint]) {
        if let selectedEndpointID, !endpoints.contains(where: { $0.id == selectedEndpointID }) {
            self.selectedEndpointID = nil
            timeoutWorkItem?.cancel()
            current = nil
            queue.removeAll()
        }
        if selectedEndpointID == nil, let first = endpoints.first {
            selectedEndpointID = first.id
            state.connected = true
            state.transport = first.transport
            publishState()
            refresh()
        } else if endpoints.isEmpty {
            state.connected = false
            state.transport = ""
            state.currentRPM = 0
            publishState()
        }
        onEndpointsChanged?(endpoints, selectedEndpointID)
        publishBusy()
    }

    private func handleReport(endpoint: BS3Endpoint, bytes: [UInt8], reportID: Int) {
        guard endpoint.id == selectedEndpointID,
              let frame = BS3Protocol.decode(bytes, reportID: reportID) else { return }

        updateState(from: frame)

        guard let pending = current, frame.commandID == pending.command.id else { return }
        timeoutWorkItem?.cancel()
        current = nil

        if isSetCommand(pending.command.id), frame.payload.first != 1 {
            queue.removeAll { $0.batchID == pending.batchID }
            pending.completion?(.failure(BS3ClientError.commandRejected(pending.command.name)))
        } else {
            pending.completion?(.success(frame))
        }
        publishBusy()
        sendNextIfNeeded()
    }

    private func isSetCommand(_ id: UInt8) -> Bool {
        [0x0c, 0x0d, 0x21, 0x23, 0x24, 0x26, 0x2a, 0x41, 0x43, 0x44, 0x46, 0x47, 0x48].contains(id)
    }

    private func updateState(from frame: BS3Frame) {
        let p = frame.payload
        switch frame.commandID {
        case 0x01 where p.count >= 4:
            state.firmwareVersion = p.prefix(4).map(String.init).joined(separator: ".")
        case 0x04 where p.count >= 6:
            state.macAddress = p.prefix(6).map { String(format: "%02X", $0) }.joined(separator: ":")
        case 0x0b where p.count >= 13:
            state.uuid = p.prefix(13).map { String(format: "%02x", $0) }.joined()
        case 0x22 where p.count >= 4:
            state.currentRPM = UInt16(p[0]) | (UInt16(p[1]) << 8)
            state.targetRPM = UInt16(p[2]) | (UInt16(p[3]) << 8)
        case 0x25 where !p.isEmpty:
            state.fanMode = BS3FanMode(rawValue: p[0]) ?? state.fanMode
        case 0x27 where p.count >= 8:
            state.gearSpeeds = stride(from: 0, to: 8, by: 2).map {
                UInt16(p[$0]) | (UInt16(p[$0 + 1]) << 8)
            }
        case 0x45 where !p.isEmpty:
            state.rgbEnabled = p[0] == 1
        case 0xef where p.count >= 9:
            let system = p[0]
            let fan = p[1]
            let lights = p[2]
            state.isPoweredOn = (system & 0x01) == 0
            state.vbusStatus = (system >> 5) & 0x03
            state.fanMode = (fan & 0x01) != 0
                ? .smart
                : BS3FanMode(rawValue: ((system >> 1) & 0x03) + 1) ?? state.fanMode
            state.autoStartOnPower = (fan & 0x02) != 0
            state.smartStopMode = (fan >> 2) & 0x03
            state.gearLightEnabled = (lights & 0x01) != 0
            state.rgbEnabled = (lights & 0x04) != 0
            state.currentRPM = UInt16(p[3]) | (UInt16(p[4]) << 8)
            state.targetRPM = UInt16(p[5]) | (UInt16(p[6]) << 8)
            if !state.isPoweredOn { state.currentRPM = 0 }
        default:
            break
        }
        publishState()
    }

    private func publishState() {
        onStateChanged?(state)
    }

    private func publishBusy() {
        onBusyChanged?(isBusy)
    }
}
