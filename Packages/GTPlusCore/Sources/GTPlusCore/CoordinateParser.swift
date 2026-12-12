import Foundation

/// Offline parser for pasted latitude/longitude strings in decimal, degrees-minutes, or DMS formats.
/// Anchored and length-bounded to guarantee linear-time execution on untrusted clipboard input.
public enum CoordinateParser {
    public static let maxInputUTF8Length = 256

    // Single DMS or DM component: either prefix hemisphere OR optional suffix hemisphere (never both).
    private static let dmsComponent =
        #"(?:([NSEW])\s*([+-]?\d{1,3})\s*°\s*(\d{1,2}(?:\.\d+)?)\s*'(?:\s*(\d{1,2}(?:\.\d+)?)\s*\")?|([+-]?\d{1,3})\s*°\s*(\d{1,2}(?:\.\d+)?)\s*'(?:\s*(\d{1,2}(?:\.\d+)?)\s*\")?\s*([NSEW])?)"#

    // Single decimal component: either prefix hemisphere OR optional suffix hemisphere (never both).
    private static let decimalComponent =
        #"(?:([NSEW])\s*([+-]?\d{1,3}(?:\.\d+)?)\s*°?|([+-]?\d{1,3}(?:\.\d+)?)\s*°?\s*([NSEW])?)"#

    // Explicit separator between components: comma/semicolon (with optional spaces) OR whitespace.
    private static let separator = #"(?:\s*[,;]\s*|\s+)"#

    private static let dmsPairRegex: NSRegularExpression = {
        try! NSRegularExpression(pattern: "^(?i)\(dmsComponent)\(separator)\(dmsComponent)$")
    }()

    private static let decimalPairRegex: NSRegularExpression = {
        try! NSRegularExpression(pattern: "^(?i)\(decimalComponent)\(separator)\(decimalComponent)$")
    }()

    /// Parses a free-form coordinate pair string into a validated `GeoCoordinate`.
    /// Supports decimal (`39.908722, 116.397499`), hemisphere markers (`37.334606° N, 122.009102° W`,
    /// `N 37.334606 W 122.009102`), degrees-minutes (`39°54.52332'N 116°23.84994'E`),
    /// and DMS (`39°54'31.4"N, 116°23'51.0"E`, `N 39° 54' 31.4" E 116° 23' 51.0"`).
    public static func parse(_ raw: String) -> GeoCoordinate? {
        guard raw.utf8.count <= maxInputUTF8Length else { return nil }

        let trimmed = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "，", with: ",")
            .replacingOccurrences(of: "；", with: ";")
            .replacingOccurrences(of: "′", with: "'")
            .replacingOccurrences(of: "’", with: "'")
            .replacingOccurrences(of: "″", with: "\"")
            .replacingOccurrences(of: "”", with: "\"")
            .replacingOccurrences(of: "º", with: "°")
            .trimmingCharacters(in: CharacterSet(charactersIn: "()[]{}"))
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard !trimmed.isEmpty else { return nil }

