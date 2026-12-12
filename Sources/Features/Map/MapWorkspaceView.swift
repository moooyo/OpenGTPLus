import CoreLocation
import GTPlusCore
import MapKit
import SwiftUI

struct MapWorkspaceView: View {
    @Bindable var coordinator: AppCoordinator
    let zoomNamespace: Namespace.ID
    let onTapSaveFavorite: () -> Void

    @State private var lockFeedbackTrigger = 0

    private var isBluetoothUnavailable: Bool {
        if case .bluetoothUnavailable = coordinator.bleManager.state { return true }
        return false
    }

    var body: some View {
        NavigationStack {
            Map(position: $coordinator.mapCameraPosition) {
                UserAnnotation()

                if let lockedDisplay = coordinator.lockedDisplayCoordinate {
                    Annotation("Locked GPS", coordinate: CLLocationCoordinate2D(
                        latitude: lockedDisplay.latitude,
                        longitude: lockedDisplay.longitude
                    )) {
                        ZStack {
                            Circle()
                                .fill(Color.green.opacity(0.22))
                                .frame(width: 34, height: 34)
                            Image(systemName: "mappin.circle.fill")
                                .font(.title2)
                                .foregroundStyle(.white, .green)
                                .shadow(radius: 2)
                        }
                    }
                }

                ForEach(coordinator.favoritesStore.favorites) { spot in
                    let display = CoordinateTransform.wgs84ToGcj02(spot.wgs84, mode: coordinator.datumMode)
                    Marker(
                        spot.name,
                        systemImage: "star.fill",
                        coordinate: CLLocationCoordinate2D(
                            latitude: display.latitude,
                            longitude: display.longitude
                        )
                    )
                    .tint(.orange)
                }
            }
            .mapStyle(coordinator.mapStyleChoice.mapStyle)
            .mapControls {
                MapUserLocationButton()
                MapCompass()
                MapPitchToggle()
                MapScaleView()
            }
            .onMapCameraChange(frequency: .continuous) { context in
                coordinator.updateMapCamera(from: context.region)
            }
            .overlay {
                ReticleStatusOverlay(coordinator: coordinator)
            }
            .overlay(alignment: .topTrailing) {
                // Aligned cleanly in the right-hand map control column directly below Location + 3D.
                GlassEffectContainer(spacing: 10) {
                    VStack(spacing: 10) {
                        MapFavoriteCircleButton(
                            coordinator: coordinator,
                            action: onTapSaveFavorite
                        )

                        MapAltitudeCircleButton(
                            altitudeMeters: coordinator.targetAltitudeMeters
                        ) {
                            coordinator.activeModal = .altitude
                        }
                    }
                }
                .padding(.top, 112)
                .padding(.trailing, 8)
            }
            .overlay(alignment: .bottom) {
                CompactLockCapsule(
                    coordinator: coordinator,
                    onLock: {
                        lockFeedbackTrigger += 1
                        coordinator.lockTargetLocation()
                    }
                )
                .padding(.bottom, 16)
            }
            .sensoryFeedback(.impact(flexibility: .soft), trigger: lockFeedbackTrigger)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    DongleStatusPill(
                        connectionState: coordinator.bleManager.state,
                        isAccessoryVerified: coordinator.isAccessoryVerified
                    ) {
                        coordinator.activeModal = .diagnostics
                    }
                    .fixedSize()
                    .matchedTransitionSource(id: "dongle-status", in: zoomNamespace)
                }
                .sharedBackgroundVisibility(.hidden)

                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Picker("Map Style", selection: $coordinator.mapStyleChoice) {
                            ForEach(MapStyleChoice.allCases) { choice in
                                Label(choice.localizedTitle, systemImage: choice.systemImage)
                                    .tag(choice)
                            }
                        }
                    } label: {
                        Label("Map Style", systemImage: coordinator.mapStyleChoice.systemImage)
                    }
                }

                ToolbarSpacer(.fixed, placement: .topBarTrailing)

                ToolbarItem(placement: .topBarPinnedTrailing) {
                    Button {
                        coordinator.bleManager.startScanning()
                    } label: {
                        Label("Rescan Dongle", systemImage: "arrow.clockwise")
                    }
                    .disabled(isBluetoothUnavailable)
                }
            }
            .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
        }
    }
}

