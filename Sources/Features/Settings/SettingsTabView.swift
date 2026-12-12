import GTPlusCore
import SwiftUI

struct SettingsTabView: View {
    @Bindable var coordinator: AppCoordinator

    var body: some View {
        NavigationStack {
            Form {
                Section("Location") {
                    Picker("Coordinate Datum", selection: $coordinator.datumMode) {
                        Text("Automatic").tag(CoordinateDatumMode.auto)
                        Text("Force GCJ-02").tag(CoordinateDatumMode.forceGCJ02)
                        Text("Force WGS-84").tag(CoordinateDatumMode.forceWGS84)
                    }

                    Toggle("Send altitude with location", isOn: $coordinator.sendAltitudeWithLocation)

                    Picker("Map Style", selection: $coordinator.mapStyleChoice) {
                        ForEach(MapStyleChoice.allCases) { choice in
                            Text(choice.localizedTitle).tag(choice)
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
