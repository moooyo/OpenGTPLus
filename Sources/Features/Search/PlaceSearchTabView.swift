import GTPlusCore
import SwiftUI

struct PlaceSearchTabView: View {
    @Bindable var coordinator: AppCoordinator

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
                    Section("Coordinates") {
                        Button {
                            coordinator.focus(onWGS84: parsed)
                            coordinator.selectedTab = .map
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "scope")
                                    .foregroundStyle(Color.accentColor)
                                Text(parsed.formattedDecimal)
                                    .font(.subheadline.monospacedDigit().weight(.semibold))
                                Spacer()
                                Image(systemName: "arrow.up.right.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                if coordinator.placeSearchService.isSearching {
                    Section("Places") {
                        HStack(spacing: 10) {
                            ProgressView()
                                .controlSize(.small)
                            Text("Searching…")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                } else if !coordinator.placeSearchService.suggestions.isEmpty {
                    Section("Places") {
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
                    Section("Places") {
                        Text(error)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }

                if !matchingFavorites.isEmpty {
                    Section("Favorites") {
                        ForEach(matchingFavorites) { spot in
                            localSpotRow(spot)
                        }
                    }
                }

                if !matchingPresets.isEmpty {
                    Section("Presets") {
                        ForEach(matchingPresets) { preset in
                            localSpotRow(preset)
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .searchable(
                text: $coordinator.searchQuery,
                prompt: "Search places or coordinates"
            )
            .onSubmit(of: .search) {
                submitDirectSearch()
            }
            .onChange(of: coordinator.searchQuery) { _, newValue in
                coordinator.placeSearchService.updateQuery(newValue, biasRegion: coordinator.currentMapRegion)
            }
            .navigationTitle("Search")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        coordinator.activeModal = .coordinateInput
                    } label: {
                        Label("Enter Coordinates", systemImage: "number")
                    }
                }
            }
        }
    }

    private func localSpotRow(_ spot: SavedLocation) -> some View {
        Button {
            coordinator.focus(onFavorite: spot)
            coordinator.selectedTab = .map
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
                coordinator.selectedTab = .map
            }
        }
    }

    private func submitDirectSearch() {
        if let parsed = parsedCoordinate {
            coordinator.focus(onWGS84: parsed)
            coordinator.selectedTab = .map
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
                coordinator.selectedTab = .map
            }
        }
    }
}
