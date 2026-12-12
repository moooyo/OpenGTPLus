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
    }

    public private(set) var state: ConnectionState = .idle
    public private(set) var handshake = HandshakeProgress()
    public private(set) var lockStatus: LocationLockStatus = .idle
    public private(set) var lastDongleError: String?
    public private(set) var packetLog: [BLEPacketLogEntry] = []
    public private(set) var lastRSSI: Int?

    private let maxLogEntries = 200
    private let serviceUUID = CBUUID(string: GTPlusProtocol.serviceUUID)
    private let notifyUUID = CBUUID(string: GTPlusProtocol.notifyCharacteristicUUID)
    private let writeUUID = CBUUID(string: GTPlusProtocol.writeCharacteristicUUID)

    private var centralManager: CBCentralManager?
    private var delegateProxy: BLEDelegateProxy?
    private var activePeripheral: CBPeripheral?
    private var notifyCharacteristic: CBCharacteristic?
    private var writeCharacteristic: CBCharacteristic?

    private var authTimeoutTask: Task<Void, Never>?
    private var pendingTargetCoordinate: GeoCoordinate?
    private var shouldAutoReconnect = true

    public init() {}

    public func start() {
        guard centralManager == nil else {
            if case .idle = state {
                startScanning()
            }
            return
        }
        let proxy = BLEDelegateProxy(owner: self)
        self.delegateProxy = proxy
        self.centralManager = CBCentralManager(delegate: proxy, queue: nil)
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

        if let peripheral = activePeripheral, peripheral.state == .connected || peripheral.state == .connecting {
            central.cancelPeripheralConnection(peripheral)
        }
        resetPeripheralSession()

        state = .scanning
        appendSystemLog("Scanning for service FFF0 (Accessory- / MapTx)")
        central.scanForPeripherals(
            withServices: [serviceUUID],
            options: [CBCentralManagerScanOptionAllowDuplicatesKey: false]
        )
    }

    public func disconnect() {
        shouldAutoReconnect = false
        centralManager?.stopScan()
        if let peripheral = activePeripheral {
            centralManager?.cancelPeripheralConnection(peripheral)
        }
        resetPeripheralSession()
        state = .idle
        lockStatus = .idle
        appendSystemLog("Disconnected by user")
    }

    public func applyLocation(wgs84: GeoCoordinate, altitudeMeters: Double?) {
        guard let peripheral = activePeripheral,
              let writeChar = writeCharacteristic,
              handshake.isReadyForLocation else {
            lockStatus = .failed(String(localized: "Dongle is not ready yet"))
            return
        }

        lastDongleError = nil
        pendingTargetCoordinate = wgs84
        lockStatus = .sending

        let locationFrame = GTPlusProtocol.buildLocationFrame(
            wgs84Latitude: wgs84.latitude,
            wgs84Longitude: wgs84.longitude
        )
        write(locationFrame, label: "0xBC Location (\(wgs84.formattedDecimal))", to: peripheral, characteristic: writeChar)

        if let altitudeMeters {
            let altitudeFrame = GTPlusProtocol.buildAltitudeFrame(meters: altitudeMeters)
            // Do not block UI on 0xBF, as Accessory-EE0B may not emit 0xBF.
            write(altitudeFrame, label: String(format: "0xBE Altitude (%.1f m)", altitudeMeters), to: peripheral, characteristic: writeChar)
        }
    }

    public func applyAltitude(meters: Double) {
        guard let peripheral = activePeripheral,
              let writeChar = writeCharacteristic,
              handshake.isReadyForLocation else {
            return
        }
        let frame = GTPlusProtocol.buildAltitudeFrame(meters: meters)
        write(frame, label: String(format: "0xBE Altitude (%.1f m)", meters), to: peripheral, characteristic: writeChar)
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

    // MARK: - Internal Delegate Handlers

    fileprivate func handleCentralStateUpdate(_ cbState: CBManagerState) {
        switch cbState {
        case .poweredOn:
            appendSystemLog("Bluetooth powered on")
            startScanning()
        default:
            authTimeoutTask?.cancel()
            resetPeripheralSession()
            updateUnavailableState(for: cbState)
        }
    }

    fileprivate func handleDiscoveredPeripheral(_ peripheral: CBPeripheral, advertisedName: String?, rssi: Int) {
        let name = advertisedName ?? peripheral.name
        guard GTPlusProtocol.matchesPeripheralName(name) else { return }
        let displayName = name ?? "GTPlus Dongle"
        guard activePeripheral == nil else { return }

        lastRSSI = rssi
        activePeripheral = peripheral
        peripheral.delegate = delegateProxy
        centralManager?.stopScan()
        state = .connecting(displayName)
        appendSystemLog("Discovered \(displayName) (RSSI \(rssi) dBm), connecting...")
        centralManager?.connect(peripheral, options: nil)
    }

    fileprivate func handleDidConnect(_ peripheral: CBPeripheral) {
        let name = peripheral.name ?? "GTPlus Dongle"
        handshake.reset()
        state = .handshaking(name)
        appendSystemLog("Connected to \(name); discovering service FFF0")
        peripheral.discoverServices([serviceUUID])
    }

    fileprivate func handleDidFailToConnect(_ peripheral: CBPeripheral, error: Error?) {
        let reason = error?.localizedDescription ?? String(localized: "Unknown connection failure")
        appendSystemLog("Failed to connect: \(reason)")
        resetPeripheralSession()
        state = .error(String(localized: "Connect failed: \(reason)"))
    }

    fileprivate func handleDidDisconnect(_ peripheral: CBPeripheral, error: Error?) {
        let name = peripheral.name ?? "Dongle"
        if let error {
            appendSystemLog("Disconnected from \(name): \(error.localizedDescription)")
        } else {
            appendSystemLog("Disconnected from \(name)")
        }
        resetPeripheralSession()
        lockStatus = .idle

        if shouldAutoReconnect, centralManager?.state == .poweredOn {
            startScanning()
        } else if centralManager?.state == .poweredOn {
            state = .idle
        }
    }

    fileprivate func handleDidDiscoverServices(_ peripheral: CBPeripheral, error: Error?) {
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

        appendSystemLog("Enabling notifications on FFF1 and starting 10s auth timer")
        peripheral.setNotifyValue(true, for: notifyChar)
        startAuthTimeout(for: peripheral)

        // Send 0xA0 UTC BCD time sync right away (hardware may also push unsolicited 0xD5 on subscribe).
        let authFrame = GTPlusProtocol.buildUTCAuthFrame()
        handshake.utcAuthSent = true
        write(authFrame, label: "0xA0 UTC Time Sync", to: peripheral, characteristic: writeChar)
    }

    fileprivate func handleDidUpdateNotificationState(_ peripheral: CBPeripheral, characteristic: CBCharacteristic, error: Error?) {
        if let error {
            let reason = error.localizedDescription
            failHandshake(String(localized: "Notify enable failed: \(reason)"))
            return
        }
        if characteristic.uuid == notifyUUID && characteristic.isNotifying {
            handshake.subscribedNotify = true
            appendSystemLog("FFF1 notifications active")
        }
    }

    fileprivate func handleDidUpdateValue(_ peripheral: CBPeripheral, characteristic: CBCharacteristic, data: Data?, error: Error?) {
        if let error {
            appendSystemLog("RX error: \(error.localizedDescription)")
            return
        }
        guard characteristic.uuid == notifyUUID, let data else { return }

        guard let event = GTPlusProtocol.parseDownlink(data) else {
            appendLog(BLEPacketLogEntry(direction: .rx, summary: "Unrecognized frame", data: data))
            return
        }

        let name = peripheral.name ?? "GTPlus Dongle"

        switch event {
        case .authChallenge:
            appendLog(BLEPacketLogEntry(direction: .rx, summary: "0xA1 Auth Challenge", data: data))
            authTimeoutTask?.cancel()
            handshake.challengeHandled = true
            if let writeChar = writeCharacteristic {
                let response = GTPlusProtocol.buildAuthResponseFrame()
                write(response, label: "0xAA Auth Response", to: peripheral, characteristic: writeChar)
            }

        case .ready(let status):
            appendLog(BLEPacketLogEntry(direction: .rx, summary: String(format: "0xD5 Ready (0x%02X)", status), data: data))
            authTimeoutTask?.cancel()
            handshake.readyReceived = true
            sendOpenMemoryIfNeeded(to: peripheral)
            state = .ready(name)

        case .memoryAck(let status):
            appendLog(BLEPacketLogEntry(direction: .rx, summary: String(format: "0xE2 Memory Mode ACK (0x%02X)", status), data: data))
            authTimeoutTask?.cancel()
            handshake.memoryAckReceived = true
            state = .ready(name)

        case .locationAck(let success, let status):
            appendLog(BLEPacketLogEntry(
                direction: .rx,
                summary: String(format: "0xBD Location ACK (%@, 0x%02X)", success ? "OK" : "FAIL", status),
                data: data
            ))
            if success, let coord = pendingTargetCoordinate {
                lockStatus = .locked(coord, Date())
            } else if success {
                lockStatus = .idle
            } else {
                let codeHex = String(format: "0x%02X", status)
                lockStatus = .failed(String(localized: "Dongle rejected location (\(codeHex))"))
            }

        case .altitudeAck(let success, let status):
            appendLog(BLEPacketLogEntry(
                direction: .rx,
                summary: String(format: "0xBF Altitude ACK (%@, 0x%02X)", success ? "OK" : "FAIL", status),
                data: data
            ))

        case .error(let code, let raw):
            let localizedError = localizedDongleError(code)
            appendLog(BLEPacketLogEntry(
                direction: .rx,
                summary: String(format: "0xCF Error (0x%02X): %@", raw, code.description),
                data: data
            ))
            lastDongleError = localizedError
            if case .sending = lockStatus {
                lockStatus = .failed(localizedError)
            }

        case .unknown(let opcode, _):
            appendLog(BLEPacketLogEntry(
                direction: .rx,
                summary: String(format: "Unknown opcode 0x%02X", opcode),
                data: data
            ))
        }
    }

    // MARK: - Helpers

    private func sendOpenMemoryIfNeeded(to peripheral: CBPeripheral) {
        guard !handshake.openMemorySent, let writeChar = writeCharacteristic else { return }
        handshake.openMemorySent = true
        let frame = GTPlusProtocol.buildOpenMemoryFrame()
        write(frame, label: "0xE1 Open Memory Mode", to: peripheral, characteristic: writeChar)
    }

    private func write(_ data: Data, label: String, to peripheral: CBPeripheral, characteristic: CBCharacteristic) {
        appendLog(BLEPacketLogEntry(direction: .tx, summary: label, data: data))
        peripheral.writeValue(data, for: characteristic, type: .withoutResponse)
    }

    private func startAuthTimeout(for peripheral: CBPeripheral) {
        authTimeoutTask?.cancel()
        authTimeoutTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(GTPlusProtocol.authTimeoutSeconds))
            guard !Task.isCancelled, let self else { return }
            if !self.handshake.isReadyForLocation && !self.handshake.challengeHandled {
                self.failHandshake(String(localized: "Handshake timed out after 10 seconds"))
                self.centralManager?.cancelPeripheralConnection(peripheral)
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
        authTimeoutTask?.cancel()
        lastDongleError = message
        state = .error(message)
        appendSystemLog("Handshake error: \(message)")
    }

    private func resetPeripheralSession() {
        authTimeoutTask?.cancel()
        authTimeoutTask = nil
        activePeripheral?.delegate = nil
        activePeripheral = nil
        notifyCharacteristic = nil
        writeCharacteristic = nil
        pendingTargetCoordinate = nil
        handshake.reset()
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

// MARK: - CoreBluetooth Delegate Proxy

private final class BLEDelegateProxy: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate, @unchecked Sendable {
    private weak var owner: DongleBLEManager?

    init(owner: DongleBLEManager) {
        self.owner = owner
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let cbState = central.state
        Task { @MainActor [weak owner] in
            owner?.handleCentralStateUpdate(cbState)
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
        Task { @MainActor [weak owner] in
            owner?.handleDiscoveredPeripheral(peripheral, advertisedName: advertisedName, rssi: rssiValue)
        }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        Task { @MainActor [weak owner] in
            owner?.handleDidConnect(peripheral)
        }
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        Task { @MainActor [weak owner] in
            owner?.handleDidFailToConnect(peripheral, error: error)
        }
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        Task { @MainActor [weak owner] in
            owner?.handleDidDisconnect(peripheral, error: error)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        Task { @MainActor [weak owner] in
            owner?.handleDidDiscoverServices(peripheral, error: error)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        Task { @MainActor [weak owner] in
            owner?.handleDidDiscoverCharacteristics(peripheral, service: service, error: error)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        Task { @MainActor [weak owner] in
            owner?.handleDidUpdateNotificationState(peripheral, characteristic: characteristic, error: error)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        let data = characteristic.value
        Task { @MainActor [weak owner] in
            owner?.handleDidUpdateValue(peripheral, characteristic: characteristic, data: data, error: error)
        }
    }
}
