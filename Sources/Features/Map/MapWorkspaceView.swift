import CoreLocation
import GTPlusCore
import MapKit
import SwiftUI

struct MapWorkspaceView: View {
    @Bindable var coordinator: AppCoordinator
    let zoomNamespace: Namespace.ID

    private let altitudePresets: [Double] = [0, 45, 72, 200, 500]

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
            .safeAreaInset(edge: .bottom) {
                if coordinator.isAltitudePanelExpanded {
                    floatingAltitudeCard
                        .padding(.horizontal, 14)
                        .padding(.bottom, 8)
                        .transition(.scale(scale: 0.94, anchor: .bottom).combined(with: .opacity))
                }
            }
            .animation(.smooth(duration: 0.25), value: coordinator.isAltitudePanelExpanded)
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

    private var floatingAltitudeCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Label("Altitude", systemImage: "mountain.2.fill")
                    .font(.subheadline.weight(.semibold))

                Spacer(minLength: 4)

                Text(String(format: "%.1f m", coordinator.targetAltitudeMeters))
                    .font(.subheadline.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.secondary)

                Button("Send") {
                    coordinator.sendAltitudeOnly()
                }
                .font(.caption.weight(.semibold))
                .buttonStyle(.glass)
                .controlSize(.small)
                .disabled(!coordinator.bleManager.state.isReady)

                Button {
                    withAnimation(.smooth(duration: 0.25)) {
                        coordinator.isAltitudePanelExpanded = false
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
                Text("Altitude")
            }
            .accessibilityValue(String(format: "%.1f m", coordinator.targetAltitudeMeters))

            HStack(spacing: 6) {
                ForEach(altitudePresets, id: \.self) { value in
                    let isSelected = abs(coordinator.targetAltitudeMeters - value) < 0.5
                    Button("\(Int(value))m") {
                        coordinator.targetAltitudeMeters = value
                    }
                    .font(.caption.monospacedDigit().weight(isSelected ? .semibold : .medium))
                    .frame(maxWidth: .infinity)
                    .buttonStyle(.glass)
                    .tint(isSelected ? .accentColor : nil)
                    .controlSize(.small)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .glassEffect(.regular, in: .rect(cornerRadius: 24))
    }
}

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
