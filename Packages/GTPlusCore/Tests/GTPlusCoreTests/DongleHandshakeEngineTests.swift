import Foundation
import Testing
@testable import GTPlusCore

@Suite("DongleHandshakeEngine State Machine")
struct DongleHandshakeEngineTests {
    @Test("Replays Accessory-EE0B out-of-order capture (early 0xD5 -> 0xE1 -> 0xA0 -> 0xE2 -> 0xA1 -> 0xAA -> 0xBC -> 0xBD)")
    func outOfOrderHardwareCaptureFlow() {
        var engine = DongleHandshakeEngine()
        engine.markNotifySubscribed()

        // Unsolicited 0xD5 pushed immediately on FFF1 subscribe before 0xA0/0xA1.
        let earlyReady = engine.handleDownlink(.ready(statusByte: 0x02))
        #expect(earlyReady.cancelAuthTimeout)
        #expect(earlyReady.becameReady)
        #expect(earlyReady.framesToWrite.count == 1)
        #expect(earlyReady.framesToWrite[0].command == .openMemory)
        #expect(GTPlusProtocol.hexString(for: earlyReady.framesToWrite[0].data) == "ff 55 04 e1 01 3a")
        #expect(engine.progress.openMemorySent)
        #expect(engine.progress.isReadyForLocation)

        // App sends 0xA0 UTC sync.
        let begin = engine.beginHandshake()
        #expect(begin.startAuthTimeout)
        #expect(begin.framesToWrite.count == 1)
        #expect(begin.framesToWrite[0].command == .utcAuth)
        #expect(engine.progress.utcAuthSent)

        // Hardware ACKs memory mode (0xE2) and still sends 0xA1 challenge.
        let memAck = engine.handleDownlink(.memoryAck(statusByte: 0x01))
        #expect(memAck.becameReady)
        #expect(engine.progress.memoryAckReceived)

        let rand: [UInt8] = [0x61, 0xAF, 0x5F, 0xE7, 0x48, 0x1B, 0x89, 0x55, 0x7B, 0xC9]
        let challenge = engine.handleDownlink(.authChallenge(Data([0xFF, 0x55, 0x11, 0xA1, 0x4D])), randomBytes: rand)
        #expect(challenge.cancelAuthTimeout)
        #expect(challenge.framesToWrite.count == 1)
        #expect(challenge.framesToWrite[0].command == .authResponse)
        #expect(GTPlusProtocol.hexString(for: challenge.framesToWrite[0].data) == "ff 55 0e aa 00 61 af 5f e7 48 1b 89 55 7b c9 e7")
        #expect(engine.progress.challengeHandled)

        // Duplicate 0xD5 must NOT re-emit 0xE1 (idempotent).
        let dupReady = engine.handleDownlink(.ready(statusByte: 0x02))
        #expect(dupReady.framesToWrite.isEmpty)

        // Lock Beijing Tiananmen Square + 45.0m altitude.
        let beijing = GeoCoordinate(latitude: 39.908722, longitude: 116.397499)
        let locFrames = engine.prepareLocationFrames(wgs84: beijing, altitudeMeters: 45.0)
        #expect(locFrames?.count == 2)
        #expect(locFrames?[0].command == .setLocation)
        #expect(locFrames?[1].command == .setAltitude)

        // 0xBD ACK confirms lock.
        let locAck = engine.handleDownlink(.locationAck(success: true, statusByte: 0x00))
        #expect(locAck.locationOutcome == .locked(beijing))
        #expect(engine.pendingTargetCoordinate == nil)
    }

    @Test("Rejects location writes prior to handshake completion")
    func blocksLocationBeforeReady() {
        var engine = DongleHandshakeEngine()
        let coord = GeoCoordinate(latitude: 37.334606, longitude: -122.009102)
        #expect(engine.prepareLocationFrames(wgs84: coord, altitudeMeters: nil) == nil)
        #expect(engine.shouldFailOnAuthTimeout())
    }

    @Test("Cancels auth timeout failure once challenge or ready is received")
    func timeoutEvaluation() {
        var engine = DongleHandshakeEngine()
        _ = engine.beginHandshake()
        #expect(engine.shouldFailOnAuthTimeout())

        _ = engine.handleDownlink(.authChallenge(Data([0xFF, 0x55, 0x11, 0xA1, 0x00])))
        #expect(!engine.shouldFailOnAuthTimeout())
    }

    @Test("Handles 0xBD rejection and 0xCF dongle error frames")
    func failureAndErrorHandling() {
        var engine = DongleHandshakeEngine()
        _ = engine.handleDownlink(.ready(statusByte: 0x02))

        let target = GeoCoordinate(latitude: 37.334606, longitude: -122.009102)
        _ = engine.prepareLocationFrames(wgs84: target, altitudeMeters: nil)
        let rejected = engine.handleDownlink(.locationAck(success: false, statusByte: 0x01))
        #expect(rejected.locationOutcome == .rejected(statusByte: 0x01))

        _ = engine.prepareLocationFrames(wgs84: target, altitudeMeters: nil)
        let crcError = engine.handleDownlink(.error(.checksumVerificationFailed, rawCode: 0x04))
        #expect(crcError.dongleError?.code == .checksumVerificationFailed)
        #expect(crcError.locationOutcome == .error(.checksumVerificationFailed, rawCode: 0x04))
        #expect(engine.pendingTargetCoordinate == nil)
    }

    @Test("Reset clears handshake progress and pending target")
    func resetClearsState() {
        var engine = DongleHandshakeEngine()
        engine.markNotifySubscribed()
        _ = engine.handleDownlink(.ready(statusByte: 0x02))
        _ = engine.prepareLocationFrames(wgs84: GeoCoordinate(latitude: 1, longitude: 2), altitudeMeters: nil)

        engine.reset()
        #expect(!engine.progress.isReadyForLocation)
        #expect(!engine.progress.subscribedNotify)
        #expect(!engine.progress.openMemorySent)
        #expect(engine.pendingTargetCoordinate == nil)
    }
}
