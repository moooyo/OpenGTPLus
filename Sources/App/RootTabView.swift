import GTPlusCore
import SwiftUI

/// Official iOS 27 native Liquid Glass `TabView` root with detached circular Search orb.
struct RootTabView: View {
    @Bindable var coordinator: AppCoordinator

    @Namespace private var zoomNamespace
    @State private var newSpotName = ""
    @State private var newSpotNote = ""
    @State private var saveAlertCoordinateText = ""
    @State private var feedbackCounter = 0

    var body: some View {
        TabView(selection: $coordinator.selectedTab) {
            Tab("Map", systemImage: "map", value: AppTab.map) {
                MapWorkspaceView(
                    coordinator: coordinator,
                    zoomNamespace: zoomNamespace
                ) {
                    newSpotName = coordinator.selectedPlaceLabel ?? ""
                    saveAlertCoordinateText = coordinator.targetWGS84.formattedDecimal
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
                    .presentationDetents([.height(310)])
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
            Text(saveAlertCoordinateText)
        }
    }
}

// MARK: - Compact Liquid Glass Altitude Sheet (Supports Numeric Input + Live Sensor Sync)

private struct AltitudePopoverSheet: View {
    @Bindable var coordinator: AppCoordinator
    @Environment(\.dismiss) private var dismiss

    @State private var altitudeInput = ""
    @FocusState private var isInputFocused: Bool

    private let presets: [Double] = [0, 45, 72, 200, 500]

    private var sliderBinding: Binding<Double> {
        Binding(
            get: { max(-50.0, min(3000.0, coordinator.targetAltitudeMeters)) },
            set: { newValue in
                isInputFocused = false
                coordinator.setUserAltitude(newValue.rounded())
                altitudeInput = formattedAltitude(coordinator.targetAltitudeMeters)
            }
        )
    }

    private var hasInvalidInput: Bool {
        let trimmed = altitudeInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        guard let val = Double(trimmed) else { return true }
        return GTPlusProtocol.sanitizeAltitude(val) == nil
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    Label("Target Altitude", systemImage: "mountain.2.fill")
                        .font(.subheadline.weight(.semibold))

                    Spacer()

                    HStack(spacing: 4) {
                        TextField("0.0", text: $altitudeInput)
                            .keyboardType(.numbersAndPunctuation)
                            .submitLabel(.done)
                            .multilineTextAlignment(.trailing)
                            .font(.headline.monospacedDigit())
                            .foregroundStyle(Color.accentColor)
                            .frame(maxWidth: 96)
                            .focused($isInputFocused)
                            .onSubmit { applyTextInput() }
                            .onChange(of: altitudeInput) { _, newValue in
                                guard isInputFocused else { return }
                                let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                                if let val = Double(trimmed), let safe = GTPlusProtocol.sanitizeAltitude(val) {
                                    coordinator.setUserAltitude(safe)
                                }
                            }
                        Text("m")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }

                if hasInvalidInput {
                    Label("Enter a numeric altitude between -500 and 10000 m", systemImage: "exclamationmark.circle")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }

                // Omit `step:` so iOS 27 does not draw 3,051 tick marks under the track.
                Slider(value: sliderBinding, in: -50...3000) {
                    Text("Altitude")
                }
                .accessibilityValue(String(format: "%.1f m", coordinator.targetAltitudeMeters))

                HStack(spacing: 8) {
                    ForEach(presets, id: \.self) { value in
                        let isSelected = abs(coordinator.targetAltitudeMeters - value) < 0.5
                        Button {
                            isInputFocused = false
                            coordinator.setUserAltitude(value)
                            altitudeInput = formattedAltitude(value)
                        } label: {
                            Text("\(Int(value))m")
                                .font(.caption.monospacedDigit().weight(isSelected ? .semibold : .medium))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                        .tint(isSelected ? .accentColor : .secondary)
                        .controlSize(.small)
                    }
                }

                if let liveAlt = coordinator.locationMonitor.altitudeMeters {
                    HStack {
                        Text("Current Altitude: \(formattedAltitude(liveAlt)) m")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Use Current") {
                            isInputFocused = false
                            coordinator.resetAltitudeToCurrentSensor()
                            altitudeInput = formattedAltitude(coordinator.targetAltitudeMeters)
                        }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                        .controlSize(.small)
                    }
                }

                Toggle("Send altitude with location", isOn: $coordinator.sendAltitudeWithLocation)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .onAppear {
                altitudeInput = formattedAltitude(coordinator.targetAltitudeMeters)
            }
            .navigationTitle("Altitude")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") {
                        applyTextInput()
                        isInputFocused = false
                    }
                }
                if coordinator.bleManager.state.isReady {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Send") {
                            applyTextInput()
                            coordinator.sendAltitudeOnly()
                        }
                        .disabled(hasInvalidInput)
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        applyTextInput()
                        dismiss()
                    }
                }
            }
        }
    }

    private func applyTextInput() {
        let trimmed = altitudeInput.trimmingCharacters(in: .whitespacesAndNewlines)
        if let val = Double(trimmed), let safe = GTPlusProtocol.sanitizeAltitude(val) {
            coordinator.setUserAltitude(safe)
            altitudeInput = formattedAltitude(coordinator.targetAltitudeMeters)
        } else {
            altitudeInput = formattedAltitude(coordinator.targetAltitudeMeters)
        }
    }

    private func formattedAltitude(_ value: Double) -> String {
        String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), value)
    }
}
