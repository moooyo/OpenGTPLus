import GTPlusCore
import SwiftUI
import UIKit

struct LocationControlSheet: View {
    @Bindable var coordinator: AppCoordinator
    @Binding var selectedDetent: PresentationDetent

    @State private var searchText = ""
    @State private var showSaveAlert = false
    @State private var newSpotName = ""
    @State private var newSpotNote = ""
    @State private var copiedTarget = false
    @State private var feedbackCounter = 0

    static let compactDetent: PresentationDetent = .height(132)

    private var isSending: Bool {
        if case .sending = coordinator.bleManager.lockStatus { return true }
        return false
    }

    private var lockButtonTitle: String {
        switch coordinator.bleManager.lockStatus {
        case .sending:
            return String(localized: "Locking…")
        case .locked:
            return String(localized: "Update Locked GPS")
        case .idle, .failed:
            return String(localized: "Lock Location")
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
        Group {
            if selectedDetent == .large {
                largeDetentBody
            } else {
                compactAndMediumBody
            }
        }
        .animation(.smooth(duration: 0.25), value: selectedDetent)
        .sensoryFeedback(.selection, trigger: feedbackCounter)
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
                feedbackCounter += 1
            }
            .disabled(newSpotName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button("Cancel", role: .cancel) {
                newSpotName = ""
                newSpotNote = ""
            }
        } message: {
            Text("WGS-84: \(coordinator.targetWGS84.formattedDecimal)")
        }
    }

    // MARK: - Compact (~148pt) & Medium (~45%)

    private var compactAndMediumBody: some View {
        VStack(spacing: 0) {
            compactHeader
                .padding(.horizontal, 16)
                .padding(.top, 18)
                .padding(.bottom, selectedDetent == Self.compactDetent ? 12 : 12)

            if selectedDetent == .medium {
                Divider()
                    .opacity(0.35)

                ScrollView {
                    VStack(spacing: 12) {
                        quickFavoritesStrip
                        AltitudeControlView(coordinator: coordinator)
                        coordinateSummaryCard
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)
                }
                .scrollEdgeEffectStyle(.soft, for: .top)
            } else {
                Spacer(minLength: 0)
            }
        }
    }

    // MARK: - Large (100% Searchable Favorites & Presets)

