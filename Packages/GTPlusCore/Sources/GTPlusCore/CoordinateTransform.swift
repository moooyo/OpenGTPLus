import Foundation

/// Coordinate datum used when entering or displaying coordinates.
public enum CoordinateDatum: String, CaseIterable, Codable, Sendable, Identifiable {
    case wgs84 = "WGS-84"
    case gcj02 = "GCJ-02"

    public var id: String { rawValue }
}

/// Strategy controlling whether MapKit display coordinates are treated as GCJ-02 before `0xBC` transmission.
public enum CoordinateDatumMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case auto = "auto"
    case forceGCJ02 = "gcj02"
    case forceWGS84 = "wgs84"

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

/// High-accuracy GCJ-02 <-> WGS-84 coordinate conversion for Mainland China MapKit interop.
///
/// Uses an offline Mainland China + Hainan polygon with explicit Hong Kong SAR, Macau SAR,
/// and Taiwan exclusions so neighboring WGS-84 regions (Hong Kong, Macau, Taiwan, Korea, Japan,
/// Southeast Asia) never receive erroneous GCJ-02 shifts.
public enum CoordinateTransform {
    private static let a = 6378245.0
    private static let ee = 0.00669342162296594323

    private struct Point {
        let lat: Double
        let lon: Double
    }

    // MARK: - Mainland China Polygons (Offline)

    /// Mainland China outer border polygon (lat, lon) tracing national borders and coastline.
    private static let mainlandChinaPolygon: [Point] = [
        // Northwest & North border (Xinjiang -> Inner Mongolia -> Heilongjiang)
        Point(lat: 39.46, lon: 73.50),
        Point(lat: 41.20, lon: 75.50),
        Point(lat: 42.20, lon: 80.20),
        Point(lat: 44.90, lon: 79.90),
        Point(lat: 47.00, lon: 82.90),
        Point(lat: 49.18, lon: 87.30),
        Point(lat: 47.70, lon: 90.00),
        Point(lat: 44.80, lon: 95.30),
        Point(lat: 42.60, lon: 96.40),
        Point(lat: 42.00, lon: 101.00),
        Point(lat: 41.80, lon: 105.50),
        Point(lat: 42.50, lon: 109.00),
        Point(lat: 44.00, lon: 112.00),
        Point(lat: 45.20, lon: 116.50),
        Point(lat: 46.70, lon: 119.80),
        Point(lat: 47.80, lon: 115.60),
        Point(lat: 49.85, lon: 116.70),
        Point(lat: 53.56, lon: 121.50),
        Point(lat: 53.30, lon: 125.00),
        Point(lat: 50.25, lon: 127.50),
        Point(lat: 48.40, lon: 135.08),
        // Northeast border (Heilongjiang -> Jilin -> Liaoning)
        Point(lat: 45.00, lon: 133.10),
        Point(lat: 42.42, lon: 130.65),
        Point(lat: 41.99, lon: 128.05),
        Point(lat: 41.40, lon: 126.90),
        Point(lat: 39.80, lon: 124.20),
        // East & Southeast coastline (Liaoning -> Shandong -> Shanghai -> Fujian -> Guangdong)
        Point(lat: 38.65, lon: 121.10),
        Point(lat: 39.00, lon: 119.50),
        Point(lat: 37.80, lon: 120.70),
        Point(lat: 37.45, lon: 122.72),
        Point(lat: 35.80, lon: 120.40),
        Point(lat: 34.40, lon: 119.90),
        Point(lat: 32.10, lon: 121.85),
        Point(lat: 30.85, lon: 122.45),
        Point(lat: 29.80, lon: 122.45),
        Point(lat: 28.00, lon: 121.60),
        Point(lat: 26.80, lon: 120.50),
        Point(lat: 25.40, lon: 119.90),
        Point(lat: 24.40, lon: 118.20),
        Point(lat: 23.55, lon: 117.30),
        Point(lat: 22.80, lon: 116.10),
        Point(lat: 22.42, lon: 114.60),
        Point(lat: 22.54, lon: 114.30),
        Point(lat: 22.52, lon: 113.85),
        Point(lat: 22.25, lon: 113.62),
        Point(lat: 22.00, lon: 113.30),
        Point(lat: 21.55, lon: 111.80),
        Point(lat: 20.20, lon: 110.50),
        Point(lat: 20.20, lon: 109.85),
        Point(lat: 21.45, lon: 109.10),
        Point(lat: 21.48, lon: 108.05),
        // South & Southwest border (Guangxi -> Yunnan -> Tibet -> Xinjiang)
        Point(lat: 22.85, lon: 106.70),
        Point(lat: 22.90, lon: 104.90),
        Point(lat: 22.40, lon: 102.15),
        Point(lat: 21.15, lon: 101.60),
        Point(lat: 21.55, lon: 100.10),
        Point(lat: 23.90, lon: 97.60),
        Point(lat: 25.05, lon: 97.50),
        Point(lat: 28.20, lon: 97.35),
        Point(lat: 27.90, lon: 94.00),
        Point(lat: 27.60, lon: 91.60),
        Point(lat: 27.30, lon: 88.90),
        Point(lat: 27.90, lon: 86.90),
        Point(lat: 28.40, lon: 85.20),
        Point(lat: 30.20, lon: 81.00),
        Point(lat: 32.50, lon: 78.80),
        Point(lat: 35.50, lon: 78.20),
        Point(lat: 36.10, lon: 75.50),
        Point(lat: 37.05, lon: 74.90)
    ]

