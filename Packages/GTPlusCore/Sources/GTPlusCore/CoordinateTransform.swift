import Foundation

/// Coordinate datum used when entering or displaying coordinates.
public enum CoordinateDatum: String, CaseIterable, Codable, Sendable, Identifiable {
    case wgs84 = "WGS-84"
    case gcj02 = "GCJ-02"

    public var id: String { rawValue }
}

/// Pure Swift geographic coordinate value type.
public struct GeoCoordinate: Equatable, Hashable, Codable, Sendable {
    public var latitude: Double
    public var longitude: Double

    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }

    public var isValid: Bool {
        latitude.isFinite && longitude.isFinite
            && latitude >= -90.0 && latitude <= 90.0
            && longitude >= -180.0 && longitude <= 180.0
    }

    public var formattedDecimal: String {
        let latStr = String(format: "%.6f", locale: Locale(identifier: "en_US_POSIX"), latitude)
        let lonStr = String(format: "%.6f", locale: Locale(identifier: "en_US_POSIX"), longitude)
        return "\(latStr), \(lonStr)"
    }

    public var formattedHemisphere: String {
        let latDir = latitude >= 0 ? "N" : "S"
        let lonDir = longitude >= 0 ? "E" : "W"
        let latAbs = String(format: "%.6f", locale: Locale(identifier: "en_US_POSIX"), abs(latitude))
        let lonAbs = String(format: "%.6f", locale: Locale(identifier: "en_US_POSIX"), abs(longitude))
        return "\(latAbs)° \(latDir), \(lonAbs)° \(lonDir)"
    }
}

/// Standard GCJ-02 <-> WGS-84 coordinate conversion for China MapKit interop.
public enum CoordinateTransform {
    private static let a = 6378245.0
    private static let ee = 0.00669342162296594323

    public static func isInChina(latitude: Double, longitude: Double) -> Bool {
        longitude >= 72.004 && longitude <= 137.8347
            && latitude >= 0.8293 && latitude <= 55.8271
    }

    public static func isInChina(_ coordinate: GeoCoordinate) -> Bool {
        isInChina(latitude: coordinate.latitude, longitude: coordinate.longitude)
    }

    public static func wgs84ToGcj02(latitude: Double, longitude: Double) -> (latitude: Double, longitude: Double) {
        guard isInChina(latitude: latitude, longitude: longitude) else {
            return (latitude, longitude)
        }
        let d = delta(latitude: latitude, longitude: longitude)
        return (latitude + d.dLat, longitude + d.dLon)
    }

    public static func wgs84ToGcj02(_ coordinate: GeoCoordinate) -> GeoCoordinate {
        let converted = wgs84ToGcj02(latitude: coordinate.latitude, longitude: coordinate.longitude)
        return GeoCoordinate(latitude: converted.latitude, longitude: converted.longitude)
    }

    public static func gcj02ToWgs84(latitude: Double, longitude: Double) -> (latitude: Double, longitude: Double) {
        guard isInChina(latitude: latitude, longitude: longitude) else {
            return (latitude, longitude)
        }
        let d = delta(latitude: latitude, longitude: longitude)
        return (latitude - d.dLat, longitude - d.dLon)
    }

    public static func gcj02ToWgs84(_ coordinate: GeoCoordinate) -> GeoCoordinate {
        let converted = gcj02ToWgs84(latitude: coordinate.latitude, longitude: coordinate.longitude)
        return GeoCoordinate(latitude: converted.latitude, longitude: converted.longitude)
    }

    /// Great-circle distance in meters using the Haversine formula.
    public static func distanceMeters(from a: GeoCoordinate, to b: GeoCoordinate) -> Double {
        let earthRadius = 6_371_000.0
        let dLat = (b.latitude - a.latitude) * .pi / 180.0
        let dLon = (b.longitude - a.longitude) * .pi / 180.0
        let lat1 = a.latitude * .pi / 180.0
        let lat2 = b.latitude * .pi / 180.0
        let sinHalfLat = sin(dLat / 2.0)
        let sinHalfLon = sin(dLon / 2.0)
        let h = sinHalfLat * sinHalfLat + cos(lat1) * cos(lat2) * sinHalfLon * sinHalfLon
        return 2.0 * earthRadius * asin(min(1.0, sqrt(h)))
    }

    private static func delta(latitude: Double, longitude: Double) -> (dLat: Double, dLon: Double) {
        var dLat = transformLat(x: longitude - 105.0, y: latitude - 35.0)
        var dLon = transformLon(x: longitude - 105.0, y: latitude - 35.0)
        let radLat = latitude / 180.0 * Double.pi
        var magic = sin(radLat)
        magic = 1.0 - ee * magic * magic
        let sqrtMagic = sqrt(magic)
        dLat = (dLat * 180.0) / ((a * (1.0 - ee)) / (magic * sqrtMagic) * Double.pi)
        dLon = (dLon * 180.0) / (a / sqrtMagic * cos(radLat) * Double.pi)
        return (dLat, dLon)
    }

    private static func transformLat(x: Double, y: Double) -> Double {
        var ret = -100.0 + 2.0 * x + 3.0 * y + 0.2 * y * y + 0.1 * x * y + 0.2 * sqrt(abs(x))
        ret += (20.0 * sin(6.0 * x * Double.pi) + 20.0 * sin(2.0 * x * Double.pi)) * 2.0 / 3.0
        ret += (20.0 * sin(y * Double.pi) + 40.0 * sin(y / 3.0 * Double.pi)) * 2.0 / 3.0
        ret += (160.0 * sin(y / 12.0 * Double.pi) + 320.0 * sin(y * Double.pi / 30.0)) * 2.0 / 3.0
        return ret
    }

    private static func transformLon(x: Double, y: Double) -> Double {
        var ret = 300.0 + x + 2.0 * y + 0.1 * x * x + 0.1 * x * y + 0.1 * sqrt(abs(x))
        ret += (20.0 * sin(6.0 * x * Double.pi) + 20.0 * sin(2.0 * x * Double.pi)) * 2.0 / 3.0
        ret += (20.0 * sin(x * Double.pi) + 40.0 * sin(x / 3.0 * Double.pi)) * 2.0 / 3.0
        ret += (150.0 * sin(x / 12.0 * Double.pi) + 300.0 * sin(x / 30.0 * Double.pi)) * 2.0 / 3.0
        return ret
    }
}
