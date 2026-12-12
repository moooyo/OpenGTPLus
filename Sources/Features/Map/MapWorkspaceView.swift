import CoreLocation
import GTPlusCore
import MapKit
import SwiftUI

struct MapWorkspaceView: View {
    @Bindable var coordinator: AppCoordinator

    @ScaledMetric(relativeTo: .body) private var compactSheetHeight: CGFloat = 132
    @State private var sheetDetent: PresentationDetent = .height(132)
    @State private var showControlSheet = true
    @State private var showDiagnosticsModal = false
    @State private var pendingDiagnosticsOpen = false
    @Namespace private var zoomNamespace

    private var compactDetent: PresentationDetent {
        .height(max(132, min(220, compactSheetHeight)))
    }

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
                                .fill(Color.green.opacity(0.2))
                                .frame(width: 34, height: 34)
                            Image(systemName: "mappin.circle.fill")
                                .font(.title2)
                                .foregroundStyle(.white, .green)
                                .shadow(radius: 2)
                        }
                    }
                }

                ForEach(coordinator.favoritesStore.favorites) { spot in
                    let display = spot.mapDisplayCoordinate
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
                coordinator.updateMapCenter(from: context.region.center)
            }
            .overlay {
                ReticleStatusOverlay(coordinator: coordinator)
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    DongleStatusPill(
                        connectionState: coordinator.bleManager.state,
                        isAccessoryVerified: coordinator.isAccessoryVerified
                    ) {
                        coordinator.showDiagnosticsSheet = true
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
        .onAppear {
            sheetDetent = compactDetent
        }
        .onChange(of: compactSheetHeight) {
            if sheetDetent != .medium && sheetDetent != .large {
                sheetDetent = compactDetent
            }
        }
        .onChange(of: coordinator.showDiagnosticsSheet) { _, wantsDiagnostics in
            if wantsDiagnostics {
                if showControlSheet {
                    pendingDiagnosticsOpen = true
                    showControlSheet = false
                } else {
                    showDiagnosticsModal = true
                }
            } else {
                showDiagnosticsModal = false
            }
        }
        .sheet(isPresented: $showControlSheet, onDismiss: {
            if pendingDiagnosticsOpen {
                pendingDiagnosticsOpen = false
                showDiagnosticsModal = true
            }
        }) {
            LocationControlSheet(
                coordinator: coordinator,
                selectedDetent: $sheetDetent,
                compactDetent: compactDetent
            )
            .presentationDetents([compactDetent, .medium, .large], selection: $sheetDetent)
            .presentationDragIndicator(.visible)
            .presentationBackgroundInteraction(.enabled(upThrough: .medium))
            .interactiveDismissDisabled()
        }
        .sheet(isPresented: $showDiagnosticsModal, onDismiss: {
            coordinator.showDiagnosticsSheet = false
            showControlSheet = true
        }) {
            DiagnosticsSheet(coordinator: coordinator)
                .navigationTransition(.zoom(sourceID: "dongle-status", in: zoomNamespace))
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