    /// Hainan Island polygon (uses GCJ-02).
    private static let hainanPolygon: [Point] = [
        Point(lat: 20.16, lon: 110.35),
        Point(lat: 20.02, lon: 110.98),
        Point(lat: 19.30, lon: 110.75),
        Point(lat: 18.65, lon: 110.30),
        Point(lat: 18.12, lon: 109.55),
        Point(lat: 18.30, lon: 108.90),
        Point(lat: 19.10, lon: 108.55),
        Point(lat: 19.95, lon: 109.10),
        Point(lat: 20.05, lon: 109.85)
    ]

    /// Hong Kong SAR exclusion polygon (uses WGS-84 on Apple Maps; keeps Shenzhen Futian/Nanshan inside Mainland).
    private static let hongKongExclusion: [Point] = [
        Point(lat: 22.515, lon: 113.820),
        Point(lat: 22.525, lon: 114.035),
        Point(lat: 22.535, lon: 114.120),
        Point(lat: 22.562, lon: 114.235),
        Point(lat: 22.540, lon: 114.450),
        Point(lat: 22.140, lon: 114.450),
        Point(lat: 22.140, lon: 113.820)
    ]

    /// Macau SAR exclusion polygon (uses WGS-84 on Apple Maps; keeps Zhuhai Xiangzhou inside Mainland).
    private static let macauExclusion: [Point] = [
        Point(lat: 22.219, lon: 113.525),
        Point(lat: 22.219, lon: 113.605),
        Point(lat: 22.100, lon: 113.605),
        Point(lat: 22.100, lon: 113.525)
    ]

    /// Taiwan exclusion polygon (uses WGS-84 on Apple Maps).
    private static let taiwanExclusion: [Point] = [
        Point(lat: 25.45, lon: 119.20),
        Point(lat: 25.45, lon: 122.20),
        Point(lat: 21.75, lon: 122.20),
        Point(lat: 21.75, lon: 119.20)
    ]

