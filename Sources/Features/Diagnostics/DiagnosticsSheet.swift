import GTPlusCore
import SwiftUI
import UIKit

struct DiagnosticsSheet: View {
    @Bindable var coordinator: AppCoordinator
    @Environment(\.dismiss) private var dismiss

    @State private var copiedLogs = false
    @State private var copyLogTriggerID = 0

    var body: some View {
        NavigationStack {
            List {
                connectionSection
                discoveredDonglesSection
                handshakeSection
                coreLocationSection
                packetLogSection
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Dongle & Diagnostics")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task(id: copyLogTriggerID) {
                guard copyLogTriggerID > 0 else { return }
                copiedLogs = true
                try? await Task.sleep(for: .seconds(1.5))
                guard !Task.isCancelled else { return }
                copiedLogs = false
            }
        }
    }

    // MARK: - BLE Connection

    private var connectionSection: some View {
        Section {
            switch coordinator.bleManager.state {
            case .bluetoothUnavailable(let reason):
                ContentUnavailableView {
                    Label("Bluetooth Unavailable", systemImage: "antenna.radiowaves.left.and.right.slash")
                } description: {
                    Text(reason)
                } actions: {
                    Button("Open Settings") {
                        openAppSettings()
                    }
                    .buttonStyle(.glass)
                }
            default:
                LabeledContent("Status", value: statusDescription)
                if let rssi = coordinator.bleManager.lastRSSI {
                    LabeledContent("Signal (RSSI)", value: "\(rssi) dBm")
                        .font(.subheadline.monospacedDigit())
                }
                if coordinator.bleManager.trustedPeripheralID != nil {
                    LabeledContent("Pinned Dongle") {
                        Button("Forget") {
                            coordinator.bleManager.forgetTrustedDongle()
                        }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.glass)
                        .controlSize(.small)
                    }
                }
                if let error = coordinator.bleManager.lastDongleError {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }

                HStack(spacing: 12) {
                    Button("Scan & Reconnect") {
                        coordinator.bleManager.startScanning()
                    }
                    .buttonStyle(.glass)

                    if coordinator.bleManager.state.isConnectedOrHandshaking {
                        Button("Disconnect", role: .destructive) {
                            coordinator.bleManager.disconnect()
                        }
                        .buttonStyle(.glass)
                    }
                }
                .padding(.vertical, 4)
            }
        } header: {
            Text("BLE Control Plane (FFF0)")
        } footer: {
            Text("Unplug the USB-C dongle to restore native iOS GPS (no software reset opcode exists). By dongle firmware design, FFF0 BLE communication is unencrypted.")
        }
    }

    // MARK: - Discovered Dongles (Manual Selection / Switching)

    @ViewBuilder
    private var discoveredDonglesSection: some View {
        let dongles = coordinator.bleManager.discoveredDongles
        if !dongles.isEmpty {
            Section("Discovered Dongles") {
                ForEach(dongles) { dongle in
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(dongle.name)
                                    .font(.subheadline.weight(.semibold))
                                if coordinator.bleManager.trustedPeripheralID == dongle.id {
                                    Text("Pinned")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(.green)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 1)
                                        .background(Color.green.opacity(0.15), in: .capsule)
                                }
                            }
                            HStack(spacing: 6) {
                                if let rssi = dongle.rssi {
                                    Text("\(rssi) dBm")
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                                if dongle.isWeakSignal {
                                    Text("Weak signal — verify dongle")
                                        .font(.caption2)
                                        .foregroundStyle(.orange)
                                }
                            }
                        }

                        Spacer()

                        Button("Connect") {
                            coordinator.bleManager.connect(toDiscovered: dongle.id)
                        }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.glass)
                        .controlSize(.small)
                    }
                }
            }
        }
    }

    // MARK: - Handshake Checklist

    private var handshakeSection: some View {
        let h = coordinator.bleManager.handshake
        return Section("Handshake Sequence") {
            stepRow("FFF1 Notify Subscribed", done: h.subscribedNotify)
            stepRow("0xA0 UTC BCD Time Sync Sent", done: h.utcAuthSent)
            stepRow("0xA1 / 0xAA Auth Challenge Handled", done: h.challengeHandled)
            stepRow("0xD5 Hardware Ready Received", done: h.readyReceived)
            stepRow("0xE1 Open Memory Mode Sent", done: h.openMemorySent)
            stepRow("0xE2 Memory Mode ACK Received", done: h.memoryAckReceived)
        }
    }

    private func stepRow(_ title: LocalizedStringKey, done: Bool) -> some View {
        HStack {
            Image(systemName: done ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(done ? Color.green : Color.secondary)
            Text(title)
                .font(.subheadline)
        }
    }

    // MARK: - CoreLocation Verification

    private var coreLocationSection: some View {
        let loc = coordinator.locationMonitor
        return Section("CoreLocation Verification") {
            if loc.authorizationStatus == .denied || loc.authorizationStatus == .restricted {
                HStack {
                    Label("Location Permission Denied", systemImage: "location.slash")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                    Spacer()
                    Button("Open Settings") {
                        openAppSettings()
                    }
                    .font(.caption)
                    .buttonStyle(.glass)
                    .controlSize(.small)
                }
            } else {
                LabeledContent("isProducedByAccessory") {
                    Text(loc.isProducedByAccessory ? String(localized: "Yes (Hardware GPS)") : String(localized: "No"))
                        .font(.subheadline.monospaced())
                        .foregroundStyle(loc.isProducedByAccessory ? .green : .secondary)
                }
                LabeledContent("isSimulatedBySoftware") {
                    Text(loc.isSimulatedBySoftware ? String(localized: "Yes") : String(localized: "No"))
                        .font(.subheadline.monospaced())
                        .foregroundStyle(.secondary)
                }

                if let coord = loc.currentCoordinate {
                    LabeledContent("Reported WGS-84", value: coord.formattedDecimal)
                        .font(.footnote.monospacedDigit())
                } else {
                    Text("Waiting for CoreLocation fix…")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                if let alt = loc.altitudeMeters {
                    LabeledContent("Reported Altitude", value: String(format: "%.1f m", alt))
                        .font(.footnote.monospacedDigit())
                }

                if let acc = loc.horizontalAccuracy {
                    LabeledContent("Horizontal Accuracy", value: String(format: "±%.1f m", acc))
                        .font(.footnote.monospacedDigit())
                }

                if let locked = coordinator.lockedWGS84,
                   let delta = loc.distanceMeters(to: locked) {
                    LabeledContent("Offset from Target", value: String(format: "%.1f m", delta))
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(delta < 25 ? .green : .orange)
                }
            }
        }
    }

    // MARK: - Packet Hex Log

    private var packetLogSection: some View {
        Section {
            if coordinator.bleManager.packetLog.isEmpty {
                Text("No BLE traffic captured yet.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(coordinator.bleManager.packetLog.reversed()) { entry in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(entry.direction.rawValue)
                                .font(.caption2.monospaced().bold())
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(badgeColor(for: entry.direction).opacity(0.18), in: .capsule)
                                .foregroundStyle(badgeColor(for: entry.direction))

                            Text(entry.summary)
                                .font(.caption.weight(.medium))

                            Spacer()

                            Text(entry.timestamp, format: .dateTime.hour().minute().second())
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }

                        if let hex = entry.hexString {
                            Text(hex)
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        } header: {
            HStack {
                Text("Raw TX / RX Hex Log (\(coordinator.bleManager.packetLog.count))")
                Spacer()
                if !coordinator.bleManager.packetLog.isEmpty {
                    Button(copiedLogs ? String(localized: "Copied") : String(localized: "Copy")) {
                        ClipboardHelper.copyLocal(coordinator.bleManager.exportLogText())
                        copyLogTriggerID += 1
                    }
                    .font(.caption)

                    Button("Clear", role: .destructive) {
                        coordinator.bleManager.clearLogs()
                    }
                    .font(.caption)
                }
            }
        }
    }

    private var statusDescription: String {
        switch coordinator.bleManager.state {
        case .bluetoothUnavailable(let msg): return msg
        case .idle: return String(localized: "Idle")
        case .scanning: return String(localized: "Scanning for FFF0…")
        case .connecting(let name): return String(localized: "Connecting to \(name)…")
        case .handshaking(let name): return String(localized: "Handshaking with \(name)…")
        case .ready(let name): return String(localized: "Ready (\(name))")
        case .error(let msg): return String(localized: "Error: \(msg)")
        }
    }

    private func badgeColor(for direction: BLEPacketDirection) -> Color {
        switch direction {
        case .tx: return .blue
        case .rx: return .green
        case .system: return .secondary
        }
    }

    private func openAppSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }
}
