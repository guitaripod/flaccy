import FlaccyCore
import SwiftUI

/// The cover of an album Discover shows, which comes over the network the first time it is looked at.
struct DiscoverCover: View {

    let album: Discover.Leaf
    let size: WatchCovers.Size
    let cornerRadius: CGFloat
    let side: CGFloat

    @State private var data: Data?

    var body: some View {
        ArtworkView(data: data, seed: album.id, cornerRadius: cornerRadius, side: side)
            .task(id: album.art) { data = await WatchCovers.shared.cover(album.art, size) }
            .accessibilityHidden(true)
    }
}
