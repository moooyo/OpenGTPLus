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
                Section {
                    ForEach(filteredFavorites) { spot in
                        interactiveSpotRow(spot, canEdit: true)
                    }
                    .onMove { source, destination in
                        coordinator.favoritesStore.moveOffsets(from: source, to: destination)
                    }
                } header: {
                    sectionHeader("Saved Favorites")
                }
                .listSectionSeparator(.hidden)
            } else if searchText.isEmpty {
                Section {
                    HStack(spacing: 14) {
                        Image(systemName: "star")
                            .font(.body.weight(.medium))
                            .foregroundStyle(.secondary)
                            .frame(width: 40, height: 40)
                            .background(Color.secondary.opacity(0.1), in: .circle)

                        VStack(alignment: .leading, spacing: 3) {
                            Text("No Saved Spots")
                                .font(.subheadline.weight(.medium))
                            Text("Tap ☆ on the map to save a place")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 8)
                } header: {
                    sectionHeader("Saved Favorites")
                }
                .listSectionSeparator(.hidden)
            }

            if !filteredPresets.isEmpty {
                Section {
                    ForEach(filteredPresets) { preset in
                        interactiveSpotRow(preset, canEdit: false)
                    }
                } header: {
                    sectionHeader("Presets")
                }
                .listSectionSeparator(.hidden)
            }
        }
        .listStyle(.plain)
        .sheet(item: $editingSpot) { spot in
            editSpotSheet(spot)
                .presentationDetents([.medium])
        }
    }

    private func interactiveSpotRow(_ spot: SavedLocation, canEdit: Bool) -> some View {
        spotRowContent(spot)
            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                Button(role: .destructive) {
                    withAnimation {
                        coordinator.favoritesStore.delete(id: spot.id)
                    }
                } label: {
                    Label("Delete", systemImage: "trash")
                }

                if canEdit {
                    Button {
                        beginEditing(spot)
                    } label: {
                        Label("Edit", systemImage: "pencil")
                    }
                    .tint(.blue)
                }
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

                if canEdit {
                    Button {
                        beginEditing(spot)
                    } label: {
                        Label("Edit", systemImage: "pencil")
                    }
                }

                Button {
                    ClipboardHelper.copyLocal(spot.wgs84.formattedDecimal)
                } label: {
                    Label("Copy Coordinates", systemImage: "doc.on.doc")
                }

                Divider()

                Button(role: .destructive) {
                    withAnimation {
                        coordinator.favoritesStore.delete(id: spot.id)
                    }
                } label: {
                    Label("Delete", systemImage: "trash")
                }
            } preview: {
                contextMenuPreviewCard(spot)
            }
    }

    private func sectionHeader(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.secondary)
            .textCase(nil)
            .padding(.top, 6)
            .padding(.bottom, 2)
    }

    private func isLockedSpot(_ spot: SavedLocation) -> Bool {
        guard let locked = coordinator.lockedWGS84 else { return false }
        return CoordinateTransform.distanceMeters(from: locked, to: spot.wgs84) < 15.0
    }

    private func spotRowContent(_ spot: SavedLocation) -> some View {
        let lockedHere = isLockedSpot(spot)
        return HStack(spacing: 14) {
            Button {
                coordinator.focus(onFavorite: spot)
                onSelectLocation()
            } label: {
                HStack(spacing: 14) {
                    ZStack {
                        Circle()
                            .fill(badgeColor(for: spot, locked: lockedHere).opacity(0.14))
                            .frame(width: 40, height: 40)
                        Image(systemName: lockedHere ? "checkmark" : (spot.isPreset ? "mappin" : "star.fill"))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(badgeColor(for: spot, locked: lockedHere))
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        Text(spot.name)
                            .font(.body.weight(.medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)

                        if !spot.note.isEmpty {
                            Text(spot.note)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }

                        Text(shortCoordinate(spot.wgs84))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.tertiary)
                    }
                    .alignmentGuide(.listRowSeparatorLeading) { dimensions in
                        dimensions[.leading]
                    }

                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if lockedHere {
                Text("Locked")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.green)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.green.opacity(0.14), in: .capsule)
            } else if coordinator.bleManager.state.isReady {
                Button("Lock") {
                    lockSpot(spot)
                }
                .font(.caption.weight(.semibold))
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .controlSize(.small)
                .disabled(!spot.wgs84.isValid || coordinator.bleManager.lockStatus.isSending)
            }
        }
        .padding(.vertical, 8)
    }

    /// Clean opaque rounded card shown when long-pressing an item for `.contextMenu`.
    private func contextMenuPreviewCard(_ spot: SavedLocation) -> some View {
        let lockedHere = isLockedSpot(spot)
        return HStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(badgeColor(for: spot, locked: lockedHere).opacity(0.16))
                    .frame(width: 44, height: 44)
                Image(systemName: lockedHere ? "checkmark" : (spot.isPreset ? "mappin" : "star.fill"))
                    .font(.headline)
                    .foregroundStyle(badgeColor(for: spot, locked: lockedHere))
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(spot.name)
                    .font(.headline)
                    .foregroundStyle(.primary)
                if !spot.note.isEmpty {
                    Text(spot.note)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Text("\(shortCoordinate(spot.wgs84)) · \(String(format: "%.0f m", spot.altitudeMeters))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .frame(minWidth: 280, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground))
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
            List {
                Section {
                    TextField("Location name", text: $editName)
                        .padding(.vertical, 4)
                    TextField("Note (optional)", text: $editNote)
                        .padding(.vertical, 4)
                } header: {
                    sectionHeader("Location")
                }
                .listSectionSeparator(.hidden)

                Section {
                    TextField("45.0", text: $editAltitudeText)
                        .keyboardType(.numbersAndPunctuation)
                        .font(.body.monospacedDigit())
                        .padding(.vertical, 4)
                } header: {
                    sectionHeader("Altitude (m)")
                }
                .listSectionSeparator(.hidden)
            }
            .listStyle(.plain)
            .scrollDismissesKeyboard(.interactively)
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
