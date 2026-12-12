import GTPlusCore
import SwiftUI

/// Pure iOS 27 Liquid Glass floating dock layered over a full-bleed native `Map`.
///
/// Replaces any opaque bottom sheet drawer with translucent, morphing glass capsules:
/// 1. Expandable altitude bar (morphs smoothly when tapping the `⛰ 45m` pill)
/// 2. Compact floating target & Lock island (sole `.glassProminent` CTA + datum selector + save star)
/// 3. Bottom search bar capsule + circular Favorites button (zoom-transition sources)
struct FloatingMapDock: View {
    @Bindable var coordinator: AppCoordinator
    let zoomNamespace: Namespace.ID

    @Namespace private var dockGlassNamespace
    @State private var isAltitudeExpanded = false
    @State private var showSaveAlert = false
    @State private var newSpotName = ""
    @State private var newSpotNote = ""
    @State private var copiedCoordinate = false
    @State private var copyTriggerID = 0
    @State private var feedbackCounter = 0

    private let altitudePresets: [Double] = [0, 45, 72, 200, 500]

    private var isSending: Bool {
        coordinator.bleManager.lockStatus.isSending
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
        GlassEffectContainer(spacing: 12) {
            VStack(spacing: 10) {
                if isAltitudeExpanded {
                    floatingAltitudePanel
                        .glassEffect(.regular, in: .rect(cornerRadius: 24))
                        .glassEffectID("altitude-panel", in: dockGlassNamespace)
                        .transition(.scale(scale: 0.94, anchor: .bottom).combined(with: .opacity))
                }

                targetActionIsland
                    .glassEffect(.regular, in: .rect(cornerRadius: 24))
                    .glassEffectID("target-island", in: dockGlassNamespace)

                bottomSearchAndFavoritesRow
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 8)
        }
        .animation(.smooth(duration: 0.28), value: isAltitudeExpanded)
        .sensoryFeedback(.selection, trigger: feedbackCounter)
        .task(id: copyTriggerID) {
            guard copyTriggerID > 0 else { return }
            copiedCoordinate = true
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            copiedCoordinate = false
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

    // MARK: - Morphing Floating Altitude Panel

    private var floatingAltitudePanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Label("Altitude (0xBE)", systemImage: "mountain.2.fill")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)

                Spacer(minLength: 4)

                Text(String(format: "%.1f m", coordinator.targetAltitudeMeters))
                    .font(.subheadline.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.secondary)

                Button("Send") {
                    feedbackCounter += 1
                    coordinator.sendAltitudeOnly()
                }
                .font(.caption.weight(.semibold))
                .buttonStyle(.glass)
                .controlSize(.small)
                .disabled(!coordinator.bleManager.state.isReady)

                Button {
                    withAnimation(.smooth(duration: 0.25)) {
                        isAltitudeExpanded = false
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.bold))
                }
                .buttonStyle(.glass)
                .controlSize(.small)
                .accessibilityLabel("Close altitude controls")
            }

            Slider(value: $coordinator.targetAltitudeMeters, in: -50...3000, step: 1) {
                Text("Altitude (0xBE)")
            }
            .accessibilityValue(String(format: "%.1f m", coordinator.targetAltitudeMeters))

            HStack(spacing: 6) {
                ForEach(altitudePresets, id: \.self) { value in
                    let isSelected = abs(coordinator.targetAltitudeMeters - value) < 0.5
                    Button("\(Int(value))m") {
                        feedbackCounter += 1
                        coordinator.targetAltitudeMeters = value
                    }
                    .font(.caption.monospacedDigit().weight(isSelected ? .semibold : .medium))
                    .frame(maxWidth: .infinity)
                    .buttonStyle(.glass)
                    .tint(isSelected ? .accentColor : nil)
                    .controlSize(.small)
                }
            }

            Toggle("Include altitude when locking location", isOn: $coordinator.sendAltitudeWithLocation)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
    }

    // MARK: - Compact Floating Target & Lock Island

    private var targetActionIsland: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 8) {
                FloatingCoordinateReadout(
                    coordinator: coordinator,
                    copiedCoordinate: copiedCoordinate,
                    onCopy: {
                        ClipboardHelper.copyLocal(coordinator.targetWGS84.formattedDecimal)
                        copyTriggerID += 1
                        feedbackCounter += 1
                    },
                    onOpenDiagnostics: {
                        coordinator.activeModal = .diagnostics
                    }
                )

                Spacer(minLength: 4)

                // Always-visible altitude pill so altitude is 1 tap away from the main screen.
                Button {
                    feedbackCounter += 1
                    withAnimation(.smooth(duration: 0.28)) {
                        isAltitudeExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "mountain.2.fill")
                            .font(.caption2)
                        Text(String(format: "%.0fm", coordinator.targetAltitudeMeters))
                            .font(.caption.monospacedDigit().weight(.semibold))
                    }
                    .fixedSize()
                }
                .buttonStyle(.glass)
                .tint(isAltitudeExpanded ? .accentColor : nil)
                .controlSize(.small)
                .accessibilityLabel("Altitude \(Int(coordinator.targetAltitudeMeters)) meters")
                .accessibilityHint("Toggles altitude slider and presets")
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
                    newSpotName = coordinator.selectedPlaceLabel ?? ""
                    showSaveAlert = true
                } label: {
                    Image(systemName: "star")
                }
                .buttonStyle(.glass)
                .accessibilityLabel("Save favorite")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }

    // MARK: - Bottom Floating Search Bar + Favorites Circle

    private var bottomSearchAndFavoritesRow: some View {
        HStack(spacing: 10) {
            Button {
                coordinator.activeModal = .placeSearch
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(
                        coordinator.selectedPlaceLabel
                            ?? String(localized: "Search places, addresses, or lat, lon")
                    )
                    .font(.subheadline)
                    .foregroundStyle(coordinator.selectedPlaceLabel == nil ? .secondary : .primary)
                    .lineLimit(1)
                    Spacer(minLength: 4)
                    if coordinator.placeSearchService.isOfflineOnly {
                        Image(systemName: "wifi.slash")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 16)
                .frame(height: 46)
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .capsule)
            .glassEffectID("search-capsule", in: dockGlassNamespace)
            .matchedTransitionSource(id: "place-search", in: zoomNamespace)
            .accessibilityLabel("Search places, addresses, or lat, lon")

            Button {
                coordinator.activeModal = .favorites
            } label: {
                Image(systemName: "star.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.orange)
                    .frame(width: 46, height: 46)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .circle)
            .glassEffectID("favorites-circle", in: dockGlassNamespace)
            .matchedTransitionSource(id: "favorites-sheet", in: zoomNamespace)
            .accessibilityLabel("Saved Favorites")
        }
    }
}

