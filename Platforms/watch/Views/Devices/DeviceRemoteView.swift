import FlaccyCore
import SwiftUI
import WatchKit

/// One device's music under the thumb: its song, the scrubber, the transport, the crown for its level, and a button that moves
/// the music to another device, this iPhone among them.
struct DeviceRemoteView: View {

    @Environment(\.isLuminanceReduced) private var isDimmed
    @Environment(\.dismiss) private var dismiss

    let id: String

    @State private var scrubFraction: Double?
    @State private var level = 0.0
    @State private var isTurning = false
    @State private var turnCount = 0
    @State private var isChoosing = false

    private static let crownRest: Duration = .milliseconds(1_500)

    private var remote: WatchDeviceRemote { .shared }

    var body: some View {
        Group {
            if let device = remote.state?[id] {
                withCrown(device)
            } else {
                ProgressView()
            }
        }
        .navigationTitle(Text(verbatim: remote.state?[id]?.name ?? ""))
        .navigationBarTitleDisplayMode(.inline)
        .task { await remote.follow() }
        .sheet(isPresented: $isChoosing) {
            if let device = remote.state?[id] {
                DestinationsView(source: device, onMoved: { dismiss() })
            }
        }
    }

    @ViewBuilder
    private func withCrown(_ device: WristRemote.Device) -> some View {
        if let volume = device.volume {
            controls(device)
                .focusable()
                .digitalCrownRotation(
                    $level, from: 0, through: 1, by: 0.02, sensitivity: .low, isContinuous: false, isHapticFeedbackEnabled: true
                )
                .overlay(alignment: .top) {
                    VolumeHUD(volume: level)
                        .opacity(isTurning && !isDimmed ? 1 : 0)
                        .animation(.easeOut(duration: 0.2), value: isTurning)
                        .allowsHitTesting(false)
                }
                .onAppear { level = volume }
                .onChange(of: volume) { _, reported in if !isTurning { level = reported } }
                .onChange(of: level) { _, turned in crownTurned(to: turned, device) }
                .task(id: turnCount) { await restCrown() }
        } else {
            controls(device)
        }
    }

    private func controls(_ device: WristRemote.Device) -> some View {
        let width = WKInterfaceDevice.current().screenBounds.width
        return ViewThatFits(in: .vertical) {
            layout(device, metrics: .scaled(1.5, screenWidth: width))
            layout(device, metrics: .scaled(1, screenWidth: width))
            layout(device, metrics: .scaled(0.5, screenWidth: width))
            layout(device, metrics: .scaled(0, screenWidth: width))
            ScrollView { layout(device, metrics: .scaled(0, screenWidth: width)) }
        }
        .padding(.horizontal, 2)
    }

    private func layout(_ device: WristRemote.Device, metrics: NowPlayingMetrics) -> some View {
        VStack(spacing: metrics.spacing + 2) {
            song(device)
            scrubber(device, metrics)
            TransportButtons(
                metrics: metrics, isPlaying: device.isPlaying,
                onPrevious: { remote.press(.previous, on: device) },
                onPlayPause: { remote.press(device.isPlaying ? .pause : .play, on: device) },
                onNext: { remote.press(.next, on: device) }
            )
            if let notice = DeviceNotice(remote) {
                DeviceNoticeLabel(notice: notice)
            } else if !isDimmed {
                moveButton(device)
            }
        }
    }

    private func song(_ device: WristRemote.Device) -> some View {
        VStack(spacing: 1) {
            MarqueeText(
                text: device.hasMusic ? device.title : String(localized: "Not playing"), font: .headline, alignment: .center,
                isAnimated: !isDimmed
            )
            MarqueeText(text: device.artist, font: .caption, alignment: .center, isAnimated: !isDimmed)
                .foregroundStyle(.white.opacity(isDimmed ? 0.6 : 0.72))
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private func scrubber(_ device: WristRemote.Device, _ metrics: NowPlayingMetrics) -> some View {
        let duration = TimeInterval(device.durationMs) / 1000
        return TimelineView(.periodic(from: .now, by: device.isPlaying ? 1 : 60)) { _ in
            let position = remote.position(of: device)
            VStack(spacing: 0) {
                NowPlayingProgressBar(
                    progress: duration > 0 ? position / duration : 0,
                    duration: duration,
                    isDimmed: isDimmed,
                    height: metrics.progressHeight,
                    scrubFraction: $scrubFraction,
                    onSeek: { remote.press(.seek(ms: Int64($0 * duration * 1000)), on: device) }
                )
                times(shown: scrubFraction.map { $0 * duration } ?? position, duration: duration)
            }
        }
        .playbackOrder()
    }

    private func times(shown: TimeInterval, duration: TimeInterval) -> some View {
        HStack {
            Text(TimeFormat.string(shown))
            Spacer()
            Text("-" + TimeFormat.string(max(0, duration - shown)))
        }
        .font(.caption2.monospacedDigit())
        .foregroundStyle(.white.opacity(0.6))
        .opacity(isDimmed ? 0 : 1)
        .accessibilityHidden(true)
    }

    private func moveButton(_ device: WristRemote.Device) -> some View {
        Button { isChoosing = true } label: {
            Label("Play On…", systemImage: DevicesView.symbol)
                .font(.footnote.weight(.semibold))
                .lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: 30)
                .background(Color.white.opacity(0.14), in: Capsule())
        }
        .buttonStyle(PressScaleButtonStyle())
        .disabled(!device.hasMusic || (remote.state?.devices.count ?? 0) < 2)
        .accessibilityHint(Text("Moves the music to another device"))
    }

    private func crownTurned(to level: Double, _ device: WristRemote.Device) {
        guard abs(level - (device.volume ?? level)) > 0.005 else { return }
        isTurning = true
        turnCount &+= 1
        remote.setVolume(level, of: device)
    }

    private func restCrown() async {
        guard isTurning else { return }
        try? await Task.sleep(for: Self.crownRest)
        guard !Task.isCancelled else { return }
        isTurning = false
    }
}

/// Where the music of `source` can go.
private struct DestinationsView: View {

    @Environment(\.dismiss) private var dismiss

    let source: WristRemote.Device
    let onMoved: () -> Void

    private var remote: WatchDeviceRemote { .shared }

    var body: some View {
        NavigationStack {
            List {
                ForEach((remote.state?.devices ?? []).filter { $0.id != source.id }) { device in
                    Button { move(to: device) } label: {
                        HStack {
                            Label { Text(verbatim: device.name) } icon: { Image(systemName: device.symbol) }
                            Spacer(minLength: 0)
                            if remote.destination == device.id { ProgressView().frame(width: 24) }
                        }
                    }
                    .disabled(remote.destination != nil)
                }
                if remote.destination == nil, let notice = DeviceNotice(remote) { DeviceNoticeLabel(notice: notice) }
            }
            .navigationTitle("Play On…")
        }
    }

    private func move(to device: WristRemote.Device) {
        Task {
            guard await remote.move(from: source.id, to: device.id) else { return }
            dismiss()
            onMoved()
        }
    }
}