        if let dms = parseDMSOrDM(trimmed) {
            return dms.isValid ? dms : nil
        }
        if let decimal = parseDecimal(trimmed) {
            return decimal.isValid ? decimal : nil
        }
        return nil
    }

    // MARK: - DMS / DM

    private struct ParsedComponent {
        let value: Double
        let hemisphere: Character?
    }

    private static func parseDMSOrDM(_ input: String) -> GeoCoordinate? {
        let ns = input as NSString
        let range = NSRange(location: 0, length: ns.length)
        guard let match = dmsPairRegex.firstMatch(in: input, range: range),
              match.range == range else {
            return nil
        }

        // Each dmsComponent defines 8 capture groups (1..8 for first, 9..16 for second).
        guard let first = extractDMSComponent(match, baseIndex: 1, in: ns),
              let second = extractDMSComponent(match, baseIndex: 9, in: ns) else {
            return nil
        }
        return assignLatLon(first: first, second: second)
    }

    private static func extractDMSComponent(_ match: NSTextCheckingResult, baseIndex: Int, in ns: NSString) -> ParsedComponent? {
        let hemi: Character?
        let degStr: String
        let minStr: String
        let secStr: String?

        if let prefixHemi = substring(match, at: baseIndex, in: ns)?.uppercased().first,
           let d = substring(match, at: baseIndex + 1, in: ns),
           let m = substring(match, at: baseIndex + 2, in: ns) {
            hemi = prefixHemi
            degStr = d
            minStr = m
            secStr = substring(match, at: baseIndex + 3, in: ns)
        } else if let d = substring(match, at: baseIndex + 4, in: ns),
                  let m = substring(match, at: baseIndex + 5, in: ns) {
            degStr = d
            minStr = m
            secStr = substring(match, at: baseIndex + 6, in: ns)
            hemi = substring(match, at: baseIndex + 7, in: ns)?.uppercased().first
        } else {
            return nil
        }

        guard let deg = Double(degStr),
              let min = Double(minStr),
              deg.isFinite, min.isFinite,
              min >= 0, min < 60 else {
            return nil
        }

        var sec = 0.0
        if let secStr {
            guard let parsedSec = Double(secStr), parsedSec.isFinite, parsedSec >= 0, parsedSec < 60 else {
                return nil
            }
            sec = parsedSec
        }

        let isNegativeSign = degStr.hasPrefix("-")
        let magnitude = abs(deg) + min / 60.0 + sec / 3600.0
        var signed = isNegativeSign ? -magnitude : magnitude

        if let hemi {
            if hemi == "S" || hemi == "W" {
                signed = -abs(magnitude)
            } else {
                signed = abs(magnitude)
            }
        }
        return ParsedComponent(value: signed, hemisphere: hemi)
    }

    // MARK: - Decimal

    private static func parseDecimal(_ input: String) -> GeoCoordinate? {
        let ns = input as NSString
        let range = NSRange(location: 0, length: ns.length)
        guard let match = decimalPairRegex.firstMatch(in: input, range: range),
              match.range == range else {
            return nil
        }

        // Each decimalComponent defines 4 capture groups (1..4 for first, 5..8 for second).
        guard let first = extractDecimalComponent(match, baseIndex: 1, in: ns),
              let second = extractDecimalComponent(match, baseIndex: 5, in: ns) else {
            return nil
        }
        return assignLatLon(first: first, second: second)
    }

    private static func extractDecimalComponent(_ match: NSTextCheckingResult, baseIndex: Int, in ns: NSString) -> ParsedComponent? {
        let hemi: Character?
        let numStr: String

        if let prefixHemi = substring(match, at: baseIndex, in: ns)?.uppercased().first,
           let n = substring(match, at: baseIndex + 1, in: ns) {
            hemi = prefixHemi
            numStr = n
        } else if let n = substring(match, at: baseIndex + 2, in: ns) {
            numStr = n
            hemi = substring(match, at: baseIndex + 3, in: ns)?.uppercased().first
        } else {
            return nil
        }

        guard var value = Double(numStr), value.isFinite else {
            return nil
        }

        if let hemi {
            if hemi == "S" || hemi == "W" {
                value = -abs(value)
            } else {
                value = abs(value)
            }
        }
        return ParsedComponent(value: value, hemisphere: hemi)
    }

    // MARK: - Assignment

    private static func assignLatLon(first: ParsedComponent, second: ParsedComponent) -> GeoCoordinate? {
        let h1 = first.hemisphere
        let h2 = second.hemisphere

        if h1 == "E" || h1 == "W" || h2 == "N" || h2 == "S" {
            guard (h1 == nil || h1 == "E" || h1 == "W"),
                  (h2 == nil || h2 == "N" || h2 == "S") else {
                return nil
            }
            return GeoCoordinate(latitude: second.value, longitude: first.value)
        }

        if (h1 == "N" || h1 == "S") && (h2 == "N" || h2 == "S") {
            return nil
        }
        return GeoCoordinate(latitude: first.value, longitude: second.value)
    }

    private static func substring(_ match: NSTextCheckingResult, at index: Int, in ns: NSString) -> String? {
        let range = match.range(at: index)
        guard range.location != NSNotFound else { return nil }
        return ns.substring(with: range)
    }
}
