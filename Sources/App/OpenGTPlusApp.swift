import SwiftUI

@main
struct OpenGTPlusApp: App {
    @State private var coordinator = AppCoordinator()

    var body: some Scene {
        WindowGroup {
            MapWorkspaceView(coordinator: coordinator)
                .task {
                    coordinator.startServices()
                }
        }
    }
}
