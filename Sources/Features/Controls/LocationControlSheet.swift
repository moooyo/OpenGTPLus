import GTPlusCore
import SwiftUI

struct LocationControlSheet: View {
    @Bindable var coordinator: AppCoordinator
    @Binding var selectedDetent: PresentationDetent

    @State private var searchText = ""
    @State private var showSaveAlert = false
    @State private var newSpotName = ""
    @State private var newSpotNote = ""

    private var isCompact: Bool {
        selectedDetent == .height(156)
    }

    private var isSending: Bool {
        if case .sending = coordinator.bleManager.lockStatus { return true }
        return false
    }

    private var lockButtonTitle: String {
        switch coordinator.bleManager.lockStatus {
        case .sending:
            return "Locking…"
        case .locked:
            return "Update Locked GPS"
        case .idle, .failed:
            return "Lock Location"
        }
    }

    private var lockButtonTint: Color {
        switch coordinator.bleManager.lockStatus {
        case .locked:
            return .green
        case .failed:
            return .orange
        case .idle, .sending:
            return .accentColor
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                compactHeader
                    .padding(.horizontal, 16)
                    .padding(.top, 14)
                    .padding(.bottom, 10)

                if !isCompact {
                    Divider()
                        .opacity(0.4)

                    if selectedDetent == .medium {
                        ScrollView {
                            VStack(spacing: 14) {
                                AltitudeControlView(coordinator: coordinator)
                                quickFavoritesStrip
                            }
                            .padding(16)
                        }
                        .scrollEdgeEffectStyle(.soft, for: .top)
                    } else {
                        VStack(spacing: 0) {
                            AltitudeControlView(coordinator: coordinator)
                                .padding(.horizontal, 16)
                                .padding(.top, 12)
                                .padding(.bottom, 4)

                            FavoritesListView(
                                coordinator: coordinator,
                                searchText: $searchText
                            ) {
                                withAnimation(.smooth) {
                                    selectedDetent = .height(156)
                                }
                            }
                        }
                    }
                }
            }
            .searchable(
                text: $searchText,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: "Filter saved spots or paste lat, lon"
            )
            .navigationBarHidden(selectedDetent != .large)
            .navigationTitle("Target & Favorites")
            .navigationBarTitleDisplayMode(.inline)
        }
        .sheet(isPresented: $coordinator.showCoordinateInputSheet) {
            CoordinateInputSheet(coordinator: coordinator)
                .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $coordinator.showRestoreGuide) {
            RestoreRealGPSSheet(coordinator: coordinator)
                .presentationDetents([.medium])
        }
        .alert("Save Favorite Location", isPresented: $showSaveAlert) {
            TextField("Location name", text: $newSpotName)
            TextField("Note (optional)", text: $newSpotNote)
            Button("Save") {
                coordinator.saveCurrentTarget(name: newSpotName, note: newSpotNote)
                newSpotName = ""
                newSpotNote = ""
            }
            Button("Cancel", role: .cancel) {
                newSpotName = ""
                newSpotNote = ""
            }
        } message: {
            Text("WGS-84: \(coordinator.targetWGS84.formattedDecimal)")
        }
    }

    // MARK: - Compact Header

    private var compactHeader: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(coordinator.targetWGS84.formattedHemisphere)
                        .font(.headline.monospacedDigit())
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)

                    HStack(spacing: 8) {
                        if coordinator.isChinaDatumConversionActive {
                            Text("GCJ-02 → WGS-84")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.orange)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.orange.opacity(0.14), in: .capsule)
                        }

                        Text(String(format: "%.0f m", coordinator.targetAltitudeMeters))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)

                        statusSubtitle
                    }
                }

                Spacer(minLength: 8)
            }

            HStack(spacing: 10) {
                // Sole .glassProminent CTA following Liquid Glass visual hierarchy rules.
                Button {
                    coordinator.lockTargetLocation()
                } label: {
                    HStack(spacing: 6) {
                        if isSending {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: coordinator.lockedWGS84 != nil ? "location.fill" : "lock.fill")
                        }
                        Text(lockButtonTitle)
                            .fontWeight(.semibold)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .tint(lockButtonTint)
                .disabled(!coordinator.bleManager.state.isReady || isSending)

                Button {
                    showSaveAlert = true
                } label: {
                    Image(systemName: "star")
                }
                .buttonStyle(.glass)
                .accessibilityLabel("Save favorite")

                Button {
                    coordinator.showCoordinateInputSheet = true
                } label: {
                    Image(systemName: "number")
                }
                .buttonStyle(.glass)
                .accessibilityLabel("Enter coordinates")

                if coordinator.lockedWGS84 != nil || coordinator.isAccessoryVerified {
                    Button {
                        coordinator.showRestoreGuide = true
                    } label: {
                        Image(systemName: "cable.connector.slash")
                    }
                    .buttonStyle(.glass)
                    .accessibilityLabel("Restore real GPS")
                }
            }
        }
    }

    @ViewBuilder
    private var statusSubtitle: some View {
        switch coordinator.bleManager.lockStatus {
        case .locked:
            Text(coordinator.isAccessoryVerified ? "Verified by iOS" : "ACK 0xBD OK")
                .font(.caption.weight(.medium))
                .foregroundStyle(.green)
        case .failed(let message):
            Text(message)
                .font(.caption)
                .foregroundStyle(.orange)
                .lineLimit(1)
        case .sending:
            Text("Sending 0xBC…")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .idle:
            if !coordinator.bleManager.state.isReady {
                Text("Plug in dongle to lock")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Medium Detent Quick Strip

    private var quickFavoritesStrip: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Quick Jump")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Button("All & Search") {
                    withAnimation(.smooth) {
                        selectedDetent = .large
                    }
                }
                .font(.caption.weight(.medium))
            }

            let spots = Array((coordinator.favoritesStore.favorites + coordinator.favoritesStore.presets).prefix(6))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(spots) { spot in
                        Button {
                            coordinator.focus(onFavorite: spot)
                        } label: {
                            Label(spot.name, systemImage: spot.isPreset ? "mappin" : "star.fill")
                                .font(.caption.weight(.medium))
                        }
                        .buttonStyle(.glass)
                        .controlSize(.small)
                    }
                }
                .padding(.vertical, 2)
            }
        }
        .padding(14)
        .background(
            Color.primary.opacity(0.05),
            in: ConcentricRectangle(corners: .concentric, isUniform: true)
        )
    }
}

