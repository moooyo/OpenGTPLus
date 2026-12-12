import Foundation

/// Offline parser for pasted latitude/longitude strings in decimal, degrees-minutes, or DMS formats.
public enum CoordinateParser {
    /// Parses a free-form coordinate pair string into a validated `GeoCoordinate`.
    /// Supports decimal (`39.908722, 116.397499`), hemisphere markers (`37.334606° N, 122.009102° W`),
    /// degrees-minutes (`39°54.52332'N 116°23.84994'E`), and DMS (`39°54'31.4"N, 116°23'51.0"E`).
    public static func parse(_ raw: String) -> GeoCoordinate? {
        let trimmed = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "，", with: ",")
            .replacingOccurrences(of: "；", with: ",")
            .replacingOccurrences(of: "′", with: "'")
            .replacingOccurrences(of: "’", with: "'")
            .replacingOccurrences(of: "″", with: "\"")
            .replacingOccurrences(of: "”", with: "\"")
            .replacingOccurrences(of: "º", with: "°")
            .trimmingCharacters(in: CharacterSet(charactersIn: "()[]{}"))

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

    private static func parseDMSOrDM(_ input: String) -> GeoCoordinate? {
        // Matches e.g.:
        //   39°54'31.4"N  or  N 39° 54' 31.4"
        //   39°54.52332'N or  -122°00.54612'
        let pattern = #"(?i)([NSEW])?\s*([+-]?\d{1,3})\s*°\s*(\d{1,2}(?:\.\d+)?)\s*'(?:\s*(\d{1,2}(?:\.\d+)?)\s*\")?\s*([NSEW])?"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = input as NSString
        let matches = regex.matches(in: input, range: NSRange(location: 0, length: ns.length))
        guard matches.count == 2 else { return nil }

        // Ensure no unrelated trailing garbage besides separators and whitespace.
        var consumed = input
        for match in matches.reversed() {
            if let range = Range(match.range, in: consumed) {
                consumed.replaceSubrange(range, with: " ")
            }
        }
        let leftover = consumed.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ",;/")))
        guard leftover.isEmpty else { return nil }

        guard let first = extractDMSComponent(matches[0], in: ns),
              let second = extractDMSComponent(matches[1], in: ns) else {
            return nil
        }

        return assignLatLon(first: first, second: second)
    }

    private struct ParsedComponent {
        let value: Double
        let hemisphere: Character?
    }

    private static func extractDMSComponent(_ match: NSTextCheckingResult, in ns: NSString) -> ParsedComponent? {
        let prefixHemi = substring(match, at: 1, in: ns)?.uppercased().first
        let suffixHemi = substring(match, at: 5, in: ns)?.uppercased().first
        if prefixHemi != nil && suffixHemi != nil { return nil }
        let hemi = prefixHemi ?? suffixHemi

        guard let degStr = substring(match, at: 2, in: ns),
              let minStr = substring(match, at: 3, in: ns),
              let deg = Double(degStr),
              let min = Double(minStr),
              min >= 0, min < 60 else {
            return nil
        }

        var sec = 0.0
        if let secStr = substring(match, at: 4, in: ns) {
            guard let parsedSec = Double(secStr), parsedSec >= 0, parsedSec < 60 else {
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
        // Matches signed or hemisphere-tagged decimal degrees, optional degree symbol.
        let pattern = #"(?i)([NSEW])?\s*([+-]?\d{1,3}(?:\.\d+)?)\s*°?\s*([NSEW])?"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = input as NSString
        let matches = regex.matches(in: input, range: NSRange(location: 0, length: ns.length))
        guard matches.count == 2 else { return nil }

        var consumed = input
        for match in matches.reversed() {
            if let range = Range(match.range, in: consumed) {
                consumed.replaceSubrange(range, with: " ")
            }
        }
        let leftover = consumed.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ",;/")))
        guard leftover.isEmpty else { return nil }

        guard let first = extractDecimalComponent(matches[0], in: ns),
              let second = extractDecimalComponent(matches[1], in: ns) else {
            return nil
        }

        return assignLatLon(first: first, second: second)
    }

    private static func extractDecimalComponent(_ match: NSTextCheckingResult, in ns: NSString) -> ParsedComponent? {
        let prefixHemi = substring(match, at: 1, in: ns)?.uppercased().first
        let suffixHemi = substring(match, at: 3, in: ns)?.uppercased().first
        if prefixHemi != nil && suffixHemi != nil { return nil }
        let hemi = prefixHemi ?? suffixHemi

        guard let numStr = substring(match, at: 2, in: ns),
              var value = Double(numStr) else {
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
            // Reversed order (lon, lat) explicitly marked by hemispheres.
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
