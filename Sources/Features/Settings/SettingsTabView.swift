import GTPlusCore
import SwiftUI

struct SettingsTabView: View {
    @Bindable var coordinator: AppCoordinator

    private let altitudePresets: [Double] = [0, 45, 72, 200, 500]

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
                            Text(String(format: "%.1f m", coordinator.targetAltitudeMeters))
                                .font(.subheadline.monospacedDigit().weight(.semibold))
                                .foregroundStyle(.secondary)
                        }

                        Slider(value: $coordinator.targetAltitudeMeters, in: -50...3000, step: 1) {
                            Text("Altitude")
                        }
                        .accessibilityValue(String(format: "%.1f m", coordinator.targetAltitudeMeters))

                        HStack(spacing: 6) {
                            ForEach(altitudePresets, id: \.self) { value in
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
                    }
                    .padding(.vertical, 4)

                    Toggle("Send altitude with location", isOn: $coordinator.sendAltitudeWithLocation)

                    if coordinator.bleManager.state.isReady {
                        Button("Send Altitude Now") {
                            coordinator.sendAltitudeOnly()
                        }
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
            .navigationTitle("Settings")
        }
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
