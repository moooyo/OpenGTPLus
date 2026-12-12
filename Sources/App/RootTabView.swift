import GTPlusCore
import SwiftUI

/// Official iOS 27 native Liquid Glass `TabView` root with detached Search tab
/// and a single-row `.tabViewBottomAccessory` control bar on the Map tab.
struct RootTabView: View {
    @Bindable var coordinator: AppCoordinator

    @Namespace private var zoomNamespace
    @State private var newSpotName = ""
    @State private var newSpotNote = ""
    @State private var feedbackCounter = 0

    var body: some View {
        TabView(selection: $coordinator.selectedTab) {
            Tab("Map", systemImage: "map", value: AppTab.map) {
                MapWorkspaceView(coordinator: coordinator, zoomNamespace: zoomNamespace)
            }

            Tab("Favorites", systemImage: "star", value: AppTab.favorites) {
                FavoritesTabView(coordinator: coordinator)
            }

            Tab("Settings", systemImage: "gearshape", value: AppTab.settings) {
                SettingsTabView(coordinator: coordinator)
            }

            Tab("Search", systemImage: "magnifyingglass", value: AppTab.search, role: .search) {
                PlaceSearchTabView(coordinator: coordinator)
            }
        }
        .tabBarMinimizeBehavior(.automatic)
        .tabViewBottomAccessory(isEnabled: coordinator.selectedTab == .map) {
            MapBottomAccessoryBar(coordinator: coordinator) {
                newSpotName = coordinator.selectedPlaceLabel ?? ""
                coordinator.showSaveFavoriteAlert = true
            }
        }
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

// MARK: - Native Liquid Glass Bottom Accessory Bar (Map Tab Only)

private struct MapBottomAccessoryBar: View {
    @Bindable var coordinator: AppCoordinator
    let onTapSave: () -> Void

    @State private var copied = false
    @State private var copyTriggerID = 0
    @State private var feedbackCounter = 0

    private var isSending: Bool {
        coordinator.bleManager.lockStatus.isSending
    }

    private var lockButtonTint: Color {
        switch coordinator.bleManager.lockStatus {
        case .locked:
            return .green
        case .failed:
            return .orange
        case .idle, .sending:
            return .accentColor
        }
    }

    var body: some View {
        HStack(spacing: 8) {
            Button {
                ClipboardHelper.copyLocal(coordinator.targetWGS84.formattedDecimal)
                copyTriggerID += 1
                feedbackCounter += 1
            } label: {
                VStack(alignment: .leading, spacing: 1) {
                    if let place = coordinator.selectedPlaceLabel {
                        Text(place)
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                    }
                    Text(copied ? String(localized: "Copied") : compactCoordinateText)
                        .font(.caption2.monospacedDigit().weight(coordinator.selectedPlaceLabel == nil ? .semibold : .regular))
                        .foregroundStyle(copied ? .green : (coordinator.selectedPlaceLabel == nil ? .primary : .secondary))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                feedbackCounter += 1
                withAnimation(.smooth(duration: 0.25)) {
                    coordinator.isAltitudePanelExpanded.toggle()
                }
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: "mountain.2.fill")
                        .font(.caption2)
                    Text("\(Int(coordinator.targetAltitudeMeters))m")
                        .font(.caption.monospacedDigit().weight(.semibold))
                }
                .fixedSize()
            }
            .buttonStyle(.glass)
            .tint(coordinator.isAltitudePanelExpanded ? .accentColor : nil)
            .controlSize(.small)
            .accessibilityLabel("Altitude \(Int(coordinator.targetAltitudeMeters)) meters")

            Button(action: onTapSave) {
                Image(systemName: "star")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.glass)
            .controlSize(.small)
            .accessibilityLabel("Save favorite")

            Button {
                feedbackCounter += 1
                coordinator.lockTargetLocation()
            } label: {
                HStack(spacing: 4) {
                    if isSending {
                        ProgressView()
                            .controlSize(.mini)
                    } else {
                        Image(systemName: coordinator.lockedWGS84 != nil ? "location.fill" : "lock.fill")
                            .font(.caption.weight(.semibold))
                    }
                    Text("Lock")
                        .font(.caption.weight(.semibold))
                }
                .fixedSize()
            }
            .buttonStyle(.glassProminent)
            .tint(lockButtonTint)
            .controlSize(.small)
            .disabled(!coordinator.bleManager.state.isReady || isSending)
        }
        .padding(.horizontal, 12)
        .sensoryFeedback(.selection, trigger: feedbackCounter)
        .task(id: copyTriggerID) {
            guard copyTriggerID > 0 else { return }
            copied = true
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            copied = false
        }
    }

    private var compactCoordinateText: String {
        let coord = coordinator.targetWGS84
        let latStr = String(format: "%.4f", locale: Locale(identifier: "en_US_POSIX"), abs(coord.latitude))
        let lonStr = String(format: "%.4f", locale: Locale(identifier: "en_US_POSIX"), abs(coord.longitude))
        let ns = coord.latitude >= 0 ? "N" : "S"
        let ew = coord.longitude >= 0 ? "E" : "W"
        return "\(latStr)°\(ns), \(lonStr)°\(ew)"
    }
}
