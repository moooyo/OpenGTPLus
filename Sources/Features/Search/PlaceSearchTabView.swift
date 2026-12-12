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
                    Section {
                        Button {
                            coordinator.focus(onWGS84: parsed)
                            coordinator.selectedTab = .map
                        } label: {
                            HStack(spacing: 14) {
                                ZStack {
                                    Circle()
                                        .fill(Color.accentColor.opacity(0.14))
                                        .frame(width: 40, height: 40)
                                    Image(systemName: "scope")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(Color.accentColor)
                                }
                                Text(parsed.formattedDecimal)
                                    .font(.body.monospacedDigit().weight(.medium))
                                    .foregroundStyle(.primary)
                                Spacer()
                                Image(systemName: "arrow.up.right.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 6)
                        }
                        .buttonStyle(.plain)
                    } header: {
                        sectionHeader("Coordinates")
                    }
                    .listSectionSeparator(.hidden)
                }

                if coordinator.placeSearchService.isSearching {
                    Section {
                        HStack(spacing: 10) {
                            ProgressView()
                                .controlSize(.small)
                            Text("Searching…")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 8)
                    } header: {
                        sectionHeader("Places")
                    }
                    .listSectionSeparator(.hidden)
                } else if !coordinator.placeSearchService.suggestions.isEmpty {
                    Section {
                        ForEach(coordinator.placeSearchService.suggestions) { suggestion in
                            Button {
                                selectSuggestion(suggestion)
                            } label: {
                                HStack(spacing: 14) {
                                    ZStack {
                                        Circle()
                                            .fill(Color.accentColor.opacity(0.14))
                                            .frame(width: 40, height: 40)
                                        Image(systemName: "mappin")
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(Color.accentColor)
                                    }
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(suggestion.title)
                                            .font(.body.weight(.medium))
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                        if !suggestion.subtitle.isEmpty {
                                            Text(suggestion.subtitle)
                                                .font(.subheadline)
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                        }
                                    }
                                    .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
                                    Spacer(minLength: 0)
                                }
                                .padding(.vertical, 6)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    } header: {
                        sectionHeader("Places")
                    }
                    .listSectionSeparator(.hidden)
                } else if let error = coordinator.placeSearchService.lastSearchError {
                    Section {
                        Text(error)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 6)
                    } header: {
                        sectionHeader("Places")
                    }
                    .listSectionSeparator(.hidden)
                }

                if !matchingFavorites.isEmpty {
                    Section {
                        ForEach(matchingFavorites) { spot in
                            localSpotRow(spot)
                        }
                    } header: {
                        sectionHeader("Favorites")
                    }
                    .listSectionSeparator(.hidden)
                }

                if !matchingPresets.isEmpty {
                    Section {
                        ForEach(matchingPresets) { preset in
                            localSpotRow(preset)
                        }
                    } header: {
                        sectionHeader("Presets")
                    }
                    .listSectionSeparator(.hidden)
                }
            }
            .listStyle(.plain)
            .scrollDismissesKeyboard(.interactively)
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
            .toolbarTitleDisplayMode(.inlineLarge)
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

    private func sectionHeader(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.secondary)
            .textCase(nil)
            .padding(.top, 6)
            .padding(.bottom, 2)
    }

    private func localSpotRow(_ spot: SavedLocation) -> some View {
        Button {
            coordinator.focus(onFavorite: spot)
            coordinator.selectedTab = .map
        } label: {
            HStack(spacing: 14) {
                ZStack {
                    Circle()
                        .fill((spot.isPreset ? Color.accentColor : Color.orange).opacity(0.14))
                        .frame(width: 40, height: 40)
                    Image(systemName: spot.isPreset ? "mappin" : "star.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(spot.isPreset ? Color.accentColor : Color.orange)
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
                }
                .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 6)
            .contentShape(Rectangle())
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
