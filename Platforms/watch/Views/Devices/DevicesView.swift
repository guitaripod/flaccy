import FlaccyCore
import SwiftUI

/// The row that opens the person's other devices, wherever the watch offers it.
struct DevicesRow: View {
    var body: some View {
        BrowseRow(symbol: DevicesView.symbol, title: "Your Devices", detail: String(localized: "Control what they play"))
    }
}

/// Every device that is online through the person's Flaccy Server, the iPhone first, with what each one plays.
struct DevicesView: View {

    static let symbol = "laptopcomputer.and.iphone"

    let onOpen: (Route) -> Void

    private var remote: WatchDeviceRemote { .shared }

    var body: some View {
        Group {
            if let devices = remote.state?.devices, !devices.isEmpty {
                list(devices)
            } else if let notice = DeviceNotice(remote) {
                ScrollView { DeviceNoticeView(notice: notice) }
            } else {
                ProgressView()
            }
        }
        .navigationTitle("Your Devices")
        .task { await remote.follow() }
    }

    private func list(_ devices: [WristRemote.Device]) -> some View {
        List {
            if let notice = DeviceNotice(remote) {
                Section { DeviceNoticeLabel(notice: notice) }
            }
            ForEach(devices) { device in
                Button { onOpen(.device(device.id)) } label: { DeviceRow(device: device) }
                    .buttonStyle(.plain)
                    .disabled(!device.hasMusic)
            }
            if devices.count == 1 {
                Text("Open Flaccy on another device, and it shows up here.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .listRowBackground(Color.clear)
            }
        }
        .listStyle(.carousel)
    }
}

private struct DeviceRow: View {

    @Environment(\.isLuminanceReduced) private var isDimmed
    @Environment(\.dynamicTypeSize) private var typeSize

    let device: WristRemote.Device

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: device.symbol)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(device.isPlaying && !isDimmed ? AnyShapeStyle(WatchTheme.accentGradient) : AnyShapeStyle(.secondary))
                .frame(width: 26)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: device.name)
                    .font(.headline)
                    .lineLimit(typeSize.isAccessibilitySize ? 3 : 1)
                    .minimumScaleFactor(0.75)
                ForEach(device.lines, id: \.self) { line in
                    Text(verbatim: line)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(typeSize.isAccessibilitySize ? 3 : 1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: device.name))
        .accessibilityValue(Text(verbatim: device.summary))
        .accessibilityAddTraits(.isButton)
    }
}

extension WristRemote.Device {

    var symbol: String {
        switch kind {
        case .iphone: "iphone"
        case .ipad: "ipad"
        case .tv: "appletv"
        case .mac: "laptopcomputer"
        case .linux: "pc"
        case .other: "hifispeaker"
        }
    }

    /// What it does now: its song over its artist, or that it is quiet.
    var lines: [String] {
        guard hasMusic else { return [String(localized: "Not playing")] }
        let song = isPlaying ? title : String(localized: "Paused: \(title)")
        return artist.isEmpty || artist == song ? [song] : [song, artist]
    }

    /// The same in one breath, for VoiceOver.
    var summary: String { lines.joinedByDots() }
}

/// Why the devices cannot be seen or did not do what was asked.
struct DeviceNotice {
    let symbol: String
    let message: String

    @MainActor
    init?(_ remote: WatchDeviceRemote) {
        if remote.isPhoneAway {
            symbol = "iphone.slash"
            message = String(localized: "Your iPhone isn’t in reach. Keep it nearby.")
            return
        }
        guard let problem = remote.problem else { return nil }
        symbol = "exclamationmark.circle.fill"
        message = switch problem {
        case .noServer: String(localized: "Connect Flaccy on your iPhone to your Flaccy Server first.")
        case .needsPro: String(localized: "Controlling your devices comes with Flaccy Pro.")
        case .trialEnded: String(localized: "Your Flaccy trial has ended. Open Flaccy on your iPhone to keep listening.")
        case .serverUnreachable: String(localized: "Your iPhone can’t reach your Flaccy Server right now.")
        case .deviceOffline: String(localized: "That device is offline or has nothing to play.")
        case .didNotMove: String(localized: "The music didn’t move. It stays where it was.")
        case .failed: String(localized: "That didn’t work. Try again.")
        }
    }
}

struct DeviceNoticeLabel: View {
    let notice: DeviceNotice

    var body: some View {
        Label(notice.message, systemImage: notice.symbol)
            .font(.caption2)
            .foregroundStyle(.secondary)
    }
}

private struct DeviceNoticeView: View {
    let notice: DeviceNotice

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: notice.symbol)
                .font(.system(size: 26))
                .foregroundStyle(WatchTheme.accentGradient)
                .accessibilityHidden(true)
            Text(verbatim: notice.message)
                .font(.footnote)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
    }
}
