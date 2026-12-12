import CoreLocation
import Foundation
import GTPlusCore
import MapKit
import Observation
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Writes text to the iOS pasteboard locally only with automatic expiry.
@MainActor
public enum ClipboardHelper {
    public static func copyLocal(_ text: String, expireAfterSeconds: TimeInterval = 120) {
        UIPasteboard.general.setItems(
            [[UTType.plainText.identifier: text]],
            options: [
                .localOnly: true,
                .expirationDate: Date().addingTimeInterval(expireAfterSeconds)
            ]
        )
    }
}

public enum AppTab: Hashable, Sendable {
    case map
    case favorites
    case settings
    case search
}

public enum MapStyleChoice: String, CaseIterable, Identifiable, Sendable {
    case standard = "Standard"
    case imagery = "Satellite"
    case hybrid = "Hybrid"

    public var id: String { rawValue }

    public var localizedTitle: String {
        switch self {
        case .standard: return String(localized: "Standard")
        case .imagery: return String(localized: "Satellite")
        case .hybrid: return String(localized: "Hybrid")
        }
    }

    public var systemImage: String {
        switch self {
        case .standard: return "map"
        case .imagery: return "globe.americas"
        case .hybrid: return "square.2.layers.3d"
        }
    }

    public var mapStyle: MapStyle {
        switch self {
        case .standard: return .standard(elevation: .flat)
        case .imagery: return .imagery(elevation: .flat)
        case .hybrid: return .hybrid(elevation: .flat)
        }
    }
}

public enum ActiveModal: String, Identifiable, Sendable {
    case diagnostics
    case coordinateInput
    case altitude

    public var id: String { rawValue }
}

@Observable
@MainActor
public final class AppCoordinator {
    public let bleManager = DongleBLEManager()
    public let locationMonitor = LiveLocationMonitor()
    public let favoritesStore = FavoritesStore()
    public let placeSearchService = PlaceSearchService()

    public var selectedTab: AppTab = .map

    /// MapKit display center (GCJ-02 in Mainland China, WGS-84 outside Mainland China).
    public var mapCenterDisplayCoordinate: GeoCoordinate
    public var mapCameraPosition: MapCameraPosition
    public var currentMapRegion: MKCoordinateRegion
    public var mapStyleChoice: MapStyleChoice = .standard
    public var datumMode: CoordinateDatumMode = .auto

    /// Optional name for a searched or tapped spot (cleared when panning away).
    public var selectedPlaceLabel: String?

    public var targetAltitudeMeters: Double = 0.0
    public var hasUserCustomizedAltitude = false
    public var sendAltitudeWithLocation = true
    public var searchQuery = ""

    public var activeModal: ActiveModal?
    public var showSaveFavoriteAlert = false

    private var lastProgrammaticDisplayCenter: GeoCoordinate?
    private var hasCenteredOnInitialFix = false
    private var hasUserInteractedWithMap = false
    private var hasSyncedInitialAltitude = false

    public init() {
        let initialWGS = GeoCoordinate(latitude: 37.334606, longitude: -122.009102)
        let initialDisplay = CoordinateTransform.wgs84ToGcj02(initialWGS)
        let region = MKCoordinateRegion(
            center: CLLocationCoordinate2D(
                latitude: initialDisplay.latitude,
                longitude: initialDisplay.longitude
            ),
            span: MKCoordinateSpan(latitudeDelta: 0.015, longitudeDelta: 0.015)
        )
        self.mapCenterDisplayCoordinate = initialDisplay
        self.currentMapRegion = region
        self.mapCameraPosition = .region(region)

        self.locationMonitor.onLocationUpdate = { [weak self] wgs84 in
            self?.centerOnInitialLocationIfNeeded(wgs84)
        }
        self.locationMonitor.onAltitudeUpdate = { [weak self] measuredMeters in
            self?.syncInitialAltitudeFromSensor(measuredMeters)
        }
    }

    public func startServices() {
        bleManager.start()
        locationMonitor.start()
    }

    /// Centers the map once on the user's real location at launch if they haven't already panned/picked a spot.
    public func centerOnInitialLocationIfNeeded(_ wgs84: GeoCoordinate) {
        guard !hasCenteredOnInitialFix, !hasUserInteractedWithMap, wgs84.isValid else { return }
        hasCenteredOnInitialFix = true
        focus(onWGS84: wgs84)
    }

    /// Adopts the iPhone's live CoreLocation altitude once on launch (avoiding 1 Hz jitter re-renders).
    public func syncInitialAltitudeFromSensor(_ measuredMeters: Double) {
        guard !hasSyncedInitialAltitude, !hasUserCustomizedAltitude,
              let safe = GTPlusProtocol.sanitizeAltitude(measuredMeters) else {
            return
        }
        hasSyncedInitialAltitude = true
        targetAltitudeMeters = (safe * 10.0).rounded() / 10.0
    }

