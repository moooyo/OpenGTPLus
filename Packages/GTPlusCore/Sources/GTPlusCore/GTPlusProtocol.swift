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
    public static let locationAckTimeoutSeconds: TimeInterval = 5.0
    public static let maxFramePayloadLength = 252
    public static let maxDownlinkFrameLength = 257
    public static let validAltitudeRange: ClosedRange<Double> = -500.0...10_000.0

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
        guard let sanitized = sanitizePeripheralName(name) else { return false }
        return deviceNamePrefixes.contains { sanitized.hasPrefix($0) }
    }

    /// Strips control/BiDi/newline characters and caps untrusted BLE peripheral names for safe display.
    public static func sanitizePeripheralName(_ raw: String?, maxLength: Int = 32) -> String? {
        guard let raw else { return nil }
        let scalars = raw.unicodeScalars.filter { scalar in
            let v = scalar.value
            // Reject C0/C1 control chars, DEL, and Unicode BiDi format overrides.
            if v < 0x20 || (v >= 0x7F && v <= 0x9F) { return false }
            if (v >= 0x202A && v <= 0x202E) || (v >= 0x2066 && v <= 0x2069) || v == 0x200E || v == 0x200F {
                return false
            }
            return true
        }
        let cleaned = String(String.UnicodeScalarView(scalars))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        return String(cleaned.prefix(maxLength))
    }

    /// Clamps and validates an altitude value into the hardware-safe range, normalizing `-0.0` to `0.0`.
    public static func sanitizeAltitude(_ meters: Double) -> Double? {
        guard meters.isFinite, validAltitudeRange.contains(meters) else { return nil }
        return abs(meters) < 0.05 ? 0.0 : meters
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
        let safePayload = payload.count > maxFramePayloadLength
            ? Array(payload.prefix(maxFramePayloadLength))
            : payload
        let len = UInt8(3 + safePayload.count)
        var bytes: [UInt8] = [0xFF, 0x55, len, command.rawValue]
        bytes.reserveCapacity(safePayload.count + 5)
        bytes.append(contentsOf: safePayload)
        bytes.append(checksum(bytes))
        return Data(bytes)
    }

    /// Formats raw bytes as space-separated lowercase hexadecimal (e.g. `ff 55 04 e1 01 3a`).
    /// Pass `maxBytes` to bound formatting cost for untrusted notifications.
    public static func hexString(for data: Data, maxBytes: Int? = nil) -> String {
        guard !data.isEmpty else { return "" }
        let limit = maxBytes.map { min($0, data.count) } ?? data.count
        var out: [UInt8] = []
        out.reserveCapacity(limit * 3)
        for index in 0..<limit {
            if index > 0 { out.append(0x20) }
            let byte = data[data.index(data.startIndex, offsetBy: index)]
            out.append(hexASCII[Int(byte >> 4)])
            out.append(hexASCII[Int(byte & 0x0F)])
        }
        let hex = String(decoding: out, as: UTF8.self)
        if limit < data.count {
            return "\(hex) … (+\(data.count - limit)B)"
        }
        return hex
    }

    private static let hexASCII: [UInt8] = Array("0123456789abcdef".utf8)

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
    /// Safely clamps non-finite or out-of-range inputs so it never traps or truncates the `*` terminator.
    public static func formatWGSString(latitude: Double, longitude: Double) -> String {
        let safeLat = latitude.isFinite ? max(-90.0, min(90.0, latitude)) : 0.0
        let safeLon = longitude.isFinite ? max(-180.0, min(180.0, longitude)) : 0.0
        let ns = safeLat > 0 ? "N" : "S"
        let ew = safeLon > 0 ? "E" : "W"
        let latDM = formatDM(safeLat, degreeWidth: 2, maxDegrees: 90)
        let lonDM = formatDM(safeLon, degreeWidth: 3, maxDegrees: 180)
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
    /// Non-finite values default to `0.0`; finite values are clamped to `validAltitudeRange`.
    public static func buildAltitudeFrame(meters: Double) -> Data {
        let clamped: Double
        if meters.isFinite {
            let bounded = max(validAltitudeRange.lowerBound, min(validAltitudeRange.upperBound, meters))
            clamped = abs(bounded) < 0.05 ? 0.0 : bounded
        } else {
            clamped = 0.0
        }
        let formatted = String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), clamped)
        return buildFrame(command: .setAltitude, payload: Array(formatted.utf8))
    }

    // MARK: - Downlink Frame Parser

    /// Parses and validates a notification payload received from characteristic `FFF1`.
    /// Enforces header (`FF 55`), declared `LEN` (`bytes[2]`), and 8-bit `CRC` integrity.
    public static func parseDownlink(_ data: Data) -> DownlinkEvent? {
        guard data.count >= 5, data.count <= maxDownlinkFrameLength else { return nil }
        let bytes = [UInt8](data)
        guard bytes[0] == 0xFF, bytes[1] == 0x55 else {
            return nil
        }

        let declaredLen = Int(bytes[2])
        guard declaredLen >= 3, bytes.count == declaredLen + 2 else {
            return nil
        }

        let expectedCRC = checksum(Array(bytes.dropLast()))
        guard bytes[bytes.count - 1] == expectedCRC else {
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
            guard bytes.count >= 6 else { return nil }
            return .ready(statusByte: bytes[4])
        case .memoryAck:
            guard bytes.count >= 6 else { return nil }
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
    private static func formatDM(_ value: Double, degreeWidth: Int, maxDegrees: Int) -> String {
        let absVal = min(Double(maxDegrees), abs(value))
        var degrees = Int(absVal)
        let minutes = (absVal - Double(degrees)) * 60.0
        var minScaled = Int64((minutes * 1_000_000.0).rounded())
        if minScaled >= 60_000_000 {
            degrees = min(maxDegrees, degrees + 1)
            minScaled = 0
        }
        let degStr = String(format: "%0\(degreeWidth)d", degrees)
        let minWhole = minScaled / 1_000_000
        let minFrac = minScaled % 1_000_000
        let minStr = String(format: "%02lld.%06lld", minWhole, minFrac)
        return degStr + minStr
    }
}
