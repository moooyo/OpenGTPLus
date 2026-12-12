import Foundation
import GTPlusCore
import Observation
import SwiftUI

public struct SavedLocation: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public var name: String
    public var note: String
    public var wgs84: GeoCoordinate
    public var altitudeMeters: Double
    public var isPreset: Bool
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        name: String,
        note: String = "",
        wgs84: GeoCoordinate,
        altitudeMeters: Double = 45.0,
        isPreset: Bool = false,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.note = note
        self.wgs84 = wgs84
        self.altitudeMeters = altitudeMeters
        self.isPreset = isPreset
        self.createdAt = createdAt
    }

    /// Coordinate in MapKit display space (GCJ-02 in mainland China, WGS-84 elsewhere).
    public var mapDisplayCoordinate: GeoCoordinate {
        CoordinateTransform.wgs84ToGcj02(wgs84)
    }
}

@Observable
@MainActor
public final class FavoritesStore {
    public private(set) var favorites: [SavedLocation] = []

    /// Built-in offline verification presets anchored to `Accessory-EE0B` captures.
    public var presets: [SavedLocation] {
        [
            SavedLocation(
                id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
                name: String(localized: "Tiananmen Square"),
                note: String(localized: "Beijing · Hardware capture #1"),
                wgs84: GeoCoordinate(latitude: 39.908722, longitude: 116.397499),
                altitudeMeters: 45.0,
                isPreset: true
            ),
            SavedLocation(
                id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!,
                name: String(localized: "Apple Park"),
                note: String(localized: "Cupertino · Hardware capture #2"),
                wgs84: GeoCoordinate(latitude: 37.334606, longitude: -122.009102),
                altitudeMeters: 72.0,
                isPreset: true
            ),
            SavedLocation(
                id: UUID(uuidString: "00000000-0000-0000-0000-000000000003")!,
                name: String(localized: "Tokyo Tower"),
                note: String(localized: "Minato, Tokyo"),
                wgs84: GeoCoordinate(latitude: 35.658581, longitude: 139.745433),
                altitudeMeters: 20.0,
                isPreset: true
            )
        ]
    }

    private let fileURL: URL

    public init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.fileURL = base
                .appendingPathComponent("OpenGTPlus", isDirectory: true)
                .appendingPathComponent("favorites.json")
        }
        load()
    }

    public func add(name: String, note: String = "", wgs84: GeoCoordinate, altitudeMeters: Double) {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { return }
        let spot = SavedLocation(
            name: trimmedName,
            note: note.trimmingCharacters(in: .whitespacesAndNewlines),
            wgs84: wgs84,
            altitudeMeters: altitudeMeters,
            isPreset: false
        )
        favorites.insert(spot, at: 0)
        persist()
    }

    public func delete(id: UUID) {
        favorites.removeAll { $0.id == id }
        persist()
    }

    public func applyReorder(
        _ difference: ReorderDifference<UUID, ReorderableSingleCollectionIdentifier>
    ) {
        switch difference.destination.position {
        case .before(let targetID):
            move(ids: difference.sources, before: targetID)
        case .end:
            move(ids: difference.sources, before: nil)
        }
    }

    public func move(ids: [UUID], before targetID: UUID?) {
        let sourceSet = Set(ids)
        let moving = favorites.filter { sourceSet.contains($0.id) }
        guard !moving.isEmpty else { return }

        var remaining = favorites.filter { !sourceSet.contains($0.id) }
        if let targetID, let insertIndex = remaining.firstIndex(where: { $0.id == targetID }) {
            remaining.insert(contentsOf: moving, at: insertIndex)
        } else {
            remaining.append(contentsOf: moving)
        }
        favorites = remaining
        persist()
    }

    public func filteredFavorites(matching query: String) -> [SavedLocation] {
        filter(favorites, by: query)
    }

    public func filteredPresets(matching query: String) -> [SavedLocation] {
        filter(presets, by: query)
    }

    private func filter(_ items: [SavedLocation], by query: String) -> [SavedLocation] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return items }
        return items.filter { item in
            item.name.localizedStandardContains(trimmed)
                || item.note.localizedStandardContains(trimmed)
                || item.wgs84.formattedDecimal.localizedStandardContains(trimmed)
        }
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([SavedLocation].self, from: data) else {
            return
        }
        favorites = decoded
    }

    private func persist() {
        let directory = fileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(favorites) {
            try? data.write(to: fileURL, options: [.atomic])
        }
    }
}
