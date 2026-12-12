import Foundation

/// Wire-level BLE protocol codec for GTPlus / MapMX USB-C GPS dongles (`FFF0` / `FFF1` / `FFF2`).
/// Hardware-verified against `Accessory-EE0B`.
public enum GTPlusProtocol {
    public static let serviceUUID = "FFF0"
    public static let notifyCharacteristicUUID = "FFF1"
    public static let writeCharacteristicUUID = "FFF2"
    public static let deviceNamePrefixes = ["Accessory-", "MapTx"]

    public static let frameHeader: [UInt8] = [0xFF, 0x55]
    public static let authTimeoutSeconds: TimeInterval = 10.0

    // MARK: - Opcodes

    public enum UplinkCommand: UInt8, Sendable, CaseIterable {
        case utcAuth = 0xA0
        case authResponse = 0xAA
        case setLocation = 0xBC
        case setAltitude = 0xBE
        case openMemory = 0xE1

        public var label: String {
            switch self {
            case .utcAuth: return "0xA0 UTC Auth"
            case .authResponse: return "0xAA Auth Resp"
            case .setLocation: return "0xBC Location"
            case .setAltitude: return "0xBE Altitude"
            case .openMemory: return "0xE1 Memory Mode"
            }
        }
    }

    public enum DownlinkCommand: UInt8, Sendable, CaseIterable {
        case authChallenge = 0xA1
        case locationAck = 0xBD
        case altitudeAck = 0xBF
        case error = 0xCF
        case ready = 0xD5
        case memoryAck = 0xE2

        public var label: String {
            switch self {
            case .authChallenge: return "0xA1 Challenge"
            case .locationAck: return "0xBD Loc ACK"
            case .altitudeAck: return "0xBF Alt ACK"
            case .error: return "0xCF Error"
            case .ready: return "0xD5 Ready"
            case .memoryAck: return "0xE2 Memory ACK"
            }
        }
    }

    public enum DongleErrorCode: UInt8, Equatable, Sendable, CustomStringConvertible {
        case unsupportedPhone = 0x01
        case mfiReadFailed = 0x02
        case iapOpenFailed = 0x03
        case checksumVerificationFailed = 0x04
        case unknown = 0xFF

        public var description: String {
            switch self {
            case .unsupportedPhone: return "Phone does not support this accessory (0x01)"
            case .mfiReadFailed: return "MFi authentication read failed (0x02)"
            case .iapOpenFailed: return "iAP interface open failed (0x03)"
            case .checksumVerificationFailed: return "Checksum / data verification failed (0x04)"
            case .unknown: return "Unknown / location error"
            }
        }
    }

    public enum DownlinkEvent: Equatable, Sendable {
        case authChallenge(Data)
        case ready(statusByte: UInt8)
        case memoryAck(statusByte: UInt8)
        case locationAck(success: Bool, statusByte: UInt8)
        case altitudeAck(success: Bool, statusByte: UInt8)
        case error(DongleErrorCode, rawCode: UInt8)
        case unknown(opcode: UInt8, raw: Data)
    }

    // MARK: - Primitives

    /// Returns whether a BLE peripheral name matches known GTPlus / MapMX prefixes.
    public static func matchesPeripheralName(_ name: String?) -> Bool {
        guard let name else { return false }
        return deviceNamePrefixes.contains { name.hasPrefix($0) }
    }

    /// Packed BCD encoding for integers in 0...99.
    public static func encodeBCD(_ value: Int) -> UInt8 {
        let clamped = max(0, min(99, value))
        return UInt8(((clamped / 10) << 4) | (clamped % 10))
    }

    /// Low-8-bit sum of all bytes (including `0xFF 0x55` header).
    public static func checksum(_ bytes: [UInt8]) -> UInt8 {
        var sum = 0
        for b in bytes {
            sum = (sum + Int(b)) & 0xFF
        }
        return UInt8(sum)
    }

    /// Wraps a command and payload into `[0xFF, 0x55, LEN, CMD, PAYLOAD..., CRC]`.
    public static func buildFrame(command: UplinkCommand, payload: [UInt8]) -> Data {
        let len = UInt8((3 + payload.count) & 0xFF)
        var bytes: [UInt8] = [0xFF, 0x55, len, command.rawValue]
        bytes.append(contentsOf: payload)
        bytes.append(checksum(bytes))
        return Data(bytes)
    }

    /// Formats raw bytes as space-separated lowercase hexadecimal (e.g. `ff 55 04 e1 01 3a`).
    public static func hexString(for data: Data) -> String {
        data.map { byte in
            let hi = hexDigits[Int(byte >> 4)]
            let lo = hexDigits[Int(byte & 0x0F)]
            return String([hi, lo])
        }.joined(separator: " ")
    }

    private static let hexDigits: [Character] = Array("0123456789abcdef")

    // MARK: - Uplink Frame Builders

