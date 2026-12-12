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
    public static let maxFavorites = 500
    public static let maxNameLength = 80
    public static let maxNoteLength = 200
    public static let maxFileSizeBytes = 2_000_000

    public private(set) var favorites: [SavedLocation] = []
    public private(set) var dismissedPresetIDs: Set<UUID> = []
    public private(set) var loadError: String?

    private let dismissedPresetsKey = "com.opengtplus.dismissedPresetIDs"

    private let allPresets: [SavedLocation] = [
        SavedLocation(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
            name: String(localized: "Tiananmen Square"),
            note: String(localized: "Beijing, China"),
            wgs84: GeoCoordinate(latitude: 39.908722, longitude: 116.397499),
            altitudeMeters: 45.0,
            isPreset: true,
            createdAt: .distantPast
        ),
        SavedLocation(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!,
            name: String(localized: "Apple Park"),
            note: String(localized: "Cupertino, California"),
            wgs84: GeoCoordinate(latitude: 37.334606, longitude: -122.009102),
            altitudeMeters: 72.0,
            isPreset: true,
            createdAt: .distantPast
        ),
        SavedLocation(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000003")!,
            name: String(localized: "Tokyo Tower"),
            note: String(localized: "Tokyo, Japan"),
            wgs84: GeoCoordinate(latitude: 35.658581, longitude: 139.745433),
            altitudeMeters: 20.0,
            isPreset: true,
            createdAt: .distantPast
        )
    ]

    /// Visible built-in presets (respects user deletions).
    public var presets: [SavedLocation] {
        allPresets.filter { !dismissedPresetIDs.contains($0.id) }
    }

    private let fileURL: URL
    private let persistsDismissedPresets: Bool

    public init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
            self.persistsDismissedPresets = false
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.fileURL = base
                .appendingPathComponent("OpenGTPlus", isDirectory: true)
                .appendingPathComponent("favorites.json")
            self.persistsDismissedPresets = true
            if let saved = UserDefaults.standard.stringArray(forKey: dismissedPresetsKey) {
                self.dismissedPresetIDs = Set(saved.compactMap(UUID.init(uuidString:)))
            }
        }
        load()
    }

    public func add(name: String, note: String = "", wgs84: GeoCoordinate, altitudeMeters: Double) {
        let trimmedName = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.maxNameLength))
        guard !trimmedName.isEmpty, wgs84.isValid, favorites.count < Self.maxFavorites else { return }
        let safeAltitude = GTPlusProtocol.sanitizeAltitude(altitudeMeters) ?? 0.0
        let trimmedNote = String(note.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.maxNoteLength))

        let spot = SavedLocation(
            name: trimmedName,
            note: trimmedNote,
            wgs84: wgs84,
            altitudeMeters: safeAltitude,
            isPreset: false
        )
        favorites.insert(spot, at: 0)
        persist()
    }

    public func update(id: UUID, name: String, note: String, altitudeMeters: Double) {
        let trimmedName = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.maxNameLength))
        guard !trimmedName.isEmpty,
              let index = favorites.firstIndex(where: { $0.id == id }) else {
            return
        }
        favorites[index].name = trimmedName
        favorites[index].note = String(note.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.maxNoteLength))
        if let safeAlt = GTPlusProtocol.sanitizeAltitude(altitudeMeters) {
            favorites[index].altitudeMeters = safeAlt
        }
        persist()
    }

    public func delete(id: UUID) {
        if allPresets.contains(where: { $0.id == id }) {
            dismissedPresetIDs.insert(id)
            if persistsDismissedPresets {
                UserDefaults.standard.set(dismissedPresetIDs.map(\.uuidString), forKey: dismissedPresetsKey)
            }
            return
        }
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

    public func moveOffsets(from source: IndexSet, to destination: Int) {
        favorites.move(fromOffsets: source, toOffset: destination)
        persist()
    }

    public func move(ids: [UUID], before targetID: UUID?) {
        let sourceSet = Set(ids)
        let moving = favorites.filter { sourceSet.contains($0.id) }
        guard !moving.isEmpty else { return }

        // Self-drop is a no-op rather than teleporting to the end.
        if let targetID, sourceSet.contains(targetID) {
            return
        }

        var remaining = favorites.filter { !sourceSet.contains($0.id) }
        if let targetID {
            guard let insertIndex = remaining.firstIndex(where: { $0.id == targetID }) else {
                return
            }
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
        let fm = FileManager.default
        guard fm.fileExists(atPath: fileURL.path) else { return }

        do {
            let attributes = try fm.attributesOfItem(atPath: fileURL.path)
            if let size = attributes[.size] as? Int, size > Self.maxFileSizeBytes {
                backupCorruptFile()
                loadError = String(localized: "Saved favorites file exceeded size limit and was backed up.")
                return
            }

            let data = try Data(contentsOf: fileURL)
            let decoded = try JSONDecoder().decode([SavedLocation].self, from: data)
            var seenIDs = Set<UUID>()
            var sanitized: [SavedLocation] = []
            sanitized.reserveCapacity(min(decoded.count, Self.maxFavorites))

            for var item in decoded {
                guard sanitized.count < Self.maxFavorites else { break }
                guard !seenIDs.contains(item.id), item.wgs84.isValid else { continue }
                let trimmedName = String(item.name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.maxNameLength))
                guard !trimmedName.isEmpty else { continue }

                item.name = trimmedName
                item.note = String(item.note.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.maxNoteLength))
                item.altitudeMeters = GTPlusProtocol.sanitizeAltitude(item.altitudeMeters) ?? 0.0
                item.isPreset = false
                seenIDs.insert(item.id)
                sanitized.append(item)
            }
            favorites = sanitized
            loadError = nil
        } catch {
            backupCorruptFile()
            loadError = String(localized: "Saved favorites file was unreadable and has been backed up.")
        }
    }

    private func backupCorruptFile() {
        let backupURL = fileURL.deletingLastPathComponent().appendingPathComponent("favorites.corrupt.json")
        let fm = FileManager.default
        try? fm.removeItem(at: backupURL)
        try? fm.moveItem(at: fileURL, to: backupURL)
    }

    private func persist() {
        var directory = fileURL.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var dirValues = URLResourceValues()
            dirValues.isExcludedFromBackup = true
            try? directory.setResourceValues(dirValues)

            let data = try JSONEncoder().encode(favorites)
            try data.write(to: fileURL, options: [.atomic, .completeFileProtection])

            var fileURLCopy = fileURL
            var fileValues = URLResourceValues()
            fileValues.isExcludedFromBackup = true
            try? fileURLCopy.setResourceValues(fileValues)
        } catch {
            loadError = error.localizedDescription
        }
    }
}
