import CoreLocation
import Foundation
import GTPlusCore
import MapKit
import Observation
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Writes text to the iOS pasteboard locally only (no Universal Clipboard Handoff sync) with automatic expiry.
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
        case .standard: return .standard(elevation: .realistic)
        case .imagery: return .imagery(elevation: .realistic)
        case .hybrid: return .hybrid(elevation: .realistic)
        }
    }
}

@Observable
@MainActor
public final class AppCoordinator {
    public let bleManager = DongleBLEManager()
    public let locationMonitor = LiveLocationMonitor()
    public let favoritesStore = FavoritesStore()

    /// MapKit display center (GCJ-02 in mainland China, WGS-84 outside China).
    public var mapCenterDisplayCoordinate: GeoCoordinate
    public var mapCameraPosition: MapCameraPosition
    public var mapStyleChoice: MapStyleChoice = .standard

    public var targetAltitudeMeters: Double = 45.0
    public var sendAltitudeWithLocation = true
    public var favoritesSearchText = ""

    public var showDiagnosticsSheet = false
    public var showCoordinateInputSheet = false
    public var showRestoreGuide = false

    public init() {
        let initialWGS = GeoCoordinate(latitude: 37.334606, longitude: -122.009102)
        let initialDisplay = CoordinateTransform.wgs84ToGcj02(initialWGS)
        self.mapCenterDisplayCoordinate = initialDisplay
        self.mapCameraPosition = .region(
            MKCoordinateRegion(
                center: CLLocationCoordinate2D(
                    latitude: initialDisplay.latitude,
                    longitude: initialDisplay.longitude
                ),
                span: MKCoordinateSpan(latitudeDelta: 0.015, longitudeDelta: 0.015)
            )
        )
    }

    public func startServices() {
        bleManager.start()
        locationMonitor.start()
    }

    /// True when the selected map point falls inside mainland China and requires GCJ-02 -> WGS-84 conversion.
    public var isChinaDatumConversionActive: Bool {
        CoordinateTransform.isInChina(mapCenterDisplayCoordinate)
    }

    /// WGS-84 coordinate that will be sent over `0xBC` to the dongle.
    public var targetWGS84: GeoCoordinate {
        CoordinateTransform.gcj02ToWgs84(mapCenterDisplayCoordinate)
    }

    public var lockedWGS84: GeoCoordinate? {
        if case .locked(let coord, _) = bleManager.lockStatus {
            return coord
        }
        return nil
    }

    public var lockedDisplayCoordinate: GeoCoordinate? {
        lockedWGS84.map(CoordinateTransform.wgs84ToGcj02)
    }

    public var isAccessoryVerified: Bool {
        locationMonitor.isProducedByAccessory
    }

    public func updateMapCenter(from coordinate: CLLocationCoordinate2D) {
        let next = GeoCoordinate(latitude: coordinate.latitude, longitude: coordinate.longitude)
        guard next.isValid else { return }
        mapCenterDisplayCoordinate = next
    }

    public func focus(onWGS84 coordinate: GeoCoordinate, altitudeMeters: Double? = nil) {
        guard coordinate.isValid else { return }
        if let altitudeMeters, let safeAlt = GTPlusProtocol.sanitizeAltitude(altitudeMeters) {
            targetAltitudeMeters = max(-50.0, min(3000.0, safeAlt))
        }
        let display = CoordinateTransform.wgs84ToGcj02(coordinate)
        mapCenterDisplayCoordinate = display
        withAnimation(.smooth) {
            mapCameraPosition = .region(
                MKCoordinateRegion(
                    center: CLLocationCoordinate2D(latitude: display.latitude, longitude: display.longitude),
                    span: MKCoordinateSpan(latitudeDelta: 0.01, longitudeDelta: 0.01)
                )
            )
        }
    }

    public func focus(onInput coordinate: GeoCoordinate, datum: CoordinateDatum, altitudeMeters: Double? = nil) {
        let wgs84: GeoCoordinate = switch datum {
        case .wgs84: coordinate
        case .gcj02: CoordinateTransform.gcj02ToWgs84(coordinate)
        }
        focus(onWGS84: wgs84, altitudeMeters: altitudeMeters)
    }

    public func focus(onFavorite spot: SavedLocation) {
        focus(onWGS84: spot.wgs84, altitudeMeters: spot.altitudeMeters)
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
