import SwiftUI

struct AltitudeControlView: View {
    @Bindable var coordinator: AppCoordinator

    private let presets: [Double] = [0, 45, 72, 200, 500]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Altitude (0xBE)", systemImage: "mountain.2.fill")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text(String(format: "%.1f m", coordinator.targetAltitudeMeters))
                    .font(.subheadline.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.secondary)
            }

            Slider(value: $coordinator.targetAltitudeMeters, in: -50...3000, step: 1)

            HStack(spacing: 8) {
                ForEach(presets, id: \.self) { value in
                    Button("\(Int(value))m") {
                        coordinator.targetAltitudeMeters = value
                    }
                    .font(.caption.monospacedDigit().weight(.medium))
                    .buttonStyle(.glass)
                    .controlSize(.small)
                }

                Spacer(minLength: 4)

                Button("Send") {
                    coordinator.sendAltitudeOnly()
                }
                .font(.caption.weight(.semibold))
                .buttonStyle(.glass)
                .controlSize(.small)
                .disabled(!coordinator.bleManager.state.isReady)
            }

            Toggle("Include altitude when locking location", isOn: $coordinator.sendAltitudeWithLocation)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(14)
        .background(
            Color.primary.opacity(0.05),
            in: ConcentricRectangle(corners: .concentric, isUniform: true)
        )
    }
}
