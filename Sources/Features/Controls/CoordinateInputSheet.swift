import GTPlusCore
import SwiftUI

struct CoordinateInputSheet: View {
    @Bindable var coordinator: AppCoordinator
    @Environment(\.dismiss) private var dismiss

    @State private var coordinateText = ""
    @State private var datum: CoordinateDatum = .wgs84
    @State private var altitudeText = ""

    private var parsedCoordinate: GeoCoordinate? {
        CoordinateParser.parse(coordinateText)
    }

    private var trimmedAltitudeText: String {
        altitudeText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var parsedAltitude: Double? {
        guard !trimmedAltitudeText.isEmpty,
              let raw = Double(trimmedAltitudeText) else {
            return nil
        }
        return GTPlusProtocol.sanitizeAltitude(raw)
    }

    private var hasInvalidAltitudeInput: Bool {
        !trimmedAltitudeText.isEmpty && parsedAltitude == nil
    }

    private var canSubmit: Bool {
        parsedCoordinate != nil && !hasInvalidAltitudeInput
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Coordinates") {
                    HStack(spacing: 8) {
                        TextField("39.908722, 116.397499", text: $coordinateText)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .font(.body.monospacedDigit())

                        PasteButton(payloadType: String.self) { strings in
                            if let first = strings.first {
                                coordinateText = String(first.prefix(CoordinateParser.maxInputUTF8Length))
                            }
                        }
                        .labelStyle(.iconOnly)
                        .buttonBorderShape(.capsule)
                        .controlSize(.small)
                    }

                    Picker("Input Datum", selection: $datum) {
                        ForEach(CoordinateDatum.allCases) { item in
                            Text(item.rawValue).tag(item)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                Section("Altitude (m)") {
                    TextField(String(format: "%.1f", coordinator.targetAltitudeMeters), text: $altitudeText)
                        .keyboardType(.numbersAndPunctuation)
                        .font(.body.monospacedDigit())

                    if hasInvalidAltitudeInput {
                        Label("Enter a numeric altitude between -500 and 10000 m", systemImage: "exclamationmark.circle")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                }

                if let parsed = parsedCoordinate {
                    let previewWGS = datum == .wgs84 ? parsed : CoordinateTransform.gcj02ToWgs84(parsed, mode: .forceGCJ02)
                    Section("WGS-84") {
                        LabeledContent("Decimal", value: previewWGS.formattedDecimal)
                            .font(.footnote.monospacedDigit())
                        LabeledContent("Hemisphere", value: previewWGS.formattedHemisphere)
                            .font(.footnote.monospacedDigit())

                        if coordinator.bleManager.state.isReady {
                            Button {
                                coordinator.focus(onInput: parsed, datum: datum, altitudeMeters: parsedAltitude)
                                coordinator.lockTargetLocation()
                                coordinator.selectedTab = .map
                                dismiss()
                            } label: {
                                Label("Move & Lock", systemImage: "lock.fill")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.glassProminent)
                            .disabled(hasInvalidAltitudeInput || coordinator.bleManager.lockStatus.isSending)
                        }
                    }
                } else if !coordinateText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Section {
                        Label("Unable to parse coordinate pair", systemImage: "exclamationmark.circle")
                            .foregroundStyle(.orange)
                    }
                }
            }
            .navigationTitle("Enter Coordinates")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Move Map") {
                        guard let parsed = parsedCoordinate, !hasInvalidAltitudeInput else { return }
                        coordinator.focus(onInput: parsed, datum: datum, altitudeMeters: parsedAltitude)
                        coordinator.selectedTab = .map
                        dismiss()
                    }
                    .disabled(!canSubmit)
                }
            }
        }
    }
}
