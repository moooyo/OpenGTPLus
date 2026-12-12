import CoreLocation
import GTPlusCore
import MapKit
import SwiftUI

struct MapWorkspaceView: View {
    @Bindable var coordinator: AppCoordinator
    let zoomNamespace: Namespace.ID
    let onTapSaveFavorite: () -> Void

    @Namespace private var mapScope
    @State private var lockFeedbackTrigger = 0
    @State private var controlFeedbackTrigger = 0
    @State private var isMapMoving = false

    private var isBluetoothUnavailable: Bool {
        if case .bluetoothUnavailable = coordinator.bleManager.state { return true }
        return false
    }

    var body: some View {
        NavigationStack {
            Map(position: $coordinator.mapCameraPosition, scope: mapScope) {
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
                MapCompass(scope: mapScope)
                MapScaleView(scope: mapScope)
            }
            .onMapCameraChange(frequency: .continuous) { context in
                if !isMapMoving {
                    isMapMoving = true
                }
                coordinator.updateMapCamera(from: context.region)
            }
            .onMapCameraChange(frequency: .onEnd) { context in
                coordinator.updateMapCamera(from: context.region)
                isMapMoving = false
            }
            .overlay {
                SpatialReticleAndBubble(
                    coordinator: coordinator,
                    isMapMoving: isMapMoving,
                    onLock: {
                        lockFeedbackTrigger += 1
                        coordinator.lockTargetLocation()
                    }
                )
            }
            .overlay(alignment: .topTrailing) {
                // Single unified VStack guarantees exact 44×44 circle alignment and equal spacing on all devices.
                GlassEffectContainer(spacing: 10) {
                    VStack(alignment: .center, spacing: 10) {
                        MapUserLocationButton(scope: mapScope)
                            .frame(width: 44, height: 44)
                            .glassEffect(.regular.interactive(), in: .circle)

                        MapPitchToggle(scope: mapScope)
                            .frame(width: 44, height: 44)
                            .glassEffect(.regular.interactive(), in: .circle)

                        MapFavoriteCircleButton(
                            coordinator: coordinator,
                            action: {
                                controlFeedbackTrigger += 1
                                onTapSaveFavorite()
                            }
                        )

                        MapAltitudeCircleButton(
                            altitudeMeters: coordinator.targetAltitudeMeters
                        ) {
                            controlFeedbackTrigger += 1
                            coordinator.activeModal = .altitude
                        }
                    }
                }
                .padding(.top, 10)
                .padding(.trailing, 12)
            }
            .mapScope(mapScope)
            .sensoryFeedback(.impact(flexibility: .soft), trigger: lockFeedbackTrigger)
            .sensoryFeedback(.selection, trigger: controlFeedbackTrigger)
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

// MARK: - Spatial Center Circle + Auto-Hiding Liquid Glass Lock Bubble (Scheme B)

private struct SpatialReticleAndBubble: View {
    let coordinator: AppCoordinator
    let isMapMoving: Bool
    let onLock: () -> Void

    private var isReady: Bool {
        coordinator.bleManager.state.isReady
    }

    private var isSending: Bool {
        coordinator.bleManager.lockStatus.isSending
    }

    private var isFailed: Bool {
        if case .failed = coordinator.bleManager.lockStatus { return true }
        return false
    }

    /// Zoom-adaptive hit radius (~3% of visible map height, min 15m) so panning back
    /// onto the locked green pin reliably recognizes the locked location at any zoom level.
    private var isLockedHere: Bool {
        guard let locked = coordinator.lockedWGS84 else { return false }
        let spanMeters = coordinator.currentMapRegion.span.latitudeDelta * 111_000.0
        let toleranceMeters = max(15.0, min(500.0, spanMeters * 0.03))
        return CoordinateTransform.distanceMeters(from: locked, to: coordinator.targetWGS84) <= toleranceMeters
    }

    private var shouldShowBubble: Bool {
        !isMapMoving && (!isLockedHere || isSending)
    }

    private var glassStyle: Glass {
        guard isReady else {
            return .regular.interactive()
        }
        if isFailed {
            return .regular.tint(.orange).interactive()
        }
        return .regular.tint(.accentColor).interactive()
    }

    private var iconName: String {
        if !isReady { return "lock" }
        if isFailed { return "exclamationmark.lock.fill" }
        return "lock.fill"
    }

    private var labelText: String {
        if isSending { return String(localized: "Locking…") }
        return String(localized: "Lock")
    }

    var body: some View {
        ZStack {
            CenterReticleView(isLockedHere: isLockedHere)
                .scaleEffect(isMapMoving ? 1.14 : 1.0)
                .animation(.smooth(duration: 0.18), value: isMapMoving)

            if shouldShowBubble {
                Button {
                    guard isReady else {
                        coordinator.activeModal = .diagnostics
                        return
                    }
                    if !isSending {
                        onLock()
                    }
                } label: {
                    HStack(spacing: 5) {
                        if isSending {
                            ProgressView()
                                .tint(.white)
                                .controlSize(.mini)
                        } else {
                            Image(systemName: iconName)
                                .font(.caption.weight(.bold))
                                .contentTransition(.symbolEffect(.replace))
                        }
                        Text(labelText)
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(isReady ? Color.white : Color.primary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .glassEffect(glassStyle, in: .capsule)
                .offset(y: -36)
                .transition(.scale(scale: 0.82, anchor: .bottom).combined(with: .opacity))
            }
        }
        .animation(.smooth(duration: 0.22), value: shouldShowBubble)
        .animation(.smooth(duration: 0.22), value: isLockedHere)
        .animation(.smooth(duration: 0.22), value: isReady)
    }
}

// MARK: - Right-Hand Map Controls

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
