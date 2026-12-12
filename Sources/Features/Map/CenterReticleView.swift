import SwiftUI

struct CenterReticleView: View {
    let isLockedHere: Bool

    var body: some View {
        ZStack {
            // Soft outer halo for contrast over both bright roads and dark satellite imagery
            Circle()
                .stroke(Color.black.opacity(0.22), lineWidth: 4.5)
                .frame(width: 24, height: 24)

            Circle()
                .stroke(Color.white, lineWidth: 2.5)
                .frame(width: 24, height: 24)

            Circle()
                .stroke(isLockedHere ? Color.green : Color.accentColor, lineWidth: 1.5)
                .frame(width: 20, height: 20)

            Circle()
                .fill(isLockedHere ? Color.green : Color.accentColor)
                .frame(width: 5, height: 5)
        }
        .shadow(color: .black.opacity(0.2), radius: 3, y: 1)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
