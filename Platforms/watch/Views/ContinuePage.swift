import FlaccyCore
import SwiftUI

/// The first page of the wrist's vertical pager: the song to pick back up,
/// or, with nothing to continue, a big Shuffle All. A watch with no music yet
/// says how to send some instead of showing a button that does nothing.
struct ContinuePage: View {

    @Environment(WatchAudioPlayer.self) private var player
    @Environment(WatchLibraryStore.self) private var store
    @Environment(WatchSyncStatus.self) private var syncStatus
    @Environment(\.isLuminanceReduced) private var isDimmed
    @Environment(\.dynamicTypeSize) private var typeSize

    let onShowNowPlaying: () -> Void
    let onShowDevices: () -> Void

    @State private var look: CoverLook?

    private static let buttonHeight = max(46, (WatchScreen.width * 0.26).rounded())

    var body: some View {
        Group {
            if let summary = player.resumeSummary {
                continueContent(summary)
            } else if isWaitingForMusic {
                EmptyLibraryView(
                    errorReason: syncStatus.lastErrorReason, onShowDevices: syncStatus.hasDevices ? onShowDevices : nil
                )
            } else {
                shuffleContent
            }
        }
        .navigationTitle(player.resumeSummary == nil ? Text("Flaccy") : Text("Continue"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if syncStatus.hasDevices {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(action: onShowDevices) {
                        Image(systemName: DevicesView.symbol)
                            .foregroundStyle(.white)
                    }
                    .accessibilityLabel("Your Devices")
                }
            }
        }
    }

    private func continueContent(
        _ summary: (title: String, artist: String, albumTitle: String, artworkData: Data?)
    ) -> some View {
        ViewThatFits(in: .vertical) {
            continueStack(summary)
            ScrollView { continueStack(summary) }
        }
        .padding(.horizontal, WatchScreen.edge)
        .padding(.bottom, WatchScreen.edge)
        .ignoresSafeArea(edges: .bottom)
        .containerBackground(for: .tabView) {
            ArtworkBackdrop(data: summary.artworkData, seed: summary.albumTitle, look: look, controlsHeight: 130)
        }
        .task(id: player.currentItem?.id) {
            guard let item = player.currentItem else { return }
            look = await CoverLooks.shared.look(of: item)
        }
        .accessibilityElement(children: .contain)
    }

    private func continueStack(
        _ summary: (title: String, artist: String, albumTitle: String, artworkData: Data?)
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Spacer(minLength: 0)
            Text(summary.title)
                .font(.title3.weight(.semibold))
                .lineLimit(typeSize.isAccessibilitySize ? 4 : 2)
                .minimumScaleFactor(0.8)
            Text(summary.artist)
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.78))
                .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
            if let point = player.resumePoint {
                WatchSegmentedProgress(segments: point.segments(), isDimmed: isDimmed)
                    .padding(.vertical, 2)
                    .accessibilityHidden(true)
            }
            HStack(spacing: 6) {
                Button(action: resume) {
                    CapsuleLabel(title: Text("Resume"), symbol: "play.fill", height: Self.buttonHeight)
                        .foregroundStyle(isDimmed ? Color.white : Color.black)
                        .background(resumeBackground, in: Capsule())
                }
                .handGestureShortcut(.primaryAction)
                Button(action: shuffle) {
                    Image(systemName: "shuffle")
                        .font(.system(size: 18, weight: .semibold))
                        .frame(width: Self.buttonHeight * 1.15, height: Self.buttonHeight)
                        .background(Color.white.opacity(0.2), in: Capsule())
                }
                .accessibilityLabel(Text("Shuffle All"))
                .disabled(store.allTracks.isEmpty)
            }
            .buttonStyle(PressScaleButtonStyle())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var shuffleContent: some View {
        VStack(spacing: 8) {
            if syncStatus.incoming.isActive || syncStatus.incoming.preparing {
                ReceivingBanner(batch: syncStatus.incoming)
            }
            Button(action: shuffle) {
                VStack(spacing: 4) {
                    Image(systemName: "shuffle")
                        .font(.system(size: WatchScreen.width * 0.2, weight: .bold))
                    Text("Shuffle All")
                        .font(.title3.weight(.bold))
                    if !store.allTracks.isEmpty {
                        Text(WatchFormat.songs(store.allTracks.count))
                            .font(.caption2.weight(.medium))
                            .opacity(0.75)
                    }
                }
                .foregroundStyle(isDimmed ? Color.white : Color.black)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(resumeBackground, in: WatchScreen.footShape)
            }
            .buttonStyle(PressScaleButtonStyle())
            .handGestureShortcut(.primaryAction)
            .disabled(store.allTracks.isEmpty)
            .opacity(store.allTracks.isEmpty ? 0.45 : 1)
            .accessibilityHint(Text("Plays everything on this watch in random order"))
        }
        .padding(.horizontal, 4)
        .padding(.bottom, 4)
        .ignoresSafeArea(edges: .bottom)
    }

    /// Nothing on the wrist, nothing loading and nothing arriving: the guide is the only useful thing to show.
    private var isWaitingForMusic: Bool {
        store.isEmpty && !store.isLoading && !syncStatus.isReceiving
            && !syncStatus.incoming.isActive && !syncStatus.incoming.preparing
    }

    private var resumeBackground: AnyShapeStyle {
        isDimmed ? AnyShapeStyle(Color.white.opacity(0.22)) : AnyShapeStyle(WatchTheme.accentGradient)
    }

    private func resume() {
        player.resumePlayback()
        onShowNowPlaying()
    }

    private func shuffle() {
        guard !store.allTracks.isEmpty else { return }
        player.shuffleAll(store.allTracks)
        onShowNowPlaying()
    }
}

/// One capsule per track, filled up to where the listener stopped; a single
/// continuous bar when the queue is too long to count.
struct WatchSegmentedProgress: View {

    let segments: [Double]
    var isDimmed = false

    var body: some View {
        GeometryReader { proxy in
            let gap: CGFloat = 2
            let count = CGFloat(max(segments.count, 1))
            let width = (proxy.size.width - gap * (count - 1)) / count
            HStack(spacing: gap) {
                ForEach(Array(segments.enumerated()), id: \.offset) { _, fraction in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(isDimmed ? 0.12 : 0.22))
                        Capsule()
                            .fill(isDimmed ? AnyShapeStyle(Color.white.opacity(0.7)) : AnyShapeStyle(Color.white))
                            .frame(width: fraction > 0 ? max(width * min(fraction, 1), 3) : 0)
                    }
                    .frame(width: width)
                }
            }
        }
        .frame(height: 4)
    }
}