    private var largeDetentBody: some View {
        NavigationStack {
            FavoritesListView(
                coordinator: coordinator,
                searchText: $searchText
            ) {
                withAnimation(.smooth) {
                    selectedDetent = Self.compactDetent
                }
            }
            .searchable(
                text: $searchText,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: "Filter saved spots or paste lat, lon"
            )
            .navigationTitle("Target & Favorites")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        coordinator.showCoordinateInputSheet = true
                    } label: {
                        Label("Enter Coordinates", systemImage: "number")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        withAnimation(.smooth) {
                            selectedDetent = Self.compactDetent
                        }
                    } label: {
                        Label("Back to Map", systemImage: "chevron.down")
                    }
                }
            }
        }
    }

    // MARK: - Compact Header

    private var compactHeader: some View {
        VStack(alignment: .leading, spacing: 11) {
            VStack(alignment: .leading, spacing: 4) {
                Text(coordinator.targetWGS84.formattedHemisphere)
                    .font(.headline.monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)

                HStack(spacing: 6) {
                    if coordinator.isChinaDatumConversionActive {
                        Text("GCJ-02 → WGS-84")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.orange.opacity(0.14), in: .capsule)
                            .fixedSize()
                    }

                    Text(String(format: "%.0f m", coordinator.targetAltitudeMeters))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .fixedSize()

                    Text("·")
                        .font(.caption)
                        .foregroundStyle(.tertiary)

                    Button {
                        coordinator.showDiagnosticsSheet = true
                    } label: {
                        statusSubtitle
                    }
                    .buttonStyle(.plain)
                }
            }

            HStack(spacing: 10) {
                // Sole .glassProminent CTA following Liquid Glass visual hierarchy rules.
                Button {
                    feedbackCounter += 1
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
                            .lineLimit(1)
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
            Text(coordinator.isAccessoryVerified ? String(localized: "Verified by iOS") : String(localized: "ACK 0xBD OK"))
                .font(.caption.weight(.medium))
                .foregroundStyle(.green)
                .lineLimit(1)
        case .failed(let message):
            Text(message)
                .font(.caption)
                .foregroundStyle(.orange)
                .lineLimit(1)
        case .sending:
            Text("Sending 0xBC…")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        case .idle:
            if coordinator.bleManager.state.isReady {
                Text("Dongle ready")
                    .font(.caption)
                    .foregroundStyle(.green)
                    .lineLimit(1)
            } else {
                Text("Plug in dongle to lock")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    // MARK: - Medium Detent Cards

    private var quickFavoritesStrip: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Quick Jump", systemImage: "star.fill")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Button {
                    withAnimation(.smooth) {
                        selectedDetent = .large
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text("All & Search")
                        Image(systemName: "magnifyingglass")
                    }
                    .font(.caption.weight(.semibold))
                }
            }

            let spots = Array((coordinator.favoritesStore.favorites + coordinator.favoritesStore.presets).prefix(6))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(spots) { spot in
                        let isNear = CoordinateTransform.distanceMeters(from: spot.wgs84, to: coordinator.targetWGS84) < 25.0
                        Button {
                            feedbackCounter += 1
                            coordinator.focus(onFavorite: spot)
                        } label: {
                            Label(
                                spot.name,
                                systemImage: isNear ? "checkmark.circle.fill" : (spot.isPreset ? "mappin" : "star.fill")
                            )
                            .font(.caption.weight(.medium))
                        }
                        .buttonStyle(.glass)
                        .tint(isNear ? .accentColor : nil)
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

    private var coordinateSummaryCard: some View {
        let wgs = coordinator.targetWGS84
        let wire = GTPlusProtocol.formatWGSString(latitude: wgs.latitude, longitude: wgs.longitude)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Target Coordinates", systemImage: "scope")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Button(copiedTarget ? String(localized: "Copied") : String(localized: "Copy")) {
                    UIPasteboard.general.string = wgs.formattedDecimal
                    copiedTarget = true
                    feedbackCounter += 1
                    Task {
                        try? await Task.sleep(for: .seconds(1.5))
                        copiedTarget = false
                    }
                }
                .font(.caption.weight(.semibold))
                .buttonStyle(.glass)
                .controlSize(.small)
            }

            LabeledContent("WGS-84") {
                Text(wgs.formattedDecimal)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .font(.caption)

            if coordinator.isChinaDatumConversionActive {
                LabeledContent("Map (GCJ-02)") {
                    Text(coordinator.mapCenterDisplayCoordinate.formattedDecimal)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .font(.caption)
            }

            Text(wire)
                .font(.caption2.monospaced())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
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

                Text(isRestored ? String(localized: "Real GPS Restored") : String(localized: "Unplug USB-C Dongle"))
                    .font(.title2.bold())

                Text(
                    isRestored
                        ? String(localized: "The dongle has disconnected and iOS is back to using native location sources.")
                        : String(localized: "GTPlus / MapMX hardware has no software reset opcode. Unplug the USB-C dongle from your iPhone to immediately restore native iOS GPS.")
                )
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)

                VStack(spacing: 8) {
                    LabeledContent("BLE Connection") {
                        Text(coordinator.bleManager.state.connectedDeviceName ?? String(localized: "Disconnected"))
                            .foregroundStyle(coordinator.bleManager.state.isConnectedOrHandshaking ? .orange : .green)
                    }
                    LabeledContent("iOS Accessory GPS") {
                        Text(coordinator.isAccessoryVerified ? String(localized: "Active") : String(localized: "Inactive"))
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
