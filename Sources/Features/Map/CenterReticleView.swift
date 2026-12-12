import SwiftUI

struct CenterReticleView: View {
    let isLockedHere: Bool

    var body: some View {
        ZStack {
            Circle()
                .strokeBorder(isLockedHere ? Color.green : Color.accentColor, lineWidth: 2)
                .frame(width: 28, height: 28)
                .shadow(color: .black.opacity(0.25), radius: 3, y: 1)

            Circle()
                .fill(isLockedHere ? Color.green : Color.accentColor)
                .frame(width: 6, height: 6)

            Rectangle()
                .fill((isLockedHere ? Color.green : Color.accentColor).opacity(0.85))
                .frame(width: 1.5, height: 10)
                .offset(y: -17)

            Rectangle()
                .fill((isLockedHere ? Color.green : Color.accentColor).opacity(0.85))
                .frame(width: 1.5, height: 10)
                .offset(y: 17)

            Rectangle()
                .fill((isLockedHere ? Color.green : Color.accentColor).opacity(0.85))
                .frame(width: 10, height: 1.5)
                .offset(x: -17)

            Rectangle()
                .fill((isLockedHere ? Color.green : Color.accentColor).opacity(0.85))
                .frame(width: 10, height: 1.5)
                .offset(x: 17)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