// MARK: - Restore Real GPS Guide

private struct RestoreRealGPSSheet: View {
    @Bindable var coordinator: AppCoordinator
    @Environment(\.dismiss) private var dismiss

    private var isRestored: Bool {
        !coordinator.bleManager.state.isConnectedOrHandshaking && !coordinator.isAccessoryVerified
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                Spacer()

                Image(systemName: isRestored ? "checkmark.circle.fill" : "cable.connector.slash")
                    .font(.system(size: 54))
                    .foregroundStyle(isRestored ? Color.green : Color.accentColor)
                    .contentTransition(.symbolEffect(.replace))

                Text(isRestored ? "Real GPS Restored" : "Unplug USB-C Dongle")
                    .font(.title2.bold())

                Text(
                    isRestored
                        ? "The dongle has disconnected and iOS is back to using native location sources."
                        : "GTPlus / MapMX hardware has no software reset opcode. Unplug the USB-C dongle from your iPhone to immediately restore native iOS GPS."
                )
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)

                VStack(spacing: 8) {
                    LabeledContent("BLE Connection") {
                        Text(coordinator.bleManager.state.connectedDeviceName ?? "Disconnected")
                            .foregroundStyle(coordinator.bleManager.state.isConnectedOrHandshaking ? .orange : .green)
                    }
                    LabeledContent("iOS Accessory GPS") {
                        Text(coordinator.isAccessoryVerified ? "Active" : "Inactive")
                            .foregroundStyle(coordinator.isAccessoryVerified ? .orange : .green)
                    }
                }
                .font(.footnote)
                .padding(14)
                .background(
                    Color.primary.opacity(0.05),
                    in: ConcentricRectangle(corners: .concentric, isUniform: true)
                )
                .padding(.horizontal, 20)

                Spacer()
            }
            .navigationTitle("Restore Real GPS")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
