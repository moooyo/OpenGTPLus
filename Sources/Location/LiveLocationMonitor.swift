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
            break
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
        if status == .authorizedWhenInUse || status == .authorizedAlways {
            manager?.startUpdatingLocation()
        }
    }

    fileprivate func handleLocations(_ locations: [CLLocation]) {
        guard let latest = locations.last else { return }
        currentCoordinate = GeoCoordinate(
            latitude: latest.coordinate.latitude,
            longitude: latest.coordinate.longitude
        )
        altitudeMeters = latest.verticalAccuracy >= 0 ? latest.altitude : nil
        horizontalAccuracy = latest.horizontalAccuracy >= 0 ? latest.horizontalAccuracy : nil
        isProducedByAccessory = latest.sourceInformation?.isProducedByAccessory ?? false
        isSimulatedBySoftware = latest.sourceInformation?.isSimulatedBySoftware ?? false
        lastUpdated = latest.timestamp
        lastError = nil
    }

    fileprivate func handleError(_ error: Error) {
        lastError = error.localizedDescription
    }
}

private final class LocationDelegateProxy: NSObject, CLLocationManagerDelegate, @unchecked Sendable {
    private weak var owner: LiveLocationMonitor?

    init(owner: LiveLocationMonitor) {
        self.owner = owner
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor [weak owner] in
            owner?.handleAuthorizationChange(status)
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        Task { @MainActor [weak owner] in
            owner?.handleLocations(locations)
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor [weak owner] in
            owner?.handleError(error)
        }
    }
}
