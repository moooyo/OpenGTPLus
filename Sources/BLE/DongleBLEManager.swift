@preconcurrency import CoreBluetooth
import Foundation
import GTPlusCore
import Observation

@Observable
@MainActor
public final class DongleBLEManager {
    public enum ConnectionState: Equatable, Sendable {
        case bluetoothUnavailable(String)
        case idle
        case scanning
        case connecting(String)
        case handshaking(String)
        case ready(String)
        case error(String)

        public var isReady: Bool {
            if case .ready = self { return true }
            return false
        }

        public var isConnectedOrHandshaking: Bool {
            switch self {
            case .connecting, .handshaking, .ready:
                return true
            default:
                return false
            }
        }

        public var connectedDeviceName: String? {
            switch self {
            case .connecting(let name), .handshaking(let name), .ready(let name):
                return name
            default:
                return nil
            }
        }
    }

    public enum LocationLockStatus: Equatable, Sendable {
        case idle
        case sending
        case locked(GeoCoordinate, Date)
        case failed(String)

        public var isSending: Bool {
            if case .sending = self { return true }
            return false
        }
    }

    public private(set) var state: ConnectionState = .idle
    public private(set) var handshake = HandshakeProgress()
    public private(set) var lockStatus: LocationLockStatus = .idle
    public private(set) var lastDongleError: String?
    public private(set) var packetLog: [BLEPacketLogEntry] = []
    public private(set) var lastRSSI: Int?
    public private(set) var discoveredDongles: [DiscoveredDongle] = []
    public private(set) var trustedPeripheralID: UUID?

    private let maxLogEntries = 200
    private let autoConnectMinRSSI = -65
    private let trustedIDDefaultsKey = "com.opengtplus.trustedPeripheralID"
    private let serviceUUID = CBUUID(string: GTPlusProtocol.serviceUUID)
    private let notifyUUID = CBUUID(string: GTPlusProtocol.notifyCharacteristicUUID)
    private let writeUUID = CBUUID(string: GTPlusProtocol.writeCharacteristicUUID)

    private var centralManager: CBCentralManager?
    private var delegateProxy: BLEDelegateProxy?
    private var activePeripheral: CBPeripheral?
    private var discoveredPeripheralRefs: [UUID: CBPeripheral] = [:]
    private var notifyCharacteristic: CBCharacteristic?
    private var writeCharacteristic: CBCharacteristic?

    private var activeSessionID: UInt64 = 0
    private var authTimeoutTask: Task<Void, Never>?
    private var locationTimeoutTask: Task<Void, Never>?
    private var handshakeEngine = DongleHandshakeEngine()
    private var shouldAutoReconnect = true

    public init() {
        if let raw = UserDefaults.standard.string(forKey: trustedIDDefaultsKey),
           let uuid = UUID(uuidString: raw) {
            self.trustedPeripheralID = uuid
        }
    }

    public func start() {
        guard centralManager == nil else {
            if case .idle = state {
                startScanning()
            }
            return
        }
        let proxy = BLEDelegateProxy(owner: self)
        self.delegateProxy = proxy
        self.centralManager = CBCentralManager(delegate: proxy, queue: .main)
        appendSystemLog("Initialized CoreBluetooth central manager")
    }

    public func startScanning() {
        guard let central = centralManager else {
            start()
            return
        }
        guard central.state == .poweredOn else {
            updateUnavailableState(for: central.state)
            return
        }
        shouldAutoReconnect = true
        lastDongleError = nil
        discoveredDongles.removeAll()
        discoveredPeripheralRefs.removeAll()

        if let peripheral = activePeripheral {
            activePeripheral = nil
            peripheral.delegate = nil
            if peripheral.state == .connected || peripheral.state == .connecting {
                central.cancelPeripheralConnection(peripheral)
            }
        }
        resetPeripheralSession()

        state = .scanning
        appendSystemLog("Scanning for service FFF0 (Accessory- / MapTx)")
        central.scanForPeripherals(
            withServices: [serviceUUID],
            options: [CBCentralManagerScanOptionAllowDuplicatesKey: false]
        )
    }

