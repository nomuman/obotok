import SwiftUI

struct MilkCarton: View {
    @Environment(\.appTheme) private var theme

    var body: some View {
        Image(decorative: theme.asset("MilkCarton")).resizable().scaledToFit()
            .shadow(color: .black.opacity(0.24), radius: 3, y: 4)
            .allowsHitTesting(false).accessibilityHidden(true)
    }
}
