import GTPlusCore
import SwiftUI

/// Official iOS 27 native Liquid Glass `TabView` root with detached circular Search orb.
struct RootTabView: View {
    @Bindable var coordinator: AppCoordinator

    @Namespace private var zoomNamespace
    @State private var newSpotName = ""
    @State private var newSpotNote = ""
    @State private var feedbackCounter = 0

    var body: some View {
        TabView(selection: $coordinator.selectedTab) {
            Tab("Map", systemImage: "map", value: AppTab.map) {
                MapWorkspaceView(
                    coordinator: coordinator,
                    zoomNamespace: zoomNamespace
                ) {
                    newSpotName = coordinator.selectedPlaceLabel ?? ""
                    coordinator.showSaveFavoriteAlert = true
                }
            }

            Tab("Favorites", systemImage: "star", value: AppTab.favorites) {
                FavoritesTabView(coordinator: coordinator)
            }

            Tab("Settings", systemImage: "gearshape", value: AppTab.settings) {
                SettingsTabView(coordinator: coordinator)
            }

            Tab(value: AppTab.search, role: .search) {
                PlaceSearchTabView(coordinator: coordinator)
            }
        }
        .tabViewSearchActivation(.searchTabSelection)
        .tabBarMinimizeBehavior(.automatic)
        .sensoryFeedback(.selection, trigger: feedbackCounter)
        .sheet(item: $coordinator.activeModal) { modal in
            switch modal {
            case .diagnostics:
                NavigationStack {
                    DiagnosticsView(coordinator: coordinator, showsDoneButton: true)
                }
                .navigationTransition(.zoom(sourceID: "dongle-status", in: zoomNamespace))
            case .coordinateInput:
                CoordinateInputSheet(coordinator: coordinator)
                    .presentationDetents([.medium, .large])
            case .altitude:
                AltitudePopoverSheet(coordinator: coordinator)
                    .presentationDetents([.height(255)])
                    .presentationDragIndicator(.visible)
                    .presentationBackgroundInteraction(.enabled)
            }
        }
        .alert("Save Favorite Location", isPresented: $coordinator.showSaveFavoriteAlert) {
            TextField("Location name", text: $newSpotName)
            TextField("Note (optional)", text: $newSpotNote)
            Button("Save") {
                coordinator.saveCurrentTarget(name: newSpotName, note: newSpotNote)
                newSpotName = ""
                newSpotNote = ""
                feedbackCounter += 1
            }
            .disabled(newSpotName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button("Cancel", role: .cancel) {
                newSpotName = ""
                newSpotNote = ""
            }
        } message: {
            Text(coordinator.targetWGS84.formattedDecimal)
        }
    }
}

// MARK: - Compact Liquid Glass Altitude Sheet

private struct AltitudePopoverSheet: View {
    @Bindable var coordinator: AppCoordinator
    @Environment(\.dismiss) private var dismiss

    private let presets: [Double] = [0, 45, 72, 200, 500]

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Label("Target Altitude", systemImage: "mountain.2.fill")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Text(String(format: "%.1f m", coordinator.targetAltitudeMeters))
                        .font(.headline.monospacedDigit())
                        .foregroundStyle(Color.accentColor)
                }

                Slider(value: $coordinator.targetAltitudeMeters, in: -50...3000, step: 1) {
                    Text("Altitude")
                }
                .accessibilityValue(String(format: "%.1f m", coordinator.targetAltitudeMeters))

                HStack(spacing: 8) {
                    ForEach(presets, id: \.self) { value in
                        let isSelected = abs(coordinator.targetAltitudeMeters - value) < 0.5
                        Button("\(Int(value))m") {
                            coordinator.targetAltitudeMeters = value
                        }
                        .font(.caption.monospacedDigit().weight(isSelected ? .semibold : .medium))
                        .frame(maxWidth: .infinity)
                        .buttonStyle(.glass)
                        .tint(isSelected ? .accentColor : nil)
                        .controlSize(.small)
                    }
                }

                Toggle("Send altitude with location", isOn: $coordinator.sendAltitudeWithLocation)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .navigationTitle("Altitude")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if coordinator.bleManager.state.isReady {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Send") {
                            coordinator.sendAltitudeOnly()
                        }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
