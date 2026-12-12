import GTPlusCore
import SwiftUI

/// Unified place & coordinate search sheet powered by Apple's native `MKLocalSearch`
/// with automatic offline fallback for saved favorites, presets, and pasted coordinates.
struct PlaceSearchSheet: View {
    @Bindable var coordinator: AppCoordinator
    @Environment(\.dismiss) private var dismiss

    private var parsedCoordinate: GeoCoordinate? {
        CoordinateParser.parse(coordinator.searchQuery)
    }

    private var matchingFavorites: [SavedLocation] {
        coordinator.favoritesStore.filteredFavorites(matching: coordinator.searchQuery)
    }

    private var matchingPresets: [SavedLocation] {
        coordinator.favoritesStore.filteredPresets(matching: coordinator.searchQuery)
    }

    var body: some View {
        NavigationStack {
            List {
                if let parsed = parsedCoordinate {
                    Section("Parsed Coordinate") {
                        Button {
                            coordinator.focus(onWGS84: parsed)
                            dismiss()
                        } label: {
                            HStack(spacing: 12) {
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

                if !coordinator.placeSearchService.isOfflineOnly {
                    if coordinator.placeSearchService.isSearching {
                        Section("Apple Maps Search") {
                            HStack(spacing: 10) {
                                ProgressView()
                                    .controlSize(.small)
                                Text("Locating place…")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    } else if !coordinator.placeSearchService.suggestions.isEmpty {
                        Section("Apple Maps Places") {
                            ForEach(coordinator.placeSearchService.suggestions) { suggestion in
                                Button {
                                    selectSuggestion(suggestion)
                                } label: {
                                    HStack(spacing: 12) {
                                        Image(systemName: "mappin.circle.fill")
                                            .foregroundStyle(Color.accentColor)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(suggestion.title)
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(.primary)
                                            if !suggestion.subtitle.isEmpty {
                                                Text(suggestion.subtitle)
                                                    .font(.caption)
                                                    .foregroundStyle(.secondary)
                                                    .lineLimit(1)
                                            }
                                        }
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    } else if let error = coordinator.placeSearchService.lastSearchError {
                        Section("Apple Maps Places") {
                            Label(error, systemImage: "exclamationmark.circle")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                if !matchingFavorites.isEmpty {
                    Section("Saved Favorites") {
                        ForEach(matchingFavorites) { spot in
                            localSpotRow(spot)
                        }
                    }
                }

                if !matchingPresets.isEmpty {
                    Section("Hardware Verification Presets") {
                        ForEach(matchingPresets) { preset in
                            localSpotRow(preset)
                        }
                    }
                }

                Section {
                    Toggle(
                        "Offline-Only Search",
                        isOn: Binding(
                            get: { coordinator.placeSearchService.isOfflineOnly },
                            set: { coordinator.placeSearchService.isOfflineOnly = $0 }
                        )
                    )
                    .font(.subheadline)
                } footer: {
                    Text("When enabled, place autocomplete via Apple Maps is paused and search only matches saved spots and pasted coordinates.")
                }
            }
            .listStyle(.insetGrouped)
            .searchable(
                text: $coordinator.searchQuery,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: "Search places, addresses, or lat, lon"
            )
            .onSubmit(of: .search) {
                submitDirectSearch()
            }
            .onChange(of: coordinator.searchQuery) { _, newValue in
                coordinator.placeSearchService.updateQuery(newValue, biasRegion: coordinator.currentMapRegion)
            }
            .onAppear {
                coordinator.placeSearchService.updateQuery(coordinator.searchQuery, biasRegion: coordinator.currentMapRegion)
            }
            .navigationTitle("Search Location")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        coordinator.activeModal = .coordinateInput
                    } label: {
                        Label("Enter Coordinates", systemImage: "number")
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private func localSpotRow(_ spot: SavedLocation) -> some View {
        Button {
            coordinator.focus(onFavorite: spot)
            dismiss()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: spot.isPreset ? "mappin.and.ellipse" : "star.fill")
                    .foregroundStyle(spot.isPreset ? Color.accentColor : Color.orange)
                    .frame(width: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text(spot.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    if !spot.note.isEmpty {
                        Text(spot.note)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .buttonStyle(.plain)
    }

    private func selectSuggestion(_ suggestion: PlaceSuggestion) {
        Task {
            if let resolved = await coordinator.placeSearchService.resolve(suggestion) {
                coordinator.focus(
                    onMapDisplayCoordinate: resolved.mapDisplayCoordinate,
                    label: resolved.name
                )
                dismiss()
            }
        }
    }

    private func submitDirectSearch() {
        if let parsed = parsedCoordinate {
            coordinator.focus(onWGS84: parsed)
            dismiss()
            return
        }
        Task {
            if let resolved = await coordinator.placeSearchService.searchDirect(
                coordinator.searchQuery,
                biasRegion: coordinator.currentMapRegion
            ) {
                coordinator.focus(
                    onMapDisplayCoordinate: resolved.mapDisplayCoordinate,
                    label: resolved.name
                )
                dismiss()
            }
        }
    }
}