    /// Builds the 19-byte `0xA0` UTC time sync / auth initiation frame.
    public static func buildUTCAuthFrame(date: Date = Date()) -> Data {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second, .nanosecond], from: date)
        let centiseconds = ((c.nanosecond ?? 0) / 10_000_000) % 100
        let payload: [UInt8] = [
            encodeBCD(c.hour ?? 0),
            encodeBCD(c.minute ?? 0),
            encodeBCD(c.second ?? 0),
            encodeBCD(centiseconds),
            encodeBCD(c.day ?? 1),
            encodeBCD(c.month ?? 1),
            encodeBCD((c.year ?? 2026) % 100),
            0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF
        ]
        return buildFrame(command: .utcAuth, payload: payload)
    }

    /// Builds the 16-byte `0xAA` response to a `0xA1` auth challenge.
    public static func buildAuthResponseFrame(randomBytes: [UInt8]? = nil) -> Data {
        var rand = randomBytes ?? (0..<10).map { _ in UInt8.random(in: 0...255) }
        if rand.count < 10 {
            rand.append(contentsOf: repeatElement(UInt8(0), count: 10 - rand.count))
        } else if rand.count > 10 {
            rand = Array(rand.prefix(10))
        }
        return buildFrame(command: .authResponse, payload: [0x00] + rand)
    }

    /// Builds the fixed 6-byte `0xE1` open-memory-mode frame (`FF 55 04 E1 01 3A`).
    public static func buildOpenMemoryFrame() -> Data {
        buildFrame(command: .openMemory, payload: [0x01])
    }

    /// Formats a WGS-84 coordinate into the `$WGS:<latDM>,<N|S>,<lonDM>,<E|W>*` payload string.
    public static func formatWGSString(latitude: Double, longitude: Double) -> String {
        let ns = latitude > 0 ? "N" : "S"
        let ew = longitude > 0 ? "E" : "W"
        let latDM = formatDM(latitude, degreeWidth: 2)
        let lonDM = formatDM(longitude, degreeWidth: 3)
        let raw = "$WGS:\(latDM),\(ns),\(lonDM),\(ew)*"
        return raw.padding(toLength: 34, withPad: " ", startingAt: 0)
    }

    /// Builds the 41-byte `0xBC` WGS-84 target location frame.
    public static func buildLocationFrame(wgs84Latitude: Double, wgs84Longitude: Double) -> Data {
        let wgsString = formatWGSString(latitude: wgs84Latitude, longitude: wgs84Longitude)
        var payload: [UInt8] = [0x00, 0x01]
        payload.append(contentsOf: wgsString.utf8.prefix(34))
        while payload.count < 36 {
            payload.append(0x20)
        }
        return buildFrame(command: .setLocation, payload: payload)
    }

    /// Builds the variable-length `0xBE` altitude frame (`"%.1f"` ASCII meters).
    public static func buildAltitudeFrame(meters: Double) -> Data {
        let formatted = String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), meters)
        return buildFrame(command: .setAltitude, payload: Array(formatted.utf8))
    }

    // MARK: - Downlink Frame Parser

    /// Parses a notification payload received from characteristic `FFF1`.
    public static func parseDownlink(_ data: Data) -> DownlinkEvent? {
        let bytes = [UInt8](data)
        guard bytes.count >= 5, bytes[0] == 0xFF, bytes[1] == 0x55 else {
            return nil
        }
        let opcode = bytes[3]
        guard let cmd = DownlinkCommand(rawValue: opcode) else {
            return .unknown(opcode: opcode, raw: data)
        }
        switch cmd {
        case .authChallenge:
            return .authChallenge(data)
        case .ready:
            return .ready(statusByte: bytes[4])
        case .memoryAck:
            return .memoryAck(statusByte: bytes[4])
        case .locationAck:
            guard bytes.count >= 7 else { return nil }
            return .locationAck(success: bytes[5] == 0x00, statusByte: bytes[5])
        case .altitudeAck:
            guard bytes.count >= 6 else { return nil }
            return .altitudeAck(success: bytes[4] == 0x00, statusByte: bytes[4])
        case .error:
            guard bytes.count >= 6 else { return nil }
            let raw = bytes[4]
            let code = DongleErrorCode(rawValue: raw) ?? .unknown
            return .error(code, rawCode: raw)
        }
    }

    // MARK: - Helpers

    /// Locale-safe integer-scaled degree-minute formatting.
    /// Avoids `NSString` localized float formatting dropping zero-padding.
    private static func formatDM(_ value: Double, degreeWidth: Int) -> String {
        let absVal = abs(value)
        var degrees = Int(absVal)
        let minutes = (absVal - Double(degrees)) * 60.0
        var minScaled = Int64((minutes * 1_000_000.0).rounded())
        if minScaled >= 60_000_000 {
            degrees += 1
            minScaled -= 60_000_000
        }
        let degStr = String(format: "%0\(degreeWidth)d", degrees)
        let minWhole = minScaled / 1_000_000
        let minFrac = minScaled % 1_000_000
        let minStr = String(format: "%02lld.%06lld", minWhole, minFrac)
        return degStr + minStr
    }
}
