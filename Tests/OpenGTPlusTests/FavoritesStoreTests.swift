import Foundation
import GTPlusCore
import SwiftUI
import Testing
@testable import OpenGTPlus

@Suite("FavoritesStore Persistence & Reordering")
@MainActor
struct FavoritesStoreTests {
    private func makeTempStoreURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("OpenGTPlusTests-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("favorites.json")
    }

    @Test("Adds, trims, rejects empty names, persists to disk, and reloads")
    func addPersistAndReload() throws {
        let url = makeTempStoreURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }

        let store = FavoritesStore(fileURL: url)
        #expect(store.favorites.isEmpty)
        #expect(store.presets.count == 3)

        // Blank names are ignored
        store.add(name: "   ", note: "Ignored", wgs84: GeoCoordinate(latitude: 1, longitude: 2), altitudeMeters: 10)
        #expect(store.favorites.isEmpty)

        // Valid spot trims whitespace and inserts at index 0
        let spotA = GeoCoordinate(latitude: 39.908722, longitude: 116.397499)
        let spotB = GeoCoordinate(latitude: 37.334606, longitude: -122.009102)
        store.add(name: "  Office  ", note: "  Main gate  ", wgs84: spotA, altitudeMeters: 45.0)
        store.add(name: "Lab", note: "", wgs84: spotB, altitudeMeters: 72.0)

        #expect(store.favorites.count == 2)
        #expect(store.favorites[0].name == "Lab")
        #expect(store.favorites[1].name == "Office")
        #expect(store.favorites[1].note == "Main gate")

        // Reloading from the same JSON file preserves order and fields
        let reloaded = FavoritesStore(fileURL: url)
        #expect(reloaded.favorites == store.favorites)
    }

    @Test("Deletes favorites and persists removal")
    func deleteFavorite() {
        let url = makeTempStoreURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }

        let store = FavoritesStore(fileURL: url)
        store.add(name: "First", wgs84: GeoCoordinate(latitude: 10, longitude: 20), altitudeMeters: 5)
        store.add(name: "Second", wgs84: GeoCoordinate(latitude: 30, longitude: 40), altitudeMeters: 15)

        let idToDelete = store.favorites[0].id
        store.delete(id: idToDelete)

        #expect(store.favorites.count == 1)
        #expect(store.favorites[0].name == "First")

        let reloaded = FavoritesStore(fileURL: url)
        #expect(reloaded.favorites.count == 1)
        #expect(reloaded.favorites[0].name == "First")

        // Presets can also be deleted cleanly
        let presetID = store.presets[0].id
        store.delete(id: presetID)
        #expect(store.presets.count == 2)
        #expect(!store.presets.contains(where: { $0.id == presetID }))
    }

    @Test("Reorders favorites (.before target and .end) and persists new order")
    func reorderFavorites() {
        let url = makeTempStoreURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }

        let store = FavoritesStore(fileURL: url)
        // add() inserts at index 0 -> order is [C, B, A]
        store.add(name: "A", wgs84: GeoCoordinate(latitude: 1, longitude: 1), altitudeMeters: 0)
        store.add(name: "B", wgs84: GeoCoordinate(latitude: 2, longitude: 2), altitudeMeters: 0)
        store.add(name: "C", wgs84: GeoCoordinate(latitude: 3, longitude: 3), altitudeMeters: 0)

        let idC = store.favorites[0].id
        let idB = store.favorites[1].id
        let idA = store.favorites[2].id

        // Move C to end -> [B, A, C]
        store.move(ids: [idC], before: nil)
        #expect(store.favorites.map(\.name) == ["B", "A", "C"])

        // Move A before B -> [A, B, C]
        store.move(ids: [idA], before: idB)
        #expect(store.favorites.map(\.name) == ["A", "B", "C"])

        // Self-drop and unknown targetID must be no-ops (never teleport to end)
        store.move(ids: [idA], before: idA)
        #expect(store.favorites.map(\.name) == ["A", "B", "C"])
        store.move(ids: [idA], before: UUID())
        #expect(store.favorites.map(\.name) == ["A", "B", "C"])

        // Reload confirms persisted order
        let reloaded = FavoritesStore(fileURL: url)
        #expect(reloaded.favorites.map(\.name) == ["A", "B", "C"])
    }

    @Test("Backs up corrupt JSON instead of silently wiping and excludes file from iCloud backup")
    func corruptRecoveryAndPrivacyProtection() throws {
        let url = makeTempStoreURL()
        let dir = url.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: dir) }

        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("{not valid json".utf8).write(to: url)

        let store = FavoritesStore(fileURL: url)
        #expect(store.favorites.isEmpty)
        #expect(store.loadError != nil)
        let backupURL = dir.appendingPathComponent("favorites.corrupt.json")
        #expect(FileManager.default.fileExists(atPath: backupURL.path))

        // Non-finite altitude and invalid coordinate are safely sanitized/rejected so JSON encoding never breaks
        store.add(name: "BadCoord", wgs84: GeoCoordinate(latitude: .nan, longitude: 0), altitudeMeters: 10)
        #expect(store.favorites.isEmpty)
        store.add(name: "SafeAlt", wgs84: GeoCoordinate(latitude: 37.33, longitude: -122.01), altitudeMeters: .infinity)
        #expect(store.favorites.count == 1)
        #expect(store.favorites[0].altitudeMeters == 0.0)

        let values = try url.resourceValues(forKeys: [.isExcludedFromBackupKey])
        #expect(values.isExcludedFromBackup == true)
    }

    @Test("Filters favorites and presets offline by name, note, and coordinate text")
    func offlineFiltering() {
        let url = makeTempStoreURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }

        let store = FavoritesStore(fileURL: url)
        store.add(
            name: "West Lake",
            note: "Hangzhou Scenic Spot",
            wgs84: GeoCoordinate(latitude: 30.2590, longitude: 120.1303),
            altitudeMeters: 12
        )

        #expect(store.filteredFavorites(matching: "").count == 1)
        #expect(store.filteredFavorites(matching: "hangzhou").count == 1)
        #expect(store.filteredFavorites(matching: "30.259").count == 1)
        #expect(store.filteredFavorites(matching: "nonexistent").isEmpty)

        #expect(store.filteredPresets(matching: "37.334606").count == 1)
        #expect(store.filteredPresets(matching: "39.908722").count == 1)
    }
}
