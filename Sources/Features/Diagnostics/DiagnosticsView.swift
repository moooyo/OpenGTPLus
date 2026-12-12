import GTPlusCore
import SwiftUI
import UIKit

struct DiagnosticsView: View {
    @Bindable var coordinator: AppCoordinator
    let showsDoneButton: Bool
    @Environment(\.dismiss) private var dismiss

    @State private var copiedLogs = false
    @State private var copyLogTriggerID = 0

    var body: some View {
        List {
            connectionSection
            discoveredDonglesSection
            handshakeSection
            coreLocationSection
            packetLogSection
        }
        .listStyle(.plain)
        .navigationTitle("Dongle & Diagnostics")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if showsDoneButton {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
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

    private func sectionHeader(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.secondary)
            .textCase(nil)
            .padding(.top, 10)
            .padding(.bottom, 2)
    }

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
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                }
                .padding(.vertical, 8)
            default:
                LabeledContent("Status", value: statusDescription)
                    .padding(.vertical, 4)
                if let rssi = coordinator.bleManager.lastRSSI {
                    LabeledContent("Signal (RSSI)", value: "\(rssi) dBm")
                        .font(.subheadline.monospacedDigit())
                        .padding(.vertical, 4)
                }
                if coordinator.bleManager.trustedPeripheralID != nil {
                    LabeledContent("Pinned Dongle") {
                        Button("Forget") {
                            coordinator.bleManager.forgetTrustedDongle()
                        }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                        .controlSize(.small)
                    }
                    .padding(.vertical, 4)
                }
                if let error = coordinator.bleManager.lastDongleError {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                        .padding(.vertical, 4)
                }

                HStack(spacing: 12) {
                    Button("Scan & Reconnect") {
                        coordinator.bleManager.startScanning()
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)

                    if coordinator.bleManager.state.isConnectedOrHandshaking {
                        Button("Disconnect", role: .destructive) {
                            coordinator.bleManager.disconnect()
                        }
                        .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    }
                }
                .padding(.vertical, 6)
            }
        } header: {
            sectionHeader("BLE (FFF0)")
        }
        .listSectionSeparator(.hidden)
    }

    @ViewBuilder
    private var discoveredDonglesSection: some View {
        let dongles = coordinator.bleManager.discoveredDongles
        if !dongles.isEmpty {
            Section {
                ForEach(dongles) { dongle in
                    HStack(spacing: 12) {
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
                            if let rssi = dongle.rssi {
                                Text("\(rssi) dBm")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }

                        Spacer()

                        Button("Connect") {
                            coordinator.bleManager.connect(toDiscovered: dongle.id)
                        }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                        .controlSize(.small)
                    }
                    .padding(.vertical, 4)
                }
            } header: {
                sectionHeader("Discovered Dongles")
            }
            .listSectionSeparator(.hidden)
        }
    }

    private var handshakeSection: some View {
        let h = coordinator.bleManager.handshake
        return Section {
            stepRow("FFF1 Notify", done: h.subscribedNotify)
            stepRow("0xA0 UTC Sync", done: h.utcAuthSent)
            stepRow("0xA1 / 0xAA Auth", done: h.challengeHandled)
            stepRow("0xD5 Ready", done: h.readyReceived)
            stepRow("0xE1 Memory Mode", done: h.openMemorySent)
            stepRow("0xE2 ACK", done: h.memoryAckReceived)
        } header: {
            sectionHeader("Handshake")
        }
        .listSectionSeparator(.hidden)
    }

    private func stepRow(_ title: LocalizedStringKey, done: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: done ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(done ? Color.green : Color.secondary)
            Text(title)
                .font(.subheadline)
        }
        .padding(.vertical, 3)
    }

    private var coreLocationSection: some View {
        let loc = coordinator.locationMonitor
        return Section {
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
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)
                }
                .padding(.vertical, 4)
            } else {
                LabeledContent("isProducedByAccessory") {
                    Text(loc.isProducedByAccessory ? String(localized: "Yes (Hardware GPS)") : String(localized: "No"))
                        .font(.subheadline.monospaced())
                        .foregroundStyle(loc.isProducedByAccessory ? .green : .secondary)
                }
                .padding(.vertical, 4)

                if let coord = loc.currentCoordinate {
                    LabeledContent("Reported WGS-84", value: coord.formattedDecimal)
                        .font(.footnote.monospacedDigit())
                        .padding(.vertical, 4)
                }
                if let alt = loc.altitudeMeters {
                    LabeledContent("Reported Altitude", value: String(format: "%.1f m", alt))
                        .font(.footnote.monospacedDigit())
                        .padding(.vertical, 4)
                }
                if let locked = coordinator.lockedWGS84,
                   let delta = loc.distanceMeters(to: locked) {
                    LabeledContent("Offset from Target", value: String(format: "%.1f m", delta))
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(delta < 25 ? .green : .orange)
                        .padding(.vertical, 4)
                }
            }
        } header: {
            sectionHeader("CoreLocation")
        }
        .listSectionSeparator(.hidden)
    }

    private var packetLogSection: some View {
        Section {
            if coordinator.bleManager.packetLog.isEmpty {
                Text("No BLE traffic")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 6)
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
                        }
                    }
                    .padding(.vertical, 4)
                    .contextMenu {
                        Button {
                            let text = entry.hexString.map { "\(entry.summary): \($0)" } ?? entry.summary
                            ClipboardHelper.copyLocal(text)
                        } label: {
                            Label("Copy", systemImage: "doc.on.doc")
                        }
                    } preview: {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(entry.summary)
                                .font(.subheadline.weight(.semibold))
                            if let hex = entry.hexString {
                                Text(hex)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(16)
                        .frame(minWidth: 260, alignment: .leading)
                        .background(Color(.secondarySystemGroupedBackground))
                    }
                }
            }
        } header: {
            HStack {
                Text("Hex Log (\(coordinator.bleManager.packetLog.count))")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .textCase(nil)
                Spacer()
                if !coordinator.bleManager.packetLog.isEmpty {
                    Button(copiedLogs ? String(localized: "Copied") : String(localized: "Copy")) {
                        ClipboardHelper.copyLocal(coordinator.bleManager.exportLogText())
                        copyLogTriggerID += 1
                    }
                    .font(.caption.weight(.semibold))

                    Button("Clear", role: .destructive) {
                        coordinator.bleManager.clearLogs()
                    }
                    .font(.caption.weight(.semibold))
                }
            }
            .padding(.top, 10)
            .padding(.bottom, 2)
        }
        .listSectionSeparator(.hidden)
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
