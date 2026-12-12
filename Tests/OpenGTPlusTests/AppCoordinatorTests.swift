import CoreLocation
import GTPlusCore
import Testing
@testable import OpenGTPlus

@Suite("AppCoordinator Coordinate Datum & Targeting")
@MainActor
struct AppCoordinatorTests {
    @Test("Applies GCJ-02 -> WGS-84 conversion inside China and passes through outside China")
    func datumConversionInChinaVsOutside() {
        let coordinator = AppCoordinator()

        // Apple Park (outside China): display == WGS-84
        let applePark = GeoCoordinate(latitude: 37.334606, longitude: -122.009102)
        coordinator.focus(onWGS84: applePark, altitudeMeters: 72.0)
        #expect(!coordinator.isChinaDatumConversionActive)
        #expect(coordinator.targetWGS84 == applePark)
        #expect(coordinator.targetAltitudeMeters == 72.0)

        // Beijing Tiananmen (inside China): display is GCJ-02, targetWGS84 converts back to WGS-84
        let beijingWGS = GeoCoordinate(latitude: 39.908722, longitude: 116.397499)
        coordinator.focus(onWGS84: beijingWGS, altitudeMeters: 45.0)
        #expect(coordinator.isChinaDatumConversionActive)
        #expect(coordinator.mapCenterDisplayCoordinate != beijingWGS)
        #expect(abs(coordinator.targetWGS84.latitude - beijingWGS.latitude) < 1e-4)
        #expect(abs(coordinator.targetWGS84.longitude - beijingWGS.longitude) < 1e-4)
    }

    @Test("Focuses correctly when user enters GCJ-02 vs WGS-84 coordinates")
    func manualDatumInput() {
        let coordinator = AppCoordinator()
        let beijingWGS = GeoCoordinate(latitude: 39.908722, longitude: 116.397499)
        let beijingGCJ = CoordinateTransform.wgs84ToGcj02(beijingWGS)

        coordinator.focus(onInput: beijingGCJ, datum: .gcj02, altitudeMeters: 50.0)
        #expect(abs(coordinator.targetWGS84.latitude - beijingWGS.latitude) < 1e-4)
        #expect(abs(coordinator.targetWGS84.longitude - beijingWGS.longitude) < 1e-4)
        #expect(coordinator.targetAltitudeMeters == 50.0)
    }
}
