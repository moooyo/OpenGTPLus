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

    public enum UplinkCommand: UInt8 {
        case utcAuth = 0xA0
        case authResponse = 0xAA
        case setLocation = 0xBC
        case setAltitude = 0xBE
        case openMemory = 0xE1
    }

    public enum DownlinkCommand: UInt8 {
        case authChallenge = 0xA1
        case locationAck = 0xBD
        case altitudeAck = 0xBF
        case error = 0xCF
        case ready = 0xD5
        case memoryAck = 0xE2
    }

    public enum DongleErrorCode: UInt8, Equatable, CustomStringConvertible {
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

    public enum DownlinkEvent: Equatable {
        case authChallenge(Data)
        case ready(statusByte: UInt8)
        case memoryAck(statusByte: UInt8)
        case locationAck(success: Bool, statusByte: UInt8)
        case altitudeAck(success: Bool, statusByte: UInt8)
        case error(DongleErrorCode, rawCode: UInt8)
        case unknown(opcode: UInt8, raw: Data)
    }

    // MARK: - Primitives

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
        return buildFrame(command: .openMemory, payload: [0x01])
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

/// Standard GCJ-02 <-> WGS-84 coordinate conversion for China MapKit interop.
public enum CoordinateTransform {
    private static let a = 6378245.0
    private static let ee = 0.00669342162296594323

    public static func isInChina(latitude: Double, longitude: Double) -> Bool {
        return longitude >= 72.004 && longitude <= 137.8347
            && latitude >= 0.8293 && latitude <= 55.8271
    }

    public static func wgs84ToGcj02(latitude: Double, longitude: Double) -> (latitude: Double, longitude: Double) {
        guard isInChina(latitude: latitude, longitude: longitude) else {
            return (latitude, longitude)
        }
        let d = delta(latitude: latitude, longitude: longitude)
        return (latitude + d.dLat, longitude + d.dLon)
    }

    public static func gcj02ToWgs84(latitude: Double, longitude: Double) -> (latitude: Double, longitude: Double) {
        guard isInChina(latitude: latitude, longitude: longitude) else {
            return (latitude, longitude)
        }
        let d = delta(latitude: latitude, longitude: longitude)
        return (latitude - d.dLat, longitude - d.dLon)
    }

    private static func delta(latitude: Double, longitude: Double) -> (dLat: Double, dLon: Double) {
        var dLat = transformLat(x: longitude - 105.0, y: latitude - 35.0)
        var dLon = transformLon(x: longitude - 105.0, y: latitude - 35.0)
        let radLat = latitude / 180.0 * Double.pi
        var magic = sin(radLat)
        magic = 1.0 - ee * magic * magic
        let sqrtMagic = sqrt(magic)
        dLat = (dLat * 180.0) / ((a * (1.0 - ee)) / (magic * sqrtMagic) * Double.pi)
        dLon = (dLon * 180.0) / (a / sqrtMagic * cos(radLat) * Double.pi)
        return (dLat, dLon)
    }

    private static func transformLat(x: Double, y: Double) -> Double {
        var ret = -100.0 + 2.0 * x + 3.0 * y + 0.2 * y * y + 0.1 * x * y + 0.2 * sqrt(abs(x))
        ret += (20.0 * sin(6.0 * x * Double.pi) + 20.0 * sin(2.0 * x * Double.pi)) * 2.0 / 3.0
        ret += (20.0 * sin(y * Double.pi) + 40.0 * sin(y / 3.0 * Double.pi)) * 2.0 / 3.0
        ret += (160.0 * sin(y / 12.0 * Double.pi) + 320.0 * sin(y * Double.pi / 30.0)) * 2.0 / 3.0
        return ret
    }

    private static func transformLon(x: Double, y: Double) -> Double {
        var ret = 300.0 + x + 2.0 * y + 0.1 * x * x + 0.1 * x * y + 0.1 * sqrt(abs(x))
        ret += (20.0 * sin(6.0 * x * Double.pi) + 20.0 * sin(2.0 * x * Double.pi)) * 2.0 / 3.0
        ret += (20.0 * sin(x * Double.pi) + 40.0 * sin(x / 3.0 * Double.pi)) * 2.0 / 3.0
        ret += (150.0 * sin(x / 12.0 * Double.pi) + 300.0 * sin(x / 30.0 * Double.pi)) * 2.0 / 3.0
        return ret
    }
}
