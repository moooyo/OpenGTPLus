import SwiftUI

struct FavoritesSheet: View {
    @Bindable var coordinator: AppCoordinator
    @Environment(\.dismiss) private var dismiss

    @State private var filterText = ""

    var body: some View {
        NavigationStack {
            FavoritesListView(
                coordinator: coordinator,
                searchText: $filterText
            ) {
                dismiss()
            }
            .searchable(
                text: $filterText,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: "Filter saved spots or paste lat, lon"
            )
            .navigationTitle("Saved Favorites")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        coordinator.activeModal = .coordinateInput
                    } label: {
                        Label("Enter Coordinates", systemImage: "number")
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
