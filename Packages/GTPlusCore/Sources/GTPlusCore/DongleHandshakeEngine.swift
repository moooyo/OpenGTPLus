import Foundation

/// Pure, hardware-independent protocol state machine for the GTPlus / MapMX BLE handshake
/// and location-locking lifecycle (`FFF0` / `FFF1` / `FFF2`).
///
/// Models real-world hardware timing verified against `Accessory-EE0B`, including unsolicited
/// early `0xD5` frames pushed immediately on `FFF1` subscription prior to `0xA0`/`0xA1`.
public struct DongleHandshakeEngine: Equatable, Sendable {
    public struct Progress: Equatable, Sendable {
        public var subscribedNotify = false
        public var utcAuthSent = false
        public var challengeHandled = false
        public var readyReceived = false
        public var openMemorySent = false
        public var memoryAckReceived = false

        public init() {}

        public var isReadyForLocation: Bool {
            readyReceived || memoryAckReceived
        }
    }

    public struct OutgoingFrame: Equatable, Sendable {
        public let command: GTPlusProtocol.UplinkCommand
        public let label: String
        public let data: Data

        public init(command: GTPlusProtocol.UplinkCommand, label: String, data: Data) {
            self.command = command
            self.label = label
            self.data = data
        }
    }

    public enum LocationOutcome: Equatable, Sendable {
        case locked(GeoCoordinate)
        case rejected(statusByte: UInt8)
        case error(GTPlusProtocol.DongleErrorCode, rawCode: UInt8)
    }

    public struct TransitionOutput: Equatable, Sendable {
        public var framesToWrite: [OutgoingFrame] = []
        public var startAuthTimeout = false
        public var cancelAuthTimeout = false
        public var becameReady = false
        public var handshakeFailed = false
        public var locationOutcome: LocationOutcome?
        public var dongleError: (code: GTPlusProtocol.DongleErrorCode, rawCode: UInt8)?

        public init() {}

        public static func == (lhs: TransitionOutput, rhs: TransitionOutput) -> Bool {
            lhs.framesToWrite == rhs.framesToWrite
                && lhs.startAuthTimeout == rhs.startAuthTimeout
                && lhs.cancelAuthTimeout == rhs.cancelAuthTimeout
                && lhs.becameReady == rhs.becameReady
                && lhs.handshakeFailed == rhs.handshakeFailed
                && lhs.locationOutcome == rhs.locationOutcome
                && lhs.dongleError?.code == rhs.dongleError?.code
                && lhs.dongleError?.rawCode == rhs.dongleError?.rawCode
        }
    }

    public private(set) var progress = Progress()
    public private(set) var pendingTargetCoordinate: GeoCoordinate?

    public init() {}

    public mutating func reset() {
        progress = Progress()
        pendingTargetCoordinate = nil
    }

    public mutating func markNotifySubscribed() {
        progress.subscribedNotify = true
    }

    /// Starts the handshake once `FFF1` notifications are active: arm 10s auth timeout (if not already ready)
    /// and emit `0xA0` idempotently.
    public mutating func beginHandshake(date: Date = Date()) -> TransitionOutput {
        var output = TransitionOutput()
        guard !progress.utcAuthSent else { return output }
        output.startAuthTimeout = !progress.isReadyForLocation
        progress.utcAuthSent = true
        let frame = GTPlusProtocol.buildUTCAuthFrame(date: date)
        output.framesToWrite.append(OutgoingFrame(
            command: .utcAuth,
            label: "0xA0 UTC Time Sync",
            data: frame
        ))
        return output
    }

    /// Processes a validated downlink event from `FFF1`.
    public mutating func handleDownlink(
        _ event: GTPlusProtocol.DownlinkEvent,
        randomBytes: [UInt8]? = nil
    ) -> TransitionOutput {
        var output = TransitionOutput()

        switch event {
        case .authChallenge:
            // Respond to at most one challenge per session to prevent TX flooding.
            guard !progress.challengeHandled else { return output }
            progress.challengeHandled = true
            let response = GTPlusProtocol.buildAuthResponseFrame(randomBytes: randomBytes)
            output.framesToWrite.append(OutgoingFrame(
                command: .authResponse,
                label: "0xAA Auth Response",
                data: response
            ))

        case .ready:
            output.cancelAuthTimeout = true
            progress.readyReceived = true
            if !progress.openMemorySent {
                progress.openMemorySent = true
                output.framesToWrite.append(OutgoingFrame(
                    command: .openMemory,
                    label: "0xE1 Open Memory Mode",
                    data: GTPlusProtocol.buildOpenMemoryFrame()
                ))
            }
            output.becameReady = true

        case .memoryAck:
            // Require prior 0xE1 / 0xD5 so an unsolicited 0xE2 cannot bypass handshake.
            guard progress.openMemorySent || progress.readyReceived else { return output }
            output.cancelAuthTimeout = true
            progress.memoryAckReceived = true
            output.becameReady = true

        case .locationAck(let success, let status):
            // Ignore unsolicited 0xBD frames when no lock request is in flight.
            guard let pending = pendingTargetCoordinate else { return output }
            pendingTargetCoordinate = nil
            if success {
                output.locationOutcome = .locked(pending)
            } else {
                output.locationOutcome = .rejected(statusByte: status)
            }

        case .altitudeAck:
            break

        case .error(let code, let raw):
            output.dongleError = (code, raw)
            if !progress.isReadyForLocation {
                output.cancelAuthTimeout = true
                output.handshakeFailed = true
            }
            if pendingTargetCoordinate != nil {
                pendingTargetCoordinate = nil
                output.locationOutcome = .error(code, rawCode: raw)
            }

        case .unknown:
            break
        }

        return output
    }

    /// Builds `0xBC` (and optional `0xBE`) frames if the dongle is ready and inputs are valid.
    public mutating func prepareLocationFrames(
        wgs84: GeoCoordinate,
        altitudeMeters: Double?
    ) -> [OutgoingFrame]? {
        guard progress.isReadyForLocation, wgs84.isValid, pendingTargetCoordinate == nil else {
            return nil
        }

        let safeAltitude: Double?
        if let altitudeMeters {
            guard let sanitized = GTPlusProtocol.sanitizeAltitude(altitudeMeters) else {
                return nil
            }
            safeAltitude = sanitized
        } else {
            safeAltitude = nil
        }

        pendingTargetCoordinate = wgs84

        var frames: [OutgoingFrame] = [
            OutgoingFrame(
                command: .setLocation,
                label: "0xBC Location (\(wgs84.formattedDecimal))",
                data: GTPlusProtocol.buildLocationFrame(
                    wgs84Latitude: wgs84.latitude,
                    wgs84Longitude: wgs84.longitude
                )
            )
        ]

        if let safeAltitude {
            frames.append(OutgoingFrame(
                command: .setAltitude,
                label: String(format: "0xBE Altitude (%.1f m)", locale: Locale(identifier: "en_US_POSIX"), safeAltitude),
                data: GTPlusProtocol.buildAltitudeFrame(meters: safeAltitude)
            ))
        }
        return frames
    }

    /// Clears pending lock state if `0xBD` ACK does not arrive within the timeout window.
    public mutating func failPendingLocationOnTimeout() -> Bool {
        guard pendingTargetCoordinate != nil else { return false }
        pendingTargetCoordinate = nil
        return true
    }

    /// Evaluates whether the 10-second auth timeout should fail the handshake.
    /// Remains armed until the dongle actually reaches a ready state (`0xD5` / `0xE2`).
    public func shouldFailOnAuthTimeout() -> Bool {
        !progress.isReadyForLocation
    }
}