    /// Returns whether the coordinate lies within Mainland China (including Hainan) where Apple Maps
    /// uses GCJ-02. Returns `false` for Hong Kong, Macau, Taiwan, Korea, Japan, Southeast Asia, and overseas.
    public static func isInChina(latitude: Double, longitude: Double) -> Bool {
        guard latitude.isFinite, longitude.isFinite else { return false }
        // Fast outer bounding-box rejection
        guard longitude >= 73.4 && longitude <= 135.2 && latitude >= 18.0 && latitude <= 53.65 else {
            return false
        }
        // Explicitly exclude SARs and Taiwan (WGS-84)
        if pointInPolygon(lat: latitude, lon: longitude, polygon: hongKongExclusion)
            || pointInPolygon(lat: latitude, lon: longitude, polygon: macauExclusion)
            || pointInPolygon(lat: latitude, lon: longitude, polygon: taiwanExclusion) {
            return false
        }
        return pointInPolygon(lat: latitude, lon: longitude, polygon: mainlandChinaPolygon)
            || pointInPolygon(lat: latitude, lon: longitude, polygon: hainanPolygon)
    }

    public static func isInChina(_ coordinate: GeoCoordinate) -> Bool {
        isInChina(latitude: coordinate.latitude, longitude: coordinate.longitude)
    }

    /// Evaluates whether GCJ-02 <-> WGS-84 conversion should be applied under the selected `CoordinateDatumMode`.
    public static func shouldApplyGCJ02(for coordinate: GeoCoordinate, mode: CoordinateDatumMode) -> Bool {
        switch mode {
        case .auto:
            return isInChina(coordinate)
        case .forceGCJ02:
            return true
        case .forceWGS84:
            return false
        }
    }

    // MARK: - Conversions

    public static func wgs84ToGcj02(
        latitude: Double,
        longitude: Double,
        force: Bool = false
    ) -> (latitude: Double, longitude: Double) {
        guard force || isInChina(latitude: latitude, longitude: longitude) else {
            return (latitude, longitude)
        }
        let d = delta(latitude: latitude, longitude: longitude)
        return (latitude + d.dLat, longitude + d.dLon)
    }

    public static func wgs84ToGcj02(
        _ coordinate: GeoCoordinate,
        mode: CoordinateDatumMode = .auto
    ) -> GeoCoordinate {
        guard shouldApplyGCJ02(for: coordinate, mode: mode) else { return coordinate }
        let converted = wgs84ToGcj02(latitude: coordinate.latitude, longitude: coordinate.longitude, force: true)
        return GeoCoordinate(latitude: converted.latitude, longitude: converted.longitude)
    }

    /// High-precision iterative GCJ-02 -> WGS-84 inverse conversion (< 1 cm residual error).
    public static func gcj02ToWgs84(
        latitude: Double,
        longitude: Double,
        force: Bool = false
    ) -> (latitude: Double, longitude: Double) {
        guard force || isInChina(latitude: latitude, longitude: longitude) else {
            return (latitude, longitude)
        }
        var wgsLat = latitude
        var wgsLon = longitude
        for _ in 0..<6 {
            let d = delta(latitude: wgsLat, longitude: wgsLon)
            let estLat = wgsLat + d.dLat
            let estLon = wgsLon + d.dLon
            let errLat = estLat - latitude
            let errLon = estLon - longitude
            wgsLat -= errLat
            wgsLon -= errLon
            if abs(errLat) < 1e-10 && abs(errLon) < 1e-10 {
                break
            }
        }
        return (wgsLat, wgsLon)
    }

    public static func gcj02ToWgs84(
        _ coordinate: GeoCoordinate,
        mode: CoordinateDatumMode = .auto
    ) -> GeoCoordinate {
        guard shouldApplyGCJ02(for: coordinate, mode: mode) else { return coordinate }
        let converted = gcj02ToWgs84(latitude: coordinate.latitude, longitude: coordinate.longitude, force: true)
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

    // MARK: - Private Math

    private static func pointInPolygon(lat: Double, lon: Double, polygon: [Point]) -> Bool {
        guard polygon.count >= 3 else { return false }
        var inside = false
        var j = polygon.count - 1
        for i in 0..<polygon.count {
            let pi = polygon[i]
            let pj = polygon[j]
            let intersects = ((pi.lat > lat) != (pj.lat > lat))
                && (lon < (pj.lon - pi.lon) * (lat - pi.lat) / (pj.lat - pi.lat) + pi.lon)
            if intersects {
                inside.toggle()
            }
            j = i
        }
        return inside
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
