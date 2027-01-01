#if DEBUG && (targetEnvironment(simulator) || os(macOS))
import FlaccyCore
import FlaccyEngine
import Foundation
import MidgarCore

/// A household posed for store captures with no Flaccy Server behind it, from the seeded library: a computer this device
/// controls, playing the hero album with its volume and the rest of the album up next, a device paused partway into a song,
/// and one playing another album. `FLACCY_PLAY_ON_HAND` poses the other things the sheet can say: `here` is this device's own
/// music in hand (with `FLACCY_NO_QUEUE=1`, none at all) and `alone` no other device online. Debug builds in the simulator and
/// on the Mac only, where the seeded library is.
@MainActor
enum PlayOnStage {

    private static let selfID = "stage-self"
    private static let hand = ProcessInfo.processInfo.environment["FLACCY_PLAY_ON_HAND"]

    private struct Member {
        let id: String
        let name: String
        let kind: PlayOn.Kind
        let state: PlayOn.State
        let album: String
        let song: Int
        let positionMs: Int64
        let volume: Double?
    }

    /// Poses the household once the library's albums are in, then calls `posed`.
    static func pose(controlling: Bool = true, then posed: @escaping @MainActor () -> Void) {
        Task {
            await pose(controlling: controlling)
            posed()
        }
    }

    /// Poses the household once the library's albums are in. Not `controlling`, this device is quiet and is offered the music
    /// the computer plays.
    static func pose(controlling: Bool = true) async {
        var tries = 0
        while !Library.shared.albums.contains(where: { $0.title == ScreenshotSeeder.heroAlbum }), tries < 60 {
            try? await Task.sleep(for: .milliseconds(250))
            tries += 1
        }
        let controlling = controlling && (hand ?? "there") == "there"
        let members = hand == "alone" ? [] : household(around: PlayOnService.ownKind)
        var presences: [PlayOn.Presence] = []
        for member in members {
            guard let presence = await presence(of: member) else { continue }
            presences.append(presence)
        }
        PlayOnService.shared.stage(presences, controlling: controlling ? members.first?.id : nil, as: selfID)
        MidgarLog.info("Play On stage posed \(presences.count) devices", category: .sync)
    }

    /// The devices around one of `kind`: the first is the one it controls, a computer with a volume of its own.
    private static func household(around kind: PlayOn.Kind) -> [Member] {
        let mac = Member(
            id: "stage-mac", name: "MacBook Pro", kind: .mac, state: .playing, album: ScreenshotSeeder.heroAlbum, song: 2,
            positionMs: 72_000, volume: 0.64
        )
        let studio = Member(
            id: "stage-studio", name: "Studio", kind: .linux, state: .playing,
            album: kind == .mac ? ScreenshotSeeder.heroAlbum : "Signal Bloom", song: kind == .mac ? 2 : 0,
            positionMs: kind == .mac ? 72_000 : 48_000, volume: kind == .mac ? 0.64 : 0.8
        )
        let iPad = Member(
            id: "stage-ipad", name: "iPad Pro", kind: .ipad, state: kind == .mac ? .playing : .paused,
            album: kind == .mac ? "Signal Bloom" : "Aurorae", song: kind == .mac ? 0 : 1, positionMs: 151_000, volume: nil
        )
        let iPhone = Member(
            id: "stage-iphone", name: "iPhone", kind: .iphone, state: .paused, album: "Aurorae", song: 1,
            positionMs: 151_000, volume: nil
        )
        switch kind {
        case .mac: return [studio, iPhone, iPad]
        case .ipad: return [mac, iPhone, studio]
        default: return [mac, iPad, studio]
        }
    }

    /// Answers for a posed device, so that music can be sent to one: it takes a queue a moment later and plays it from where it
    /// was, as a real one does.
    static func obey(_ command: PlayOn.Command, by device: String) {
        guard case .load(let load) = command else { return }
        let service = PlayOnService.shared
        Task {
            try? await Task.sleep(for: .milliseconds(700))
            guard var now = service.roster[device]?.now else { return }
            now.queueId = load.transfer
            now.index = load.index
            now.count = Int64(load.songs.count)
            now.next = Array(load.songs.dropFirst(Int(load.index) + 1).prefix(PlayOn.nextLimit))
            service.pose(PlayOn.Presence(
                device: device, state: load.play ? .playing : .paused, song: load.songs[Int(load.index)], positionMs: load.positionMs,
                at: PlayOnService.nowMs, now: now
            ))
            service.answered(PlayOn.Ack(transfer: load.transfer, ok: true, reason: nil, missing: 0), from: device)
        }
    }

    private static func presence(of member: Member) async -> PlayOn.Presence? {
        guard let album = Library.shared.albums.first(where: { $0.title == member.album }), !album.tracks.isEmpty else {
            MidgarLog.error("Play On stage found no album \(member.album)", category: .sync)
            return nil
        }
        let tracks = album.tracks
        let index = min(member.song, tracks.count - 1)
        let root = AudioPlayer.local.libraryRoot
        let songs = await Task.detached { PlayOnLibrary.songs(for: tracks, libraryRoot: root) }.value
        guard let song = songs[index] else { return nil }
        var now = PlayOn.Now()
        now.name = member.name
        now.kind = member.kind
        now.durationMs = Int64((tracks[index].duration * 1000).rounded())
        now.volume = member.volume
        now.queueId = "\(member.id)-queue"
        now.rev = 1
        now.index = Int64(index)
        now.count = Int64(tracks.count)
        now.next = Array(songs[(index + 1)...].compactMap { $0 }.prefix(PlayOn.nextLimit))
        now.context = PlayOn.Context(kind: "album", title: album.title)
        now.format = "FLAC · 24/96"
        now.caps = member.volume == nil ? ["queue", "sleep"] : ["volume", "queue", "sleep"]
        return PlayOn.Presence(
            device: member.id, state: member.state, song: song, positionMs: member.positionMs, at: PlayOnService.nowMs, now: now
        )
    }
}
#endif