    public func connect(toDiscovered id: UUID) {
        guard let central = centralManager, central.state == .poweredOn else { return }
        guard let peripheral = discoveredPeripheralRefs[id] else { return }
        let displayName = discoveredDongles.first(where: { $0.id == id })?.name
            ?? GTPlusProtocol.sanitizePeripheralName(peripheral.name)
            ?? String(localized: "GTPlus Dongle")
        let rssi = discoveredDongles.first(where: { $0.id == id })?.rssi

        pinTrustedPeripheral(id)
        shouldAutoReconnect = true
        beginConnecting(to: peripheral, displayName: displayName, rssi: rssi)
    }

    public func forgetTrustedDongle() {
        trustedPeripheralID = nil
        UserDefaults.standard.removeObject(forKey: trustedIDDefaultsKey)
        appendSystemLog("Cleared pinned trusted dongle ID")
    }

    public func disconnect() {
        shouldAutoReconnect = false
        centralManager?.stopScan()
        if let peripheral = activePeripheral {
            activePeripheral = nil
            peripheral.delegate = nil
            centralManager?.cancelPeripheralConnection(peripheral)
        }
        resetPeripheralSession()
        state = .idle
        appendSystemLog("Disconnected by user")
    }

    public func applyLocation(wgs84: GeoCoordinate, altitudeMeters: Double?) {
        guard !lockStatus.isSending else { return }
        guard let peripheral = activePeripheral,
              let writeChar = writeCharacteristic,
              let frames = handshakeEngine.prepareLocationFrames(wgs84: wgs84, altitudeMeters: altitudeMeters) else {
            lockStatus = .failed(String(localized: "Dongle is not ready yet"))
            return
        }

        lastDongleError = nil
        lockStatus = .sending
        startLocationAckTimeout(sessionID: activeSessionID)

        // Do not block UI on 0xBF, as Accessory-EE0B may not emit 0xBF.
        for frame in frames {
            write(frame.data, label: frame.label, to: peripheral, characteristic: writeChar)
        }
    }

    public func applyAltitude(meters: Double) {
        guard let safeMeters = GTPlusProtocol.sanitizeAltitude(meters),
              let peripheral = activePeripheral,
              let writeChar = writeCharacteristic,
              handshake.isReadyForLocation else {
            return
        }
        let frame = GTPlusProtocol.buildAltitudeFrame(meters: safeMeters)
        let label = String(format: "0xBE Altitude (%.1f m)", locale: Locale(identifier: "en_US_POSIX"), safeMeters)
        write(frame, label: label, to: peripheral, characteristic: writeChar)
    }

    public func clearLogs() {
        packetLog.removeAll()
    }

