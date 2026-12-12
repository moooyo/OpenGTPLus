import Foundation
import Testing
@testable import GTPlusCore

@Suite("GTPlusProtocol Hardware Byte Vectors")
struct GTPlusProtocolTests {
    // MARK: - Uplink Hardware Vectors (`Accessory-EE0B`)

    @Test("Open memory mode frame (0xE1) matches hardware capture")
    func openMemoryFrame() {
        let frame = GTPlusProtocol.buildOpenMemoryFrame()
        #expect(GTPlusProtocol.hexString(for: frame) == "ff 55 04 e1 01 3a")
    }

    @Test("Beijing Tiananmen Square 0xBC location frame matches hardware capture")
    func beijingLocationFrame() {
        let frame = GTPlusProtocol.buildLocationFrame(
            wgs84Latitude: 39.908722,
            wgs84Longitude: 116.397499
        )
        #expect(frame.count == 41)
        #expect(
            GTPlusProtocol.hexString(for: frame)
                == "ff 55 27 bc 00 01 24 57 47 53 3a 33 39 35 34 2e 35 32 33 33 32 30 2c 4e 2c 31 31 36 32 33 2e 38 34 39 39 34 30 2c 45 2a 67"
        )
    }

    @Test("Apple Park Cupertino 0xBC location frame matches hardware capture")
    func appleParkLocationFrame() {
        let frame = GTPlusProtocol.buildLocationFrame(
            wgs84Latitude: 37.334606,
            wgs84Longitude: -122.009102
        )
        #expect(frame.count == 41)
        #expect(
            GTPlusProtocol.hexString(for: frame)
                == "ff 55 27 bc 00 01 24 57 47 53 3a 33 37 32 30 2e 30 37 36 33 36 30 2c 4e 2c 31 32 32 30 30 2e 35 34 36 31 32 30 2c 57 2a 5f"
        )
    }

    @Test("Altitude frames (0xBE) for 45.0m and 72.0m match hardware captures")
    func altitudeFrames() {
        let beijingAlt = GTPlusProtocol.buildAltitudeFrame(meters: 45.0)
        #expect(GTPlusProtocol.hexString(for: beijingAlt) == "ff 55 07 be 34 35 2e 30 e0")

        let appleParkAlt = GTPlusProtocol.buildAltitudeFrame(meters: 72.0)
        #expect(GTPlusProtocol.hexString(for: appleParkAlt) == "ff 55 07 be 37 32 2e 30 e0")
    }

    @Test("UTC auth frame (0xA0) encodes packed BCD and 7x 0xFF padding")
    func utcAuthFrame() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let date = calendar.date(from: DateComponents(
            year: 2026, month: 12, day: 12,
            hour: 19, minute: 55, second: 56,
            nanosecond: 795_000_000
        ))!
        let frame = GTPlusProtocol.buildUTCAuthFrame(date: date)
        #expect(frame.count == 19)
        #expect(
            GTPlusProtocol.hexString(for: frame)
                == "ff 55 11 a0 19 55 56 79 12 12 26 ff ff ff ff ff ff ff 85"
        )
    }

    @Test("Auth response frame (0xAA) matches captured vector")
    func authResponseFrame() {
        let rand: [UInt8] = [0x61, 0xAF, 0x5F, 0xE7, 0x48, 0x1B, 0x89, 0x55, 0x7B, 0xC9]
        let frame = GTPlusProtocol.buildAuthResponseFrame(randomBytes: rand)
        #expect(frame.count == 16)
        #expect(
            GTPlusProtocol.hexString(for: frame)
                == "ff 55 0e aa 00 61 af 5f e7 48 1b 89 55 7b c9 e7"
        )
    }

    @Test("Degree-minute formatting preserves leading zeros and handles 60-minute carry")
    func degreeMinuteRoundingAndPadding() {
        // 37.0001° -> 37° 00.006000', -0.0001° -> 000° 00.006000'
        let padded = GTPlusProtocol.formatWGSString(latitude: 3.0001, longitude: -0.0001)
        #expect(padded == "$WGS:0300.006000,N,00000.006000,W*")

        // Near 60.000000 minutes rounds up into next whole degree
        let carry = GTPlusProtocol.formatWGSString(latitude: 37.999999999, longitude: 122.999999999)
        #expect(carry == "$WGS:3800.000000,N,12300.000000,E*")
    }

    // MARK: - Downlink Parsing

    @Test("Parses hardware-captured downlink frames")
    func parseDownlinkEvents() {
        #expect(
            GTPlusProtocol.parseDownlink(Data([0xFF, 0x55, 0x04, 0xD5, 0x02, 0x2F]))
                == .ready(statusByte: 0x02)
        )
        #expect(
            GTPlusProtocol.parseDownlink(Data([0xFF, 0x55, 0x04, 0xE2, 0x01, 0x3B]))
                == .memoryAck(statusByte: 0x01)
        )
        #expect(
            GTPlusProtocol.parseDownlink(Data([0xFF, 0x55, 0x05, 0xBD, 0x00, 0x00, 0x16]))
                == .locationAck(success: true, statusByte: 0x00)
        )
        #expect(
            GTPlusProtocol.parseDownlink(Data([0xFF, 0x55, 0x05, 0xBD, 0x00, 0x01, 0x17]))
                == .locationAck(success: false, statusByte: 0x01)
        )
        #expect(
            GTPlusProtocol.parseDownlink(Data([0xFF, 0x55, 0x04, 0xBF, 0x00, 0x17]))
                == .altitudeAck(success: true, statusByte: 0x00)
        )
        #expect(
            GTPlusProtocol.parseDownlink(Data([0xFF, 0x55, 0x04, 0xCF, 0x04, 0x2B]))
                == .error(.checksumVerificationFailed, rawCode: 0x04)
        )
        #expect(
            GTPlusProtocol.parseDownlink(Data([0xFF, 0x55, 0x04, 0xCF, 0x01, 0x28]))
                == .error(.unsupportedPhone, rawCode: 0x01)
        )
        #expect(
            GTPlusProtocol.parseDownlink(Data([0xFF, 0x55, 0x04, 0xCF, 0x99, 0xC0]))
                == .error(.unknown, rawCode: 0x99)
        )
        #expect(GTPlusProtocol.parseDownlink(Data([0x00, 0x55, 0x04, 0xD5, 0x02, 0x2F])) == nil)
        #expect(GTPlusProtocol.parseDownlink(Data([0xFF, 0x55, 0x02])) == nil)

        // Reject bad CRC
        #expect(GTPlusProtocol.parseDownlink(Data([0xFF, 0x55, 0x05, 0xBD, 0x00, 0x00, 0xFF])) == nil)
        // Reject declared LEN mismatch
        #expect(GTPlusProtocol.parseDownlink(Data([0xFF, 0x55, 0x06, 0xD5, 0x02, 0x31])) == nil)
        // Reject 5-byte payload-less 0xD5 where bytes[4] would be CRC
        let shortReadyCRC = GTPlusProtocol.checksum([0xFF, 0x55, 0x03, 0xD5])
        #expect(GTPlusProtocol.parseDownlink(Data([0xFF, 0x55, 0x03, 0xD5, shortReadyCRC])) == nil)
    }

    @Test("Safely sanitizes non-finite/extreme altitudes, coordinates, and peripheral names")
    func inputHardening() {
        // Non-finite and -0.0 altitudes normalize safely without LEN overflow
        #expect(GTPlusProtocol.hexString(for: GTPlusProtocol.buildAltitudeFrame(meters: .nan)) == "ff 55 06 be 30 2e 30 a6")
        #expect(GTPlusProtocol.hexString(for: GTPlusProtocol.buildAltitudeFrame(meters: -0.02)) == "ff 55 06 be 30 2e 30 a6")
        let hugeAlt = GTPlusProtocol.buildAltitudeFrame(meters: 1e300)
        #expect(hugeAlt.count <= 16)
        #expect(GTPlusProtocol.sanitizeAltitude(.infinity) == nil)
        #expect(GTPlusProtocol.sanitizeAltitude(1e300) == nil)

        // Non-finite / out-of-range coordinates never trap and preserve trailing '*'
        let safeInf = GTPlusProtocol.formatWGSString(latitude: .infinity, longitude: .nan)
        #expect(safeInf.count == 34 && safeInf.hasSuffix("*"))
        let clamped = GTPlusProtocol.formatWGSString(latitude: 120.0, longitude: -250.0)
        #expect(clamped == "$WGS:9000.000000,N,18000.000000,W*")

        // Peripheral name sanitization strips control/BiDi chars and truncates
        #expect(GTPlusProtocol.sanitizePeripheralName("Accessory-\u{202E}EE0B\n\r") == "Accessory-EE0B")
        let longName = "Accessory-" + String(repeating: "X", count: 80)
        #expect((GTPlusProtocol.sanitizePeripheralName(longName)?.count ?? 0) == 32)

        // Hex truncation helper
        let truncated = GTPlusProtocol.hexString(for: Data([0xFF, 0x55, 0x04, 0xE1]), maxBytes: 2)
        #expect(truncated == "ff 55 … (+2B)")
    }

    // MARK: - Coordinate Transform

    @Test("GCJ-02 <-> WGS-84 converts Mainland China with sub-cm precision and excludes HK/Macau/Taiwan/Korea/Japan/SE Asia")
    func coordinateTransformBehavior() {
        // Mainland China cities (including Hainan & Shenzhen/Zhuhai border) must be inside China
        let mainlandCities: [(String, GeoCoordinate)] = [
            ("Beijing", GeoCoordinate(latitude: 39.908722, longitude: 116.397499)),
            ("Shanghai", GeoCoordinate(latitude: 31.230416, longitude: 121.473701)),
            ("Guangzhou", GeoCoordinate(latitude: 23.129110, longitude: 113.264385)),
            ("Shenzhen Futian", GeoCoordinate(latitude: 22.543096, longitude: 114.057865)),
            ("Zhuhai Xiangzhou", GeoCoordinate(latitude: 22.270715, longitude: 113.576726)),
            ("Sanya Hainan", GeoCoordinate(latitude: 18.252847, longitude: 109.511909)),
            ("Chengdu", GeoCoordinate(latitude: 30.572816, longitude: 104.066801)),
            ("Harbin", GeoCoordinate(latitude: 45.803775, longitude: 126.534967)),
            ("Urumqi", GeoCoordinate(latitude: 43.825592, longitude: 87.616848))
        ]

        for (city, wgs) in mainlandCities {
            #expect(CoordinateTransform.isInChina(wgs), "\(city) should be in Mainland China")
            let gcj = CoordinateTransform.wgs84ToGcj02(wgs)
            #expect(gcj != wgs, "\(city) should apply GCJ-02 shift")
            let roundTrip = CoordinateTransform.gcj02ToWgs84(gcj)
            let errMeters = CoordinateTransform.distanceMeters(from: wgs, to: roundTrip)
            #expect(errMeters < 0.05, "\(city) inverse error should be < 5cm (got \(errMeters)m)")
        }

        // Neighboring WGS-84 regions & overseas cities must NOT be shifted
        let wgs84Cities: [(String, GeoCoordinate)] = [
            ("Hong Kong Central", GeoCoordinate(latitude: 22.2819, longitude: 114.1589)),
            ("Hong Kong Airport", GeoCoordinate(latitude: 22.3080, longitude: 113.9185)),
            ("Macau", GeoCoordinate(latitude: 22.1987, longitude: 113.5439)),
            ("Taipei 101", GeoCoordinate(latitude: 25.033964, longitude: 121.564468)),
            ("Kaohsiung", GeoCoordinate(latitude: 22.6273, longitude: 120.3014)),
            ("Seoul", GeoCoordinate(latitude: 37.5665, longitude: 126.9780)),
            ("Osaka", GeoCoordinate(latitude: 34.6937, longitude: 135.5023)),
            ("Fukuoka", GeoCoordinate(latitude: 33.5902, longitude: 130.4017)),
            ("Tokyo Tower", GeoCoordinate(latitude: 35.658581, longitude: 139.745433)),
            ("Bangkok", GeoCoordinate(latitude: 13.7563, longitude: 100.5018)),
            ("Hanoi", GeoCoordinate(latitude: 21.0285, longitude: 105.8542)),
            ("Apple Park", GeoCoordinate(latitude: 37.334606, longitude: -122.009102)),
            ("London", GeoCoordinate(latitude: 51.5074, longitude: -0.1278))
        ]

        for (city, coord) in wgs84Cities {
            #expect(!CoordinateTransform.isInChina(coord), "\(city) must NOT be treated as Mainland China GCJ-02")
            #expect(CoordinateTransform.gcj02ToWgs84(coord) == coord)
            #expect(CoordinateTransform.wgs84ToGcj02(coord) == coord)
        }

        // Explicit datum mode overrides
        let hk = GeoCoordinate(latitude: 22.2819, longitude: 114.1589)
        #expect(CoordinateTransform.gcj02ToWgs84(hk, mode: .forceGCJ02) != hk)
        let bj = GeoCoordinate(latitude: 39.908722, longitude: 116.397499)
        #expect(CoordinateTransform.gcj02ToWgs84(bj, mode: .forceWGS84) == bj)
    }

    @Test("Matches GTPlus and MapTx peripheral name prefixes")
    func peripheralPrefixMatching() {
        #expect(GTPlusProtocol.matchesPeripheralName("Accessory-EE0B"))
        #expect(GTPlusProtocol.matchesPeripheralName("MapTx-001"))
        #expect(!GTPlusProtocol.matchesPeripheralName("AirPods Pro"))
        #expect(!GTPlusProtocol.matchesPeripheralName(nil))
    }
}
