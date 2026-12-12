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
                Section {
                    HStack(spacing: 8) {
                        TextField("e.g. 39.908722, 116.397499 or 37°20'04.6\"N 122°00'32.8\"W", text: $coordinateText)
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
                } header: {
                    Text("Coordinates (Offline Parser)")
                } footer: {
                    Text("Supports decimal degrees, degrees-minutes, and DMS formats with zero network access.")
                }

                Section {
                    TextField("Current: \(String(format: "%.1f", coordinator.targetAltitudeMeters)) m", text: $altitudeText)
                        .keyboardType(.numbersAndPunctuation)
                        .font(.body.monospacedDigit())

                    if hasInvalidAltitudeInput {
                        Label("Enter a numeric altitude between -500 and 10000 m", systemImage: "exclamationmark.circle")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                } header: {
                    Text("Optional Altitude (meters)")
                }

                if let parsed = parsedCoordinate {
                    let previewWGS = datum == .wgs84 ? parsed : CoordinateTransform.gcj02ToWgs84(parsed)
                    Section("Parsed WGS-84 Target") {
                        LabeledContent("Decimal", value: previewWGS.formattedDecimal)
                            .font(.footnote.monospacedDigit())
                        LabeledContent("Hemisphere", value: previewWGS.formattedHemisphere)
                            .font(.footnote.monospacedDigit())
                        LabeledContent("Wire Payload", value: GTPlusProtocol.formatWGSString(
                            latitude: previewWGS.latitude,
                            longitude: previewWGS.longitude
                        ))
                        .font(.caption.monospaced())

                        if coordinator.bleManager.state.isReady {
                            Button {
                                coordinator.focus(onInput: parsed, datum: datum, altitudeMeters: parsedAltitude)
                                coordinator.lockTargetLocation()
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
                        dismiss()
                    }
                    .disabled(!canSubmit)
                }
            }
        }
    }
}