    public func exportLogText() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return packetLog.map { entry in
            let ts = formatter.string(from: entry.timestamp)
            if let hex = entry.hexString {
                return "[\(ts)] \(entry.direction.rawValue) (\(entry.byteCount)B) \(entry.summary): \(hex)"
            }
            return "[\(ts)] \(entry.direction.rawValue) \(entry.summary)"
        }.joined(separator: "\n")
    }

    // MARK: - Internal Delegate Handlers (Synchronous on @MainActor)

    fileprivate func handleCentralStateUpdate(_ cbState: CBManagerState) {
        switch cbState {
        case .poweredOn:
            appendSystemLog("Bluetooth powered on")
            startScanning()
        default:
            if let peripheral = activePeripheral {
                peripheral.delegate = nil
                activePeripheral = nil
            }
            resetPeripheralSession()
            discoveredDongles.removeAll()
            discoveredPeripheralRefs.removeAll()
            updateUnavailableState(for: cbState)
        }
    }

    fileprivate func handleDiscoveredPeripheral(_ peripheral: CBPeripheral, advertisedName: String?, rssi: Int) {
        let rawName = advertisedName ?? peripheral.name
        guard GTPlusProtocol.matchesPeripheralName(rawName),
              let sanitizedName = GTPlusProtocol.sanitizePeripheralName(rawName) else {
            return
        }

        // CoreBluetooth reports 127 when RSSI is unavailable.
        let validRSSI: Int? = (rssi == 127 || rssi > 20) ? nil : rssi

        discoveredPeripheralRefs[peripheral.identifier] = peripheral
        let entry = DiscoveredDongle(id: peripheral.identifier, name: sanitizedName, rssi: validRSSI)
        if let idx = discoveredDongles.firstIndex(where: { $0.id == peripheral.identifier }) {
            discoveredDongles[idx] = entry
        } else {
            discoveredDongles.append(entry)
        }
        discoveredDongles.sort { ($0.rssi ?? -999) > ($1.rssi ?? -999) }

        guard activePeripheral == nil else { return }

        if let pinnedID = trustedPeripheralID {
            // Only auto-connect to the user's pinned dongle; others remain selectable in Diagnostics.
            guard peripheral.identifier == pinnedID else {
                appendSystemLog("Ignoring unpinned dongle \(sanitizedName) (tap in Diagnostics to switch)")
                return
            }
            beginConnecting(to: peripheral, displayName: sanitizedName, rssi: validRSSI)
        } else if let validRSSI, validRSSI >= autoConnectMinRSSI {
            // First-time plug-in: auto-connect & pin only when RSSI indicates USB-C proximity.
            pinTrustedPeripheral(peripheral.identifier)
            beginConnecting(to: peripheral, displayName: sanitizedName, rssi: validRSSI)
        } else {
            appendSystemLog("Discovered distant \(sanitizedName) (RSSI \(validRSSI.map(String.init) ?? "N/A")); select manually in Diagnostics")
        }
    }

    fileprivate func handleDidConnect(_ peripheral: CBPeripheral) {
        guard isCurrentActivePeripheral(peripheral) else { return }
        let name = GTPlusProtocol.sanitizePeripheralName(peripheral.name) ?? String(localized: "GTPlus Dongle")
        handshakeEngine.reset()
        handshake = handshakeEngine.progress
        state = .handshaking(name)
        appendSystemLog("Connected to \(name); discovering service FFF0")
        peripheral.discoverServices([serviceUUID])
    }

    fileprivate func handleDidFailToConnect(_ peripheral: CBPeripheral, error: Error?) {
        guard isCurrentActivePeripheral(peripheral) else { return }
        let reason = error?.localizedDescription ?? String(localized: "Unknown connection failure")
        appendSystemLog("Failed to connect: \(reason)")
        shouldAutoReconnect = false
        resetPeripheralSession()
        state = .error(String(localized: "Connect failed: \(reason)"))
    }

    fileprivate func handleDidDisconnect(_ peripheral: CBPeripheral, error: Error?) {
        guard isCurrentActivePeripheral(peripheral) else { return }
        let name = GTPlusProtocol.sanitizePeripheralName(peripheral.name) ?? String(localized: "GTPlus Dongle")
        if let error {
            appendSystemLog("Disconnected from \(name): \(error.localizedDescription)")
        } else {
            appendSystemLog("Disconnected from \(name)")
        }
        let wasErrorState: Bool = if case .error = state { true } else { false }
        resetPeripheralSession()

        if shouldAutoReconnect, !wasErrorState, centralManager?.state == .poweredOn {
            startScanning()
        } else if !wasErrorState, centralManager?.state == .poweredOn {
            state = .idle
        }
    }

    fileprivate func handleDidDiscoverServices(_ peripheral: CBPeripheral, error: Error?) {
        guard isCurrentActivePeripheral(peripheral) else { return }
        if let error {
            let reason = error.localizedDescription
            failHandshake(String(localized: "Service discovery failed: \(reason)"))
            return
        }
        guard let service = peripheral.services?.first(where: { $0.uuid == serviceUUID }) else {
            failHandshake(String(localized: "GATT service FFF0 not found"))
            return
        }
        appendSystemLog("Discovered FFF0; discovering FFF1 & FFF2")
        peripheral.discoverCharacteristics([notifyUUID, writeUUID], for: service)
    }

    fileprivate func handleDidDiscoverCharacteristics(_ peripheral: CBPeripheral, service: CBService, error: Error?) {
        guard isCurrentActivePeripheral(peripheral) else { return }
        if let error {
            let reason = error.localizedDescription
            failHandshake(String(localized: "Characteristic discovery failed: \(reason)"))
            return
        }
        for characteristic in service.characteristics ?? [] {
            if characteristic.uuid == notifyUUID {
                notifyCharacteristic = characteristic
            } else if characteristic.uuid == writeUUID {
                writeCharacteristic = characteristic
            }
        }
        guard let notifyChar = notifyCharacteristic, let writeChar = writeCharacteristic else {
            failHandshake(String(localized: "Missing FFF1 or FFF2 characteristic"))
            return
        }
        guard notifyChar.properties.contains(.notify),
              writeChar.properties.contains(.writeWithoutResponse) else {
            failHandshake(String(localized: "Incompatible FFF1/FFF2 GATT properties"))
            return
        }

        appendSystemLog("Enabling notifications on FFF1 and arming 10s auth timer")
        startAuthTimeout(for: peripheral, sessionID: activeSessionID)
        peripheral.setNotifyValue(true, for: notifyChar)
    }

    fileprivate func handleDidUpdateNotificationState(_ peripheral: CBPeripheral, characteristic: CBCharacteristic, error: Error?) {
        guard isCurrentActivePeripheral(peripheral) else { return }
        if let error {
            let reason = error.localizedDescription
            failHandshake(String(localized: "Notify enable failed: \(reason)"))
            return
        }
        guard characteristic.uuid == notifyUUID else { return }
        guard characteristic.isNotifying else {
            failHandshake(String(localized: "FFF1 notifications were disabled"))
            return
        }

        handshakeEngine.markNotifySubscribed()
        handshake = handshakeEngine.progress
        appendSystemLog("FFF1 notifications active; sending 0xA0")

        // Send 0xA0 only after CCCD notification subscription is confirmed active.
        let output = handshakeEngine.beginHandshake()
        handshake = handshakeEngine.progress
        if output.startAuthTimeout {
            startAuthTimeout(for: peripheral, sessionID: activeSessionID)
        }
        if let writeChar = writeCharacteristic {
            for frame in output.framesToWrite {
                write(frame.data, label: frame.label, to: peripheral, characteristic: writeChar)
            }
        }
    }

    fileprivate func handleDidUpdateValue(_ peripheral: CBPeripheral, characteristic: CBCharacteristic, data: Data?, error: Error?) {
        guard isCurrentActivePeripheral(peripheral) else { return }
        if let error {
            appendSystemLog("RX error: \(error.localizedDescription)")
            return
        }
        guard characteristic.uuid == notifyUUID, let data else { return }

        guard let event = GTPlusProtocol.parseDownlink(data) else {
            appendLog(BLEPacketLogEntry(direction: .rx, summary: "Invalid/corrupt frame ignored", data: data))
            return
        }

        let name = GTPlusProtocol.sanitizePeripheralName(peripheral.name) ?? String(localized: "GTPlus Dongle")
        logDownlinkEvent(event, rawData: data)

        let output = handshakeEngine.handleDownlink(event)
        handshake = handshakeEngine.progress

        if output.cancelAuthTimeout {
            authTimeoutTask?.cancel()
            authTimeoutTask = nil
        }
        if let writeChar = writeCharacteristic {
            for frame in output.framesToWrite {
                write(frame.data, label: frame.label, to: peripheral, characteristic: writeChar)
            }
        }
        if let dongleErr = output.dongleError {
            let localized = localizedDongleError(dongleErr.code)
            lastDongleError = localized
            if output.handshakeFailed {
                failHandshake(localized)
                return
            }
        }
        if output.becameReady {
            state = .ready(name)
        }
        if let outcome = output.locationOutcome {
            locationTimeoutTask?.cancel()
            locationTimeoutTask = nil
            switch outcome {
            case .locked(let coord):
                lockStatus = .locked(coord, Date())
            case .rejected(let status):
                let codeHex = String(format: "0x%02X", status)
                lockStatus = .failed(String(localized: "Dongle rejected location (\(codeHex))"))
            case .error(let code, _):
                lockStatus = .failed(localizedDongleError(code))
            }
        }
    }

    // MARK: - Helpers

    private func beginConnecting(to peripheral: CBPeripheral, displayName: String, rssi: Int?) {
        if let previous = activePeripheral, previous.identifier != peripheral.identifier {
            previous.delegate = nil
            centralManager?.cancelPeripheralConnection(previous)
        }
        resetPeripheralSession()

        activeSessionID &+= 1
        lastRSSI = rssi
        activePeripheral = peripheral
        peripheral.delegate = delegateProxy
        centralManager?.stopScan()
        state = .connecting(displayName)
        let rssiLabel = rssi.map { "\($0) dBm" } ?? "N/A"
        appendSystemLog("Connecting to \(displayName) (RSSI \(rssiLabel))…")
        centralManager?.connect(peripheral, options: nil)
    }

    private func pinTrustedPeripheral(_ id: UUID) {
        trustedPeripheralID = id
        UserDefaults.standard.set(id.uuidString, forKey: trustedIDDefaultsKey)
    }

    private func isCurrentActivePeripheral(_ peripheral: CBPeripheral) -> Bool {
        activePeripheral?.identifier == peripheral.identifier
    }

    private func logDownlinkEvent(_ event: GTPlusProtocol.DownlinkEvent, rawData: Data) {
        let summary: String = switch event {
        case .authChallenge:
            "0xA1 Auth Challenge"
        case .ready(let status):
            String(format: "0xD5 Ready (0x%02X)", status)
        case .memoryAck(let status):
            String(format: "0xE2 Memory Mode ACK (0x%02X)", status)
        case .locationAck(let success, let status):
            String(format: "0xBD Location ACK (%@, 0x%02X)", success ? "OK" : "FAIL", status)
        case .altitudeAck(let success, let status):
            String(format: "0xBF Altitude ACK (%@, 0x%02X)", success ? "OK" : "FAIL", status)
        case .error(let code, let raw):
            String(format: "0xCF Error (0x%02X): %@", raw, code.description)
        case .unknown(let opcode, _):
            String(format: "Unknown opcode 0x%02X", opcode)
        }
        appendLog(BLEPacketLogEntry(direction: .rx, summary: summary, data: rawData))
    }

    private func write(_ data: Data, label: String, to peripheral: CBPeripheral, characteristic: CBCharacteristic) {
        let maxLen = peripheral.maximumWriteValueLength(for: .withoutResponse)
        guard data.count <= maxLen else {
            appendSystemLog("Write skipped (\(data.count)B exceeds MTU \(maxLen)B): \(label)")
            return
        }
        appendLog(BLEPacketLogEntry(direction: .tx, summary: label, data: data))
        peripheral.writeValue(data, for: characteristic, type: .withoutResponse)
    }

    private func startAuthTimeout(for peripheral: CBPeripheral, sessionID: UInt64) {
        authTimeoutTask?.cancel()
        authTimeoutTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(GTPlusProtocol.authTimeoutSeconds))
            guard !Task.isCancelled, let self, self.activeSessionID == sessionID else { return }
            if self.handshakeEngine.shouldFailOnAuthTimeout() {
                self.failHandshake(String(localized: "Handshake timed out after 10 seconds"))
            }
        }
    }

    private func startLocationAckTimeout(sessionID: UInt64) {
        locationTimeoutTask?.cancel()
        locationTimeoutTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(GTPlusProtocol.locationAckTimeoutSeconds))
            guard !Task.isCancelled, let self, self.activeSessionID == sessionID else { return }
            if self.handshakeEngine.failPendingLocationOnTimeout() {
                self.lockStatus = .failed(String(localized: "No 0xBD confirmation received from dongle"))
                self.appendSystemLog("Location ACK (0xBD) timed out after 5 seconds")
            }
        }
    }

    private func localizedDongleError(_ code: GTPlusProtocol.DongleErrorCode) -> String {
        switch code {
        case .unsupportedPhone:
            return String(localized: "Phone does not support this accessory (0x01)")
        case .mfiReadFailed:
            return String(localized: "MFi authentication read failed (0x02)")
        case .iapOpenFailed:
            return String(localized: "iAP interface open failed (0x03)")
        case .checksumVerificationFailed:
            return String(localized: "Checksum / data verification failed (0x04)")
        case .unknown:
            return String(localized: "Unknown / location error")
        }
    }

    private func failHandshake(_ message: String) {
        // Suppress auto-reconnect so the error remains visible instead of looping silently.
        shouldAutoReconnect = false
        let peripheralToCancel = activePeripheral
        lastDongleError = message
        state = .error(message)
        appendSystemLog("Handshake error: \(message)")
        resetPeripheralSession()
        if let peripheralToCancel {
            centralManager?.cancelPeripheralConnection(peripheralToCancel)
        }
    }

    private func resetPeripheralSession() {
        activeSessionID &+= 1
        authTimeoutTask?.cancel()
        authTimeoutTask = nil
        locationTimeoutTask?.cancel()
        locationTimeoutTask = nil
        activePeripheral?.delegate = nil
        activePeripheral = nil
        notifyCharacteristic = nil
        writeCharacteristic = nil
        lastRSSI = nil
        lockStatus = .idle
        handshakeEngine.reset()
        handshake = handshakeEngine.progress
    }

    private func updateUnavailableState(for cbState: CBManagerState) {
        switch cbState {
        case .poweredOff:
            state = .bluetoothUnavailable(String(localized: "Bluetooth is turned off. Enable Bluetooth in Settings to connect to your GPS dongle."))
        case .unauthorized:
            state = .bluetoothUnavailable(String(localized: "Bluetooth permission is denied. Allow Bluetooth access for OpenGTPlus in Settings."))
        case .unsupported:
            state = .bluetoothUnavailable(String(localized: "Bluetooth Low Energy is not available on this device."))
        case .resetting:
            state = .bluetoothUnavailable(String(localized: "Bluetooth is resetting…"))
        case .unknown:
            state = .idle
        case .poweredOn:
            break
        @unknown default:
            state = .bluetoothUnavailable(String(localized: "Bluetooth state unavailable."))
        }
    }

    private func appendSystemLog(_ message: String) {
        appendLog(BLEPacketLogEntry(direction: .system, summary: message))
    }

    private func appendLog(_ entry: BLEPacketLogEntry) {
        packetLog.append(entry)
        if packetLog.count > maxLogEntries {
            packetLog.removeFirst(packetLog.count - maxLogEntries)
        }
    }
}

