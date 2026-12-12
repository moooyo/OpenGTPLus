import GTPlusCore
import SwiftUI

struct SettingsTabView: View {
    @Bindable var coordinator: AppCoordinator

    @State private var altitudeInput = ""
    @FocusState private var isAltitudeFocused: Bool

    private let altitudePresets: [Double] = [0, 45, 72, 200, 500]

    private var sliderBinding: Binding<Double> {
        Binding(
            get: { max(-50.0, min(3000.0, coordinator.targetAltitudeMeters)) },
            set: { newValue in
                coordinator.setUserAltitude(newValue)
                altitudeInput = formattedAltitude(coordinator.targetAltitudeMeters)
            }
        )
    }

    private var hasInvalidAltitude: Bool {
        let trimmed = altitudeInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        guard let val = Double(trimmed) else { return true }
        return GTPlusProtocol.sanitizeAltitude(val) == nil
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Location") {
                    Picker("Coordinate Datum", selection: $coordinator.datumMode) {
                        Text("Automatic").tag(CoordinateDatumMode.auto)
                        Text("Force GCJ-02").tag(CoordinateDatumMode.forceGCJ02)
                        Text("Force WGS-84").tag(CoordinateDatumMode.forceWGS84)
                    }

                    Picker("Map Style", selection: $coordinator.mapStyleChoice) {
                        ForEach(MapStyleChoice.allCases) { choice in
                            Text(choice.localizedTitle).tag(choice)
                        }
                    }
                }

                Section("Altitude (0xBE)") {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("Target Altitude")
                            Spacer()
                            HStack(spacing: 4) {
                                TextField("0.0", text: $altitudeInput)
                                    .keyboardType(.numbersAndPunctuation)
                                    .multilineTextAlignment(.trailing)
                                    .font(.subheadline.monospacedDigit().weight(.semibold))
                                    .frame(width: 82)
                                    .focused($isAltitudeFocused)
                                    .onChange(of: altitudeInput) { _, newValue in
                                        let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                                        if let val = Double(trimmed), let safe = GTPlusProtocol.sanitizeAltitude(val) {
                                            coordinator.setUserAltitude(safe)
                                        }
                                    }
                                Text("m")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Color.primary.opacity(0.07), in: .capsule)
                        }

                        if hasInvalidAltitude {
                            Label("Enter a numeric altitude between -500 and 10000 m", systemImage: "exclamationmark.circle")
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }

                        Slider(value: sliderBinding, in: -50...3000, step: 1) {
                            Text("Altitude")
                        }
                        .accessibilityValue(String(format: "%.1f m", coordinator.targetAltitudeMeters))

                        HStack(spacing: 6) {
                            ForEach(altitudePresets, id: \.self) { value in
                                let isSelected = abs(coordinator.targetAltitudeMeters - value) < 0.5
                                Button("\(Int(value))m") {
                                    isAltitudeFocused = false
                                    coordinator.setUserAltitude(value)
                                    altitudeInput = formattedAltitude(value)
                                }
                                .font(.caption.monospacedDigit().weight(isSelected ? .semibold : .medium))
                                .frame(maxWidth: .infinity)
                                .buttonStyle(.glass)
                                .tint(isSelected ? .accentColor : nil)
                                .controlSize(.small)
                            }
                        }
                    }
                    .padding(.vertical, 4)

                    if let liveAlt = coordinator.locationMonitor.altitudeMeters {
                        HStack {
                            Text("Current Altitude: \(formattedAltitude(liveAlt)) m")
                                .font(.footnote.monospacedDigit())
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("Use Current") {
                                isAltitudeFocused = false
                                coordinator.resetAltitudeToCurrentSensor()
                                altitudeInput = formattedAltitude(coordinator.targetAltitudeMeters)
                            }
                            .font(.caption.weight(.semibold))
                        }
                    }

                    Toggle("Send altitude with location", isOn: $coordinator.sendAltitudeWithLocation)

                    if coordinator.bleManager.state.isReady {
                        Button("Send Altitude Now") {
                            coordinator.sendAltitudeOnly()
                        }
                        .disabled(hasInvalidAltitude)
                    }
                }

                Section("Hardware") {
                    NavigationLink {
                        DiagnosticsView(coordinator: coordinator, showsDoneButton: false)
                    } label: {
                        LabeledContent("Dongle & Diagnostics") {
                            Text(hardwareSummary)
                                .font(.footnote)
                                .foregroundStyle(coordinator.bleManager.state.isReady ? .green : .secondary)
                        }
                    }
                }
            }
            .onAppear {
                altitudeInput = formattedAltitude(coordinator.targetAltitudeMeters)
            }
            .onChange(of: coordinator.targetAltitudeMeters) { _, newValue in
                if !isAltitudeFocused {
                    altitudeInput = formattedAltitude(newValue)
                }
            }
            .navigationTitle("Settings")
            .toolbarTitleDisplayMode(.inlineLarge)
        }
    }

    private func formattedAltitude(_ value: Double) -> String {
        String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), value)
    }

    private var hardwareSummary: String {
        switch coordinator.bleManager.state {
        case .ready(let name): return name
        case .scanning: return String(localized: "Scanning…")
        case .connecting(let name), .handshaking(let name): return name
        case .bluetoothUnavailable: return String(localized: "Bluetooth Off")
        case .idle: return String(localized: "Disconnected")
        case .error: return String(localized: "BLE Error")
        }
    }
}
