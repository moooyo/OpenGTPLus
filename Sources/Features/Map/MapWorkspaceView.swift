import CoreLocation
import GTPlusCore
import MapKit
import SwiftUI

struct MapWorkspaceView: View {
    @Bindable var coordinator: AppCoordinator
    @Namespace private var zoomNamespace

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
                FloatingMapDock(
                    coordinator: coordinator,
                    zoomNamespace: zoomNamespace
                )
            }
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
        .sheet(item: $coordinator.activeModal) { modal in
            switch modal {
            case .diagnostics:
                DiagnosticsSheet(coordinator: coordinator)
                    .navigationTransition(.zoom(sourceID: "dongle-status", in: zoomNamespace))
            case .placeSearch:
                PlaceSearchSheet(coordinator: coordinator)
                    .navigationTransition(.zoom(sourceID: "place-search", in: zoomNamespace))
            case .favorites:
                FavoritesSheet(coordinator: coordinator)
                    .navigationTransition(.zoom(sourceID: "favorites-sheet", in: zoomNamespace))
            case .coordinateInput:
                CoordinateInputSheet(coordinator: coordinator)
                    .presentationDetents([.medium, .large])
            }
        }
    }
}

/// Isolates high-frequency `mapCenterDisplayCoordinate` reads so continuous panning
/// does not invalidate `MapWorkspaceView`'s Map, markers, or toolbar.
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