// MARK: - Isolated High-Frequency Subviews

private struct ReticleStatusOverlay: View {
    let coordinator: AppCoordinator

    private var isTargetAtLockedSpot: Bool {
        guard let locked = coordinator.lockedWGS84 else { return false }
        return CoordinateTransform.distanceMeters(from: locked, to: coordinator.targetWGS84) < 5.0
    }

    var body: some View {
        CenterReticleView(isLockedHere: isTargetAtLockedSpot)
    }
}

private struct MapFavoriteCircleButton: View {
    let coordinator: AppCoordinator
    let action: () -> Void

    private var isAlreadySavedNearCenter: Bool {
        let target = coordinator.targetWGS84
        return coordinator.favoritesStore.favorites.contains { spot in
            CoordinateTransform.distanceMeters(from: spot.wgs84, to: target) < 25.0
        }
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: isAlreadySavedNearCenter ? "star.fill" : "star")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(isAlreadySavedNearCenter ? .orange : .primary)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .circle)
        .accessibilityLabel("Save favorite")
    }
}

private struct MapAltitudeCircleButton: View {
    let altitudeMeters: Double
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 1) {
                Image(systemName: "mountain.2.fill")
                    .font(.system(size: 12, weight: .semibold))
                Text("\(Int(altitudeMeters))m")
                    .font(.system(size: 9, weight: .semibold).monospacedDigit())
                    .lineLimit(1)
            }
            .foregroundStyle(.primary)
            .frame(width: 44, height: 44)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .circle)
        .accessibilityLabel("Altitude \(Int(altitudeMeters)) meters")
    }
}

/// Single compact floating Lock capsule centered directly above the Tab Bar.
/// Leaves the map completely open on both left and right sides.
private struct CompactLockCapsule: View {
    let coordinator: AppCoordinator
    let onLock: () -> Void

    @State private var showUnlockInfoAlert = false

    private var isSending: Bool {
        coordinator.bleManager.lockStatus.isSending
    }

    private var isLockedHere: Bool {
        guard let locked = coordinator.lockedWGS84 else { return false }
        return CoordinateTransform.distanceMeters(from: locked, to: coordinator.targetWGS84) < 5.0
    }

    private var title: String {
        if isSending {
            return String(localized: "Locking…")
        }
        if isLockedHere {
            return String(localized: "Locked")
        }
        return String(localized: "Lock Location")
    }

    private var tintColor: Color {
        if isLockedHere { return .green }
        if case .failed = coordinator.bleManager.lockStatus { return .orange }
        return .accentColor
    }

    var body: some View {
        Button {
            if isLockedHere {
                showUnlockInfoAlert = true
            } else {
                onLock()
            }
        } label: {
            HStack(spacing: 6) {
                if isSending {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Image(systemName: isLockedHere ? "checkmark.circle.fill" : "lock.fill")
                        .font(.subheadline.weight(.semibold))
                }
                Text(title)
                    .font(.subheadline.weight(.semibold))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
        }
        .buttonStyle(.glassProminent)
        .tint(tintColor)
        .disabled(!coordinator.bleManager.state.isReady || isSending)
        .animation(.smooth(duration: 0.25), value: isLockedHere)
        .animation(.smooth(duration: 0.25), value: isSending)
        .alert("Location Locked", isPresented: $showUnlockInfoAlert) {
            Button("Re-send Lock") {
                onLock()
            }
            Button("OK", role: .cancel) {}
        } message: {
            Text("The hardware does not support software unlock. Unplug the USB-C dongle to restore real GPS, or pan the map to lock a new location.")
        }
    }
}
