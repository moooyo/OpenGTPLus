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

    @Test("Does not offset Hong Kong coordinates and respects manual datum overrides")
    func crossBorderRegionsAndManualOverride() {
        let coordinator = AppCoordinator()

        let hongKong = GeoCoordinate(latitude: 22.2819, longitude: 114.1589)
        coordinator.focus(onMapDisplayCoordinate: hongKong, label: "Central, HK")
        #expect(!coordinator.isChinaDatumConversionActive)
        #expect(coordinator.targetWGS84 == hongKong)
        #expect(coordinator.selectedPlaceLabel == "Central, HK")

        // Manual override forces GCJ-02 -> WGS-84 when needed
        coordinator.datumMode = .forceGCJ02
        #expect(coordinator.isChinaDatumConversionActive)
        #expect(coordinator.targetWGS84 != hongKong)

        // Manual WGS-84 disables shift even in Beijing
        coordinator.datumMode = .forceWGS84
        let beijing = GeoCoordinate(latitude: 39.908722, longitude: 116.397499)
        coordinator.focus(onMapDisplayCoordinate: beijing)
        #expect(!coordinator.isChinaDatumConversionActive)
        #expect(coordinator.targetWGS84 == beijing)
    }

    @Test("Adopts initial CoreLocation sensor altitude until user manually customizes it")
    func sensorAltitudeSyncAndUserOverride() {
        let coordinator = AppCoordinator()
        coordinator.syncInitialAltitudeFromSensor(18.44)
        #expect(coordinator.targetAltitudeMeters == 18.4)
        #expect(!coordinator.hasUserCustomizedAltitude)

        coordinator.setUserAltitude(128.56)
        #expect(coordinator.targetAltitudeMeters == 128.6)
        #expect(coordinator.hasUserCustomizedAltitude)

        // Subsequent sensor updates must not overwrite user's chosen altitude
        coordinator.syncInitialAltitudeFromSensor(20.0)
        #expect(coordinator.targetAltitudeMeters == 128.6)
    }

    @Test("Centers once on initial real location fix without overriding subsequent user navigation")
    func initialLocationAutoCenter() {
        let coordinator = AppCoordinator()
        let shanghai = GeoCoordinate(latitude: 31.230416, longitude: 121.473701)
        coordinator.centerOnInitialLocationIfNeeded(shanghai)
        #expect(abs(coordinator.targetWGS84.latitude - shanghai.latitude) < 1e-4)

        // Second fix must not yank the user back
        let tokyo = GeoCoordinate(latitude: 35.658581, longitude: 139.745433)
        coordinator.centerOnInitialLocationIfNeeded(tokyo)
        #expect(abs(coordinator.targetWGS84.latitude - shanghai.latitude) < 1e-4)
    }
}