// MARK: - Isolated High-Frequency Coordinate Readout

private struct FloatingCoordinateReadout: View {
    @Bindable var coordinator: AppCoordinator
    let copiedCoordinate: Bool
    let onCopy: () -> Void
    let onOpenDiagnostics: () -> Void

    private var datumBadgeTitle: String {
        switch coordinator.datumMode {
        case .auto:
            return coordinator.isChinaDatumConversionActive ? "GCJ-02 → WGS-84" : "WGS-84"
        case .forceGCJ02:
            return String(localized: "Manual GCJ-02")
        case .forceWGS84:
            return String(localized: "Manual WGS-84")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Button(action: onCopy) {
                HStack(spacing: 6) {
                    Text(coordinator.targetWGS84.formattedHemisphere)
                        .font(.subheadline.monospacedDigit().weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.82)

                    if copiedCoordinate {
                        Text("Copied")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.green)
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityHint("Copies WGS-84 coordinates locally")

            HStack(spacing: 6) {
                Menu {
                    Picker("Datum Conversion", selection: $coordinator.datumMode) {
                        Text("Auto (Mainland China GCJ-02)").tag(CoordinateDatumMode.auto)
                        Text("Force GCJ-02 → WGS-84").tag(CoordinateDatumMode.forceGCJ02)
                        Text("Force WGS-84 (No Shift)").tag(CoordinateDatumMode.forceWGS84)
                    }
                } label: {
                    HStack(spacing: 3) {
                        Text(datumBadgeTitle)
                            .font(.caption2.weight(.semibold))
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 8, weight: .bold))
                    }
                    .foregroundStyle(coordinator.isChinaDatumConversionActive ? .orange : .secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        (coordinator.isChinaDatumConversionActive ? Color.orange : Color.primary).opacity(0.12),
                        in: .capsule
                    )
                    .fixedSize()
                }

                Text("·")
                    .font(.caption)
                    .foregroundStyle(.tertiary)

                Button(action: onOpenDiagnostics) {
                    statusText
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens Bluetooth handshake and CoreLocation diagnostics")
            }
        }
    }

    @ViewBuilder
    private var statusText: some View {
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
}
