import Testing
@testable import GTPlusCore

@Suite("Offline CoordinateParser")
struct CoordinateParserTests {
    @Test("Parses standard decimal coordinates")
    func decimalFormats() {
        let beijing = CoordinateParser.parse("39.908722, 116.397499")
        #expect(beijing == GeoCoordinate(latitude: 39.908722, longitude: 116.397499))

        let fullWidthComma = CoordinateParser.parse("39.908722，116.397499")
        #expect(fullWidthComma == GeoCoordinate(latitude: 39.908722, longitude: 116.397499))

        let applePark = CoordinateParser.parse("37.334606 -122.009102")
        #expect(applePark == GeoCoordinate(latitude: 37.334606, longitude: -122.009102))

        let withHemisphere = CoordinateParser.parse("37.334606° N, 122.009102° W")
        #expect(withHemisphere == GeoCoordinate(latitude: 37.334606, longitude: -122.009102))

        let reversedHemisphere = CoordinateParser.parse("122.009102° W, 37.334606° N")
        #expect(reversedHemisphere == GeoCoordinate(latitude: 37.334606, longitude: -122.009102))
    }

    @Test("Parses DMS and degrees-minutes formats")
    func dmsAndDMFormats() {
        let dms = CoordinateParser.parse(#"39°54'31.4"N, 116°23'51.0"E"#)
        #expect(dms != nil)
        #expect(abs((dms?.latitude ?? 0) - 39.908722) < 0.0001)
        #expect(abs((dms?.longitude ?? 0) - 116.397500) < 0.0001)

        let dm = CoordinateParser.parse("37°20.076360'N 122°00.546120'W")
        #expect(dm != nil)
        #expect(abs((dm?.latitude ?? 0) - 37.334606) < 0.00001)
        #expect(abs((dm?.longitude ?? 0) - (-122.009102)) < 0.00001)
    }

    @Test("Rejects out-of-range and non-coordinate strings")
    func invalidInputs() {
        #expect(CoordinateParser.parse("Tiananmen Square") == nil)
        #expect(CoordinateParser.parse("95.0, 116.0") == nil)
        #expect(CoordinateParser.parse("39.0, 200.0") == nil)
        #expect(CoordinateParser.parse("39.0, 116.0 extra") == nil)
        #expect(CoordinateParser.parse("") == nil)
    }
}
