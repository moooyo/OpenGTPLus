import GTPlusCore
import SwiftUI

struct FavoritesListView: View {
    @Bindable var coordinator: AppCoordinator
    @Binding var searchText: String
    let onSelectLocation: () -> Void

    private var parsedSearchCoordinate: GeoCoordinate? {
        CoordinateParser.parse(searchText)
    }

    private var filteredFavorites: [SavedLocation] {
        coordinator.favoritesStore.filteredFavorites(matching: searchText)
    }

    private var filteredPresets: [SavedLocation] {
        coordinator.favoritesStore.filteredPresets(matching: searchText)
    }

    var body: some View {
        List {
            if let parsed = parsedSearchCoordinate {
                Section("Parsed Coordinate") {
                    Button {
                        coordinator.focus(onWGS84: parsed)
                        onSelectLocation()
                    } label: {
                        HStack {
                            Image(systemName: "scope")
                                .foregroundStyle(Color.accentColor)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Jump to \(parsed.formattedDecimal)")
                                    .font(.subheadline.monospacedDigit().weight(.semibold))
                                Text("Parsed offline as WGS-84")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "arrow.up.right.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            Section {
                if filteredFavorites.isEmpty {
                    if searchText.isEmpty {
                        ContentUnavailableView(
                            "No Saved Spots",
                            systemImage: "star.slash",
                            description: Text("Move the map crosshair to any location and tap the star button to save it offline.")
                        )
                    } else {
                        Text("No matching saved spots")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    ForEach(filteredFavorites) { spot in
                        spotRow(spot)
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button(role: .destructive) {
                                    coordinator.favoritesStore.delete(id: spot.id)
                                } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                            }
                    }
                    .reorderable()
                }
            } header: {
                Text("Saved Favorites")
            }

            if !filteredPresets.isEmpty {
                Section("Hardware Verification Presets") {
                    ForEach(filteredPresets) { preset in
                        spotRow(preset)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .scrollEdgeEffectStyle(.soft, for: .top)
        .reorderContainer(for: SavedLocation.self, isEnabled: searchText.isEmpty) { difference in
            coordinator.favoritesStore.applyReorder(difference)
        }
    }

    private func spotRow(_ spot: SavedLocation) -> some View {
        HStack(spacing: 12) {
            Button {
                coordinator.focus(onFavorite: spot)
                onSelectLocation()
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: spot.isPreset ? "mappin.and.ellipse" : "star.fill")
                        .foregroundStyle(spot.isPreset ? Color.accentColor : Color.orange)
                        .frame(width: 24)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(spot.name)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        if !spot.note.isEmpty {
                            Text(spot.note)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Text("\(spot.wgs84.formattedDecimal) · \(String(format: "%.0f m", spot.altitudeMeters))")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }

                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if coordinator.bleManager.state.isReady {
                Button {
                    guard spot.wgs84.isValid else { return }
                    coordinator.focus(onFavorite: spot)
                    coordinator.lockTargetLocation()
                    onSelectLocation()
                } label: {
                    Image(systemName: "lock.fill")
                        .font(.caption)
                }
                .buttonStyle(.glass)
                .controlSize(.small)
                .disabled(!spot.wgs84.isValid || coordinator.bleManager.lockStatus.isSending)
                .accessibilityLabel("Lock \(spot.name)")
            }
        }
    }
}
