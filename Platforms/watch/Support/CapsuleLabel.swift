import SwiftUI

/// The words and symbol of a wide button. At the largest text sizes the symbol gives its room to the words.
struct CapsuleLabel: View {

    @Environment(\.dynamicTypeSize) private var typeSize

    let title: Text
    let symbol: String
    let height: CGFloat

    var body: some View {
        HStack(spacing: 6) {
            if !typeSize.isAccessibilitySize { Image(systemName: symbol) }
            title
        }
        .font(.headline)
        .lineLimit(1)
        .minimumScaleFactor(0.55)
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, minHeight: height)
    }
}