// MARK: - CoreBluetooth Synchronous Main-Queue Delegate Proxy

private final class BLEDelegateProxy: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate, @unchecked Sendable {
    private weak var owner: DongleBLEManager?

    init(owner: DongleBLEManager) {
        self.owner = owner
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        MainActor.assumeIsolated {
            owner?.handleCentralStateUpdate(central.state)
        }
    }

    func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        let advertisedName = advertisementData[CBAdvertisementDataLocalNameKey] as? String
        let rssiValue = RSSI.intValue
        MainActor.assumeIsolated {
            owner?.handleDiscoveredPeripheral(peripheral, advertisedName: advertisedName, rssi: rssiValue)
        }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        MainActor.assumeIsolated {
            owner?.handleDidConnect(peripheral)
        }
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated {
            owner?.handleDidFailToConnect(peripheral, error: error)
        }
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated {
            owner?.handleDidDisconnect(peripheral, error: error)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        MainActor.assumeIsolated {
            owner?.handleDidDiscoverServices(peripheral, error: error)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        MainActor.assumeIsolated {
            owner?.handleDidDiscoverCharacteristics(peripheral, service: service, error: error)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        MainActor.assumeIsolated {
            owner?.handleDidUpdateNotificationState(peripheral, characteristic: characteristic, error: error)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        MainActor.assumeIsolated {
            owner?.handleDidUpdateValue(peripheral, characteristic: characteristic, data: characteristic.value, error: error)
        }
    }
}
