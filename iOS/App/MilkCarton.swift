import SwiftUI

struct MilkCarton: View {
    var body: some View {
        Image(decorative: "MilkCarton").resizable().scaledToFit()
            .shadow(color: .black.opacity(0.24), radius: 3, y: 4)
            .allowsHitTesting(false).accessibilityHidden(true)
    }
}
