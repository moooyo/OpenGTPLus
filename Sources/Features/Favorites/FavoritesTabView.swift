import SwiftUI

struct FavoritesTabView: View {
    @Bindable var coordinator: AppCoordinator
    @State private var filterText = ""

    var body: some View {
        NavigationStack {
            FavoritesListView(
                coordinator: coordinator,
                searchText: $filterText
            ) {
                coordinator.selectedTab = .map
            }
            .navigationTitle("Favorites")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        coordinator.activeModal = .coordinateInput
                    } label: {
                        Label("Enter Coordinates", systemImage: "number")
                    }
                }
            }
        }
    }
}
