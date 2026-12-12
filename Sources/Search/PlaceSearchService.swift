import Foundation
import GTPlusCore
@preconcurrency import MapKit
import Observation

public struct PlaceSuggestion: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let subtitle: String
}

public struct ResolvedPlace: Equatable, Sendable {
    public let name: String
    public let subtitle: String
    public let mapDisplayCoordinate: GeoCoordinate
}

@Observable
@MainActor
public final class PlaceSearchService {
    public var isOfflineOnly: Bool {
        didSet {
            UserDefaults.standard.set(isOfflineOnly, forKey: offlineOnlyDefaultsKey)
            if isOfflineOnly {
                clearSuggestions()
            }
        }
    }

    public private(set) var suggestions: [PlaceSuggestion] = []
    public private(set) var isSearching = false
    public private(set) var lastSearchError: String?

    private let offlineOnlyDefaultsKey = "com.opengtplus.searchOfflineOnly"
    private let completer = MKLocalSearchCompleter()
    private var delegateProxy: SearchCompleterProxy?
    private var completionsByID: [String: MKLocalSearchCompletion] = [:]
    private var activeSearch: MKLocalSearch?

    public init() {
        self.isOfflineOnly = UserDefaults.standard.bool(forKey: offlineOnlyDefaultsKey)
        let proxy = SearchCompleterProxy(owner: self)
        self.delegateProxy = proxy
        self.completer.delegate = proxy
        self.completer.resultTypes = [.address, .pointOfInterest, .query]
    }

    public func updateQuery(_ rawQuery: String, biasRegion: MKCoordinateRegion? = nil) {
        let trimmed = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        lastSearchError = nil

        guard !isOfflineOnly,
              !trimmed.isEmpty,
              CoordinateParser.parse(trimmed) == nil else {
            clearSuggestions()
            return
        }

        if let biasRegion {
            completer.region = biasRegion
        }
        completer.queryFragment = trimmed
    }

    public func clearSuggestions() {
        completer.queryFragment = ""
        suggestions.removeAll()
        completionsByID.removeAll()
        activeSearch?.cancel()
        activeSearch = nil
        isSearching = false
    }

    public func resolve(_ suggestion: PlaceSuggestion) async -> ResolvedPlace? {
        guard !isOfflineOnly, let completion = completionsByID[suggestion.id] else { return nil }
        let request = MKLocalSearch.Request(completion: completion)
        return await executeSearch(request, fallbackTitle: suggestion.title, fallbackSubtitle: suggestion.subtitle)
    }

    public func searchDirect(_ query: String, biasRegion: MKCoordinateRegion? = nil) async -> ResolvedPlace? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !isOfflineOnly, !trimmed.isEmpty else { return nil }
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = trimmed
        if let biasRegion {
            request.region = biasRegion
        }
        return await executeSearch(request, fallbackTitle: trimmed, fallbackSubtitle: "")
    }

    private func executeSearch(
        _ request: MKLocalSearch.Request,
        fallbackTitle: String,
        fallbackSubtitle: String
    ) async -> ResolvedPlace? {
        activeSearch?.cancel()
        isSearching = true
        lastSearchError = nil

        let search = MKLocalSearch(request: request)
        activeSearch = search
        defer {
            if activeSearch === search {
                activeSearch = nil
            }
            isSearching = false
        }

        do {
            let response = try await search.start()
            guard let item = response.mapItems.first else {
                lastSearchError = String(localized: "No matching place found")
                return nil
            }
            let coord = GeoCoordinate(
                latitude: item.location.coordinate.latitude,
                longitude: item.location.coordinate.longitude
            )
            guard coord.isValid else { return nil }
            let name = item.name?.trimmingCharacters(in: .whitespacesAndNewlines)
            let subtitle = item.address?.shortAddress ?? fallbackSubtitle
            return ResolvedPlace(
                name: (name?.isEmpty == false ? name! : fallbackTitle),
                subtitle: subtitle,
                mapDisplayCoordinate: coord
            )
        } catch is CancellationError {
            return nil
        } catch {
            lastSearchError = String(localized: "Place search unavailable (offline or no results)")
            return nil
        }
    }

    fileprivate func handleCompleterResults(_ results: [MKLocalSearchCompletion]) {
        guard !isOfflineOnly else {
            suggestions.removeAll()
            completionsByID.removeAll()
            return
        }
        var mapped: [PlaceSuggestion] = []
        var lookup: [String: MKLocalSearchCompletion] = [:]
        mapped.reserveCapacity(min(results.count, 12))

        for (index, item) in results.prefix(12).enumerated() {
            let id = "\(index)|\(item.title)|\(item.subtitle)"
            lookup[id] = item
            mapped.append(PlaceSuggestion(id: id, title: item.title, subtitle: item.subtitle))
        }
        completionsByID = lookup
        suggestions = mapped
    }

    fileprivate func handleCompleterFailure(_ error: Error) {
        // Stay quiet when offline; offline favorites & coordinate parsing remain usable.
        suggestions.removeAll()
        completionsByID.removeAll()
    }
}

private final class SearchCompleterProxy: NSObject, MKLocalSearchCompleterDelegate, @unchecked Sendable {
    private weak var owner: PlaceSearchService?

    init(owner: PlaceSearchService) {
        self.owner = owner
    }

    func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        let results = completer.results
        MainActor.assumeIsolated {
            owner?.handleCompleterResults(results)
        }
    }

    func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        MainActor.assumeIsolated {
            owner?.handleCompleterFailure(error)
        }
    }
}
