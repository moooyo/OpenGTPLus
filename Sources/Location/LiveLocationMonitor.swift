@preconcurrency import CoreLocation
import Foundation
import GTPlusCore
import Observation

@Observable
@MainActor
public final class LiveLocationMonitor {
    public private(set) var authorizationStatus: CLAuthorizationStatus = .notDetermined
    public private(set) var currentCoordinate: GeoCoordinate?
    public private(set) var altitudeMeters: Double?
    public private(set) var horizontalAccuracy: Double?
    public private(set) var isProducedByAccessory = false
    public private(set) var isSimulatedBySoftware = false
    public private(set) var lastUpdated: Date?
    public private(set) var lastError: String?

    /// Invoked on `@MainActor` whenever a valid coordinate fix arrives.
    public var onLocationUpdate: ((GeoCoordinate) -> Void)?

    /// Invoked on `@MainActor` whenever a valid altitude measurement arrives.
    public var onAltitudeUpdate: ((Double) -> Void)?

    private var manager: CLLocationManager?
    private var delegateProxy: LocationDelegateProxy?

    public init() {}

    public func start() {
        guard manager == nil else { return }
        let locManager = CLLocationManager()
        let proxy = LocationDelegateProxy(owner: self)
        locManager.delegate = proxy
        locManager.desiredAccuracy = kCLLocationAccuracyBest
        locManager.distanceFilter = kCLDistanceFilterNone

        self.delegateProxy = proxy
        self.manager = locManager
        self.authorizationStatus = locManager.authorizationStatus

        switch locManager.authorizationStatus {
        case .notDetermined:
            locManager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways:
            locManager.startUpdatingLocation()
        default:
            clearCachedFix()
        }
    }

    public func requestPermission() {
        manager?.requestWhenInUseAuthorization()
    }

    public func distanceMeters(to targetWGS84: GeoCoordinate) -> Double? {
        guard let currentCoordinate else { return nil }
        return CoordinateTransform.distanceMeters(from: currentCoordinate, to: targetWGS84)
    }

    fileprivate func handleAuthorizationChange(_ status: CLAuthorizationStatus) {
        authorizationStatus = status
        switch status {
        case .authorizedWhenInUse, .authorizedAlways:
            manager?.startUpdatingLocation()
        default:
            manager?.stopUpdatingLocation()
            clearCachedFix()
        }
    }

    fileprivate func handleLocations(_ locations: [CLLocation]) {
        guard let latest = locations.last(where: {
            $0.horizontalAccuracy >= 0 && CLLocationCoordinate2DIsValid($0.coordinate)
        }) else {
            return
        }
        let coord = GeoCoordinate(
            latitude: latest.coordinate.latitude,
            longitude: latest.coordinate.longitude
        )
        guard coord.isValid else { return }

        currentCoordinate = coord
        let validAltitude = latest.verticalAccuracy >= 0 && latest.altitude.isFinite ? latest.altitude : nil
        altitudeMeters = validAltitude
        horizontalAccuracy = latest.horizontalAccuracy.isFinite ? latest.horizontalAccuracy : nil
        isProducedByAccessory = latest.sourceInformation?.isProducedByAccessory ?? false
        isSimulatedBySoftware = latest.sourceInformation?.isSimulatedBySoftware ?? false
        lastUpdated = latest.timestamp
        lastError = nil

        onLocationUpdate?(coord)
        if let validAltitude {
            onAltitudeUpdate?(validAltitude)
        }
    }

    fileprivate func handleError(_ error: Error) {
        lastError = error.localizedDescription
    }

    private func clearCachedFix() {
        currentCoordinate = nil
        altitudeMeters = nil
        horizontalAccuracy = nil
        isProducedByAccessory = false
        isSimulatedBySoftware = false
        lastUpdated = nil
    }
}

private final class LocationDelegateProxy: NSObject, CLLocationManagerDelegate, @unchecked Sendable {
    private weak var owner: LiveLocationMonitor?

    init(owner: LiveLocationMonitor) {
        self.owner = owner
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        MainActor.assumeIsolated {
            owner?.handleAuthorizationChange(manager.authorizationStatus)
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        MainActor.assumeIsolated {
            owner?.handleLocations(locations)
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        MainActor.assumeIsolated {
            owner?.handleError(error)
        }
    }
}
