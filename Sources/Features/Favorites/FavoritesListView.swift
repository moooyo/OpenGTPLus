import GTPlusCore
import SwiftUI

struct FavoritesListView: View {
    @Bindable var coordinator: AppCoordinator
    @Binding var searchText: String
    let onSelectLocation: () -> Void

    @State private var editingSpot: SavedLocation?
    @State private var editName = ""
    @State private var editNote = ""
    @State private var editAltitudeText = ""

    private var filteredFavorites: [SavedLocation] {
        coordinator.favoritesStore.filteredFavorites(matching: searchText)
    }

    private var filteredPresets: [SavedLocation] {
        coordinator.favoritesStore.filteredPresets(matching: searchText)
    }

    var body: some View {
        List {
            if !filteredFavorites.isEmpty {
                Section("Saved Favorites") {
                    ForEach(filteredFavorites) { spot in
                        spotRow(spot)
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button(role: .destructive) {
                                    coordinator.favoritesStore.delete(id: spot.id)
                                } label: {
                                    Label("Delete", systemImage: "trash")
                                }

                                Button {
                                    beginEditing(spot)
                                } label: {
                                    Label("Edit", systemImage: "pencil")
                                }
                                .tint(.blue)
                            }
                            .contextMenu {
                                Button {
                                    coordinator.focus(onFavorite: spot)
                                    onSelectLocation()
                                } label: {
                                    Label("Show on Map", systemImage: "map")
                                }

                                if coordinator.bleManager.state.isReady {
                                    Button {
                                        lockSpot(spot)
                                    } label: {
                                        Label("Lock Location", systemImage: "lock.fill")
                                    }
                                }

                                Button {
                                    beginEditing(spot)
                                } label: {
                                    Label("Edit", systemImage: "pencil")
                                }

                                Button {
                                    ClipboardHelper.copyLocal(spot.wgs84.formattedDecimal)
                                } label: {
                                    Label("Copy Coordinates", systemImage: "doc.on.doc")
                                }

                                Divider()

                                Button(role: .destructive) {
                                    coordinator.favoritesStore.delete(id: spot.id)
                                } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                            }
                    }
                    .reorderable()
                }
            } else if searchText.isEmpty {
                Section("Saved Favorites") {
                    HStack(spacing: 12) {
                        Image(systemName: "star")
                            .font(.title3)
                            .foregroundStyle(.secondary)
                            .frame(width: 34, height: 34)
                            .background(Color.secondary.opacity(0.12), in: .circle)

                        VStack(alignment: .leading, spacing: 2) {
                            Text("No Saved Spots")
                                .font(.subheadline.weight(.medium))
                            Text("Tap ☆ on the map to save a place")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }

            if !filteredPresets.isEmpty {
                Section("Presets") {
                    ForEach(filteredPresets) { preset in
                        spotRow(preset)
                            .contextMenu {
                                Button {
                                    coordinator.focus(onFavorite: preset)
                                    onSelectLocation()
                                } label: {
                                    Label("Show on Map", systemImage: "map")
                                }

                                if coordinator.bleManager.state.isReady {
                                    Button {
                                        lockSpot(preset)
                                    } label: {
                                        Label("Lock Location", systemImage: "lock.fill")
                                    }
                                }

                                Button {
                                    ClipboardHelper.copyLocal(preset.wgs84.formattedDecimal)
                                } label: {
                                    Label("Copy Coordinates", systemImage: "doc.on.doc")
                                }
                            }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollEdgeEffectStyle(.soft, for: .top)
        .reorderContainer(for: SavedLocation.self, isEnabled: searchText.isEmpty) { difference in
            coordinator.favoritesStore.applyReorder(difference)
        }
        .sheet(item: $editingSpot) { spot in
            editSpotSheet(spot)
                .presentationDetents([.medium])
        }
    }

    private func isLockedSpot(_ spot: SavedLocation) -> Bool {
        guard let locked = coordinator.lockedWGS84 else { return false }
        return CoordinateTransform.distanceMeters(from: locked, to: spot.wgs84) < 15.0
    }

    private func spotRow(_ spot: SavedLocation) -> some View {
        let lockedHere = isLockedSpot(spot)
        return HStack(spacing: 12) {
            Button {
                coordinator.focus(onFavorite: spot)
                onSelectLocation()
            } label: {
                HStack(spacing: 12) {
                    ZStack {
                        Circle()
                            .fill(badgeColor(for: spot, locked: lockedHere).opacity(0.15))
                            .frame(width: 36, height: 36)
                        Image(systemName: lockedHere ? "checkmark" : (spot.isPreset ? "mappin" : "star.fill"))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(badgeColor(for: spot, locked: lockedHere))
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text(spot.name)
                            .font(.body.weight(.medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)

                        if !spot.note.isEmpty {
                            Text(spot.note)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }

                        Text(shortCoordinate(spot.wgs84))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.tertiary)
                    }

                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if lockedHere {
                Text("Locked")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.green)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.green.opacity(0.14), in: .capsule)
            } else if coordinator.bleManager.state.isReady {
                Button("Lock") {
                    lockSpot(spot)
                }
                .font(.caption.weight(.semibold))
                .buttonStyle(.glass)
                .controlSize(.small)
                .disabled(!spot.wgs84.isValid || coordinator.bleManager.lockStatus.isSending)
            }
        }
        .padding(.vertical, 2)
    }

    private func badgeColor(for spot: SavedLocation, locked: Bool) -> Color {
        if locked { return .green }
        return spot.isPreset ? .accentColor : .orange
    }

    private func shortCoordinate(_ coord: GeoCoordinate) -> String {
        let lat = String(format: "%.4f", locale: Locale(identifier: "en_US_POSIX"), abs(coord.latitude))
        let lon = String(format: "%.4f", locale: Locale(identifier: "en_US_POSIX"), abs(coord.longitude))
        let ns = coord.latitude >= 0 ? "N" : "S"
        let ew = coord.longitude >= 0 ? "E" : "W"
        return "\(lat)°\(ns), \(lon)°\(ew)"
    }

    private func lockSpot(_ spot: SavedLocation) {
        guard spot.wgs84.isValid else { return }
        coordinator.focus(onFavorite: spot)
        coordinator.lockTargetLocation()
        onSelectLocation()
    }

    private func beginEditing(_ spot: SavedLocation) {
        editName = spot.name
        editNote = spot.note
        editAltitudeText = String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), spot.altitudeMeters)
        editingSpot = spot
    }

    private func editSpotSheet(_ spot: SavedLocation) -> some View {
        let parsedAlt = Double(editAltitudeText.trimmingCharacters(in: .whitespacesAndNewlines))
            .flatMap(GTPlusProtocol.sanitizeAltitude)
        let isValid = !editName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && (editAltitudeText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || parsedAlt != nil)

        return NavigationStack {
            Form {
                Section("Location") {
                    TextField("Location name", text: $editName)
                    TextField("Note (optional)", text: $editNote)
                }

                Section("Altitude (m)") {
                    TextField("45.0", text: $editAltitudeText)
                        .keyboardType(.numbersAndPunctuation)
                        .font(.body.monospacedDigit())
                }
            }
            .navigationTitle("Edit Favorite")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { editingSpot = nil }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        coordinator.favoritesStore.update(
                            id: spot.id,
                            name: editName,
                            note: editNote,
                            altitudeMeters: parsedAlt ?? spot.altitudeMeters
                        )
                        editingSpot = nil
                    }
                    .disabled(!isValid)
                }
            }
        }
    }
}
