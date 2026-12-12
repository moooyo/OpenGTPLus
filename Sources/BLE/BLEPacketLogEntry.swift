import Foundation
import GTPlusCore

public enum BLEPacketDirection: String, Sendable {
    case tx = "TX"
    case rx = "RX"
    case system = "SYS"
}

public struct BLEPacketLogEntry: Identifiable, Equatable, Sendable {
    public static let maxLoggedHexBytes = 64

    public let id: UUID
    public let timestamp: Date
    public let direction: BLEPacketDirection
    public let summary: String
    public let hexString: String?
    public let byteCount: Int

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        direction: BLEPacketDirection,
        summary: String,
        data: Data? = nil
    ) {
        self.id = id
        self.timestamp = timestamp
        self.direction = direction
        self.summary = summary
        if let data {
            self.hexString = GTPlusProtocol.hexString(for: data, maxBytes: Self.maxLoggedHexBytes)
            self.byteCount = data.count
        } else {
            self.hexString = nil
            self.byteCount = 0
        }
    }
}

public struct DiscoveredDongle: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let name: String
    public let rssi: Int?
    public let lastSeen: Date

    public init(id: UUID, name: String, rssi: Int?, lastSeen: Date = Date()) {
        self.id = id
        self.name = name
        self.rssi = rssi
        self.lastSeen = lastSeen
    }

    /// USB-C attached dongles typically report strong RSSI (>= -65 dBm).
    public var isWeakSignal: Bool {
        guard let rssi else { return true }
        return rssi < -65
    }
}

public typealias HandshakeProgress = DongleHandshakeEngine.Progress