    public func setUserAltitude(_ meters: Double) {
        guard let safe = GTPlusProtocol.sanitizeAltitude(meters) else { return }
        hasUserCustomizedAltitude = true
        let rounded = (safe * 10.0).rounded() / 10.0
        if targetAltitudeMeters != rounded {
            targetAltitudeMeters = rounded
        }
    }

    public func resetAltitudeToCurrentSensor() {
        hasUserCustomizedAltitude = false
        hasSyncedInitialAltitude = false
        if let live = locationMonitor.altitudeMeters {
            syncInitialAltitudeFromSensor(live)
        }
    }

    public var isChinaDatumConversionActive: Bool {
        CoordinateTransform.shouldApplyGCJ02(for: mapCenterDisplayCoordinate, mode: datumMode)
    }

    /// WGS-84 coordinate sent over `0xBC` to the dongle.
    public var targetWGS84: GeoCoordinate {
        CoordinateTransform.gcj02ToWgs84(mapCenterDisplayCoordinate, mode: datumMode)
    }

    public var lockedWGS84: GeoCoordinate? {
        if case .locked(let coord, _) = bleManager.lockStatus {
            return coord
        }
        return nil
    }

    public var lockedDisplayCoordinate: GeoCoordinate? {
        lockedWGS84.map { CoordinateTransform.wgs84ToGcj02($0, mode: datumMode) }
    }

    public var isAccessoryVerified: Bool {
        locationMonitor.isProducedByAccessory
    }

    public func updateMapCamera(from region: MKCoordinateRegion) {
        currentMapRegion = region
        let next = GeoCoordinate(latitude: region.center.latitude, longitude: region.center.longitude)
        guard next.isValid else { return }
        if CoordinateTransform.distanceMeters(from: mapCenterDisplayCoordinate, to: next) > 30.0 {
            hasUserInteractedWithMap = true
        }
        mapCenterDisplayCoordinate = next

        if let anchored = lastProgrammaticDisplayCenter,
           CoordinateTransform.distanceMeters(from: anchored, to: next) > 80.0 {
            selectedPlaceLabel = nil
            lastProgrammaticDisplayCenter = nil
        }
    }

    public func focus(onWGS84 coordinate: GeoCoordinate, altitudeMeters: Double? = nil, label: String? = nil) {
        guard coordinate.isValid else { return }
        let display = CoordinateTransform.wgs84ToGcj02(coordinate, mode: datumMode)
        focus(onMapDisplayCoordinate: display, altitudeMeters: altitudeMeters, label: label)
    }

    /// Focuses directly on a coordinate already in MapKit's display datum (e.g., from `MKLocalSearch`).
    public func focus(
        onMapDisplayCoordinate display: GeoCoordinate,
        altitudeMeters: Double? = nil,
        label: String? = nil
    ) {
        guard display.isValid else { return }
        hasUserInteractedWithMap = true
        if let altitudeMeters, let safeAlt = GTPlusProtocol.sanitizeAltitude(altitudeMeters) {
            hasUserCustomizedAltitude = true
            targetAltitudeMeters = (safeAlt * 10.0).rounded() / 10.0
        }
        mapCenterDisplayCoordinate = display
        selectedPlaceLabel = label
        lastProgrammaticDisplayCenter = label != nil ? display : nil

        let region = MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: display.latitude, longitude: display.longitude),
            span: MKCoordinateSpan(latitudeDelta: 0.008, longitudeDelta: 0.008)
        )
        currentMapRegion = region
        withAnimation(.smooth) {
            mapCameraPosition = .region(region)
        }
    }

    public func focus(onInput coordinate: GeoCoordinate, datum: CoordinateDatum, altitudeMeters: Double? = nil) {
        let wgs84: GeoCoordinate = switch datum {
        case .wgs84: coordinate
        case .gcj02: CoordinateTransform.gcj02ToWgs84(coordinate, mode: .forceGCJ02)
        }
        focus(onWGS84: wgs84, altitudeMeters: altitudeMeters)
    }

    public func focus(onFavorite spot: SavedLocation) {
        focus(onWGS84: spot.wgs84, altitudeMeters: spot.altitudeMeters, label: spot.name)
    }

    public func lockTargetLocation() {
        bleManager.applyLocation(
            wgs84: targetWGS84,
            altitudeMeters: sendAltitudeWithLocation ? targetAltitudeMeters : nil
        )
    }

    public func sendAltitudeOnly() {
        bleManager.applyAltitude(meters: targetAltitudeMeters)
    }

    public func saveCurrentTarget(name: String, note: String = "") {
        favoritesStore.add(
            name: name,
            note: note,
            wgs84: targetWGS84,
            altitudeMeters: targetAltitudeMeters
        )
    }
}
