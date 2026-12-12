import Foundation
import GTPlusCore

public enum BLEPacketDirection: String, Sendable {
    case tx = "TX"
    case rx = "RX"
    case system = "SYS"
}

public struct BLEPacketLogEntry: Identifiable, Equatable, Sendable {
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
            self.hexString = GTPlusProtocol.hexString(for: data)
            self.byteCount = data.count
        } else {
            self.hexString = nil
            self.byteCount = 0
        }
    }
}

public struct HandshakeProgress: Equatable, Sendable {
    public var subscribedNotify = false
    public var utcAuthSent = false
    public var challengeHandled = false
    public var readyReceived = false
    public var openMemorySent = false
    public var memoryAckReceived = false

    public var isReadyForLocation: Bool {
        readyReceived || memoryAckReceived
    }

    public mutating func reset() {
        self = HandshakeProgress()
    }
}
