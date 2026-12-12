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
                isAltitudeFocused = false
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
            List {
                Section {
                    Picker("Coordinate Datum", selection: $coordinator.datumMode) {
                        Text("Automatic").tag(CoordinateDatumMode.auto)
                        Text("Force GCJ-02").tag(CoordinateDatumMode.forceGCJ02)
                        Text("Force WGS-84").tag(CoordinateDatumMode.forceWGS84)
                    }
                    .padding(.vertical, 4)

                    Picker("Map Style", selection: $coordinator.mapStyleChoice) {
                        ForEach(MapStyleChoice.allCases) { choice in
                            Text(choice.localizedTitle).tag(choice)
                        }
                    }
                    .padding(.vertical, 4)
                } header: {
                    sectionHeader("Location")
                }
                .listSectionSeparator(.hidden)

                Section {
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
                                    // Only parse back to model while user is actively typing.
                                    guard isAltitudeFocused else { return }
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
                    .padding(.vertical, 4)

                    if hasInvalidAltitude {
                        Label("Enter a numeric altitude between -500 and 10000 m", systemImage: "exclamationmark.circle")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }

                    Slider(value: sliderBinding, in: -50...3000, step: 1) {
                        Text("Altitude")
                    }
                    .accessibilityValue(String(format: "%.1f m", coordinator.targetAltitudeMeters))
                    .padding(.vertical, 4)

                    HStack(spacing: 8) {
                        ForEach(altitudePresets, id: \.self) { value in
                            let isSelected = abs(coordinator.targetAltitudeMeters - value) < 0.5
                            Button {
                                isAltitudeFocused = false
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
                            .buttonStyle(.bordered)
                            .buttonBorderShape(.capsule)
                            .controlSize(.small)
                        }
                        .padding(.vertical, 4)
                    }

                    Toggle("Send altitude with location", isOn: $coordinator.sendAltitudeWithLocation)
                        .padding(.vertical, 4)

                    if coordinator.bleManager.state.isReady {
                        Button("Send Altitude Now") {
                            coordinator.sendAltitudeOnly()
                        }
                        .disabled(hasInvalidAltitude)
                        .padding(.vertical, 4)
                    }
                } header: {
                    sectionHeader("Altitude (0xBE)")
                }
                .listSectionSeparator(.hidden)

                Section {
                    NavigationLink {
                        DiagnosticsView(coordinator: coordinator, showsDoneButton: false)
                    } label: {
                        LabeledContent("Dongle & Diagnostics") {
                            Text(hardwareSummary)
                                .font(.footnote)
                                .foregroundStyle(coordinator.bleManager.state.isReady ? .green : .secondary)
                        }
                        .padding(.vertical, 4)
                    }
                } header: {
                    sectionHeader("Hardware")
                }
                .listSectionSeparator(.hidden)
            }
            .listStyle(.plain)
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") {
                        isAltitudeFocused = false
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

    private func sectionHeader(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.secondary)
            .textCase(nil)
            .padding(.top, 10)
            .padding(.bottom, 2)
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
