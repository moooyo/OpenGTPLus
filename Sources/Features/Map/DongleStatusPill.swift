import SwiftUI

struct DongleStatusPill: View {
    let connectionState: DongleBLEManager.ConnectionState
    let isAccessoryVerified: Bool
    let onTap: () -> Void

    @Namespace private var glassNamespace

    var body: some View {
        Button(action: onTap) {
            GlassEffectContainer(spacing: 10) {
                HStack(spacing: 8) {
                    HStack(spacing: 7) {
                        statusIndicator
                        Text(primaryTitle)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .glassEffect(.regular.interactive(), in: .capsule)
                    .glassEffectID("dongle-primary-status", in: glassNamespace)

                    if isAccessoryVerified {
                        Label("HW GPS", systemImage: "checkmark.seal.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.green)
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .glassEffect(.regular.tint(.green.opacity(0.2)).interactive(), in: .capsule)
                            .glassEffectID("dongle-verified-badge", in: glassNamespace)
                    }
                }
            }
        }
        .buttonStyle(.plain)
        .animation(.smooth(duration: 0.3), value: connectionState)
        .animation(.smooth(duration: 0.3), value: isAccessoryVerified)
        .accessibilityLabel(
            isAccessoryVerified
                ? String(localized: "Dongle status: \(primaryTitle), Hardware GPS verified")
                : String(localized: "Dongle status: \(primaryTitle)")
        )
        .accessibilityHint("Opens Bluetooth handshake and CoreLocation diagnostics")
    }

    @ViewBuilder
    private var statusIndicator: some View {
        switch connectionState {
        case .ready:
            Circle()
                .fill(Color.green)
                .frame(width: 9, height: 9)
        case .scanning, .connecting, .handshaking:
            ProgressView()
                .controlSize(.mini)
        case .bluetoothUnavailable, .error:
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(.orange)
        case .idle:
            Image(systemName: "antenna.radiowaves.left.and.right.slash")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var primaryTitle: String {
        switch connectionState {
        case .bluetoothUnavailable:
            return String(localized: "Bluetooth Off")
        case .idle:
            return String(localized: "Disconnected")
        case .scanning:
            return String(localized: "Scanning…")
        case .connecting(let name):
            return String(localized: "Connecting \(name)…")
        case .handshaking(let name):
            return String(localized: "Auth \(name)…")
        case .ready(let name):
            return name
        case .error:
            return String(localized: "BLE Error")
        }
    }
}
