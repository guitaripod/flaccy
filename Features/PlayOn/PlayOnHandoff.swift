import FlaccyCore
import FlaccyEngine
import Foundation
import MidgarCore

/// Handoff for the music: while this device plays it says so to the person's other Apple devices nearby, whose Dock or app
/// switcher then shows Flaccy, and opening it there brings the music over.
@MainActor
final class PlayOnHandoff {

    static let shared = PlayOnHandoff()
    static let activityType = "com.midgarcorp.flaccy.playing"
    private static let deviceKey = "device"

    private var activity: NSUserActivity?
    private var observers: [NSObjectProtocol] = []

    private init() {}

    func start() {
        guard observers.isEmpty else { return }
        for name in [PlayOnService.didChange, PlaybackEngine.trackDidChange, PlaybackEngine.playbackStateDidChange] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            })
        }
        refresh()
    }

    private func refresh() {
        let service = PlayOnService.shared
        let engine = AudioPlayer.local.engine
        guard service.isAvailable, engine.isPlaying, let device = service.selfID, let track = engine.currentTrack else {
            activity?.invalidate()
            activity = nil
            return
        }
        let title = track.artist.isEmpty ? track.title : [track.title, track.artist].joinedByDots()
        if let activity, activity.title == title, activity.userInfo?[Self.deviceKey] as? String == device { return }
        let next = activity ?? NSUserActivity(activityType: Self.activityType)
        next.title = title
        next.userInfo = [Self.deviceKey: device]
        next.requiredUserInfoKeys = [Self.deviceKey]
        next.isEligibleForHandoff = true
        next.isEligibleForSearch = false
        next.needsSave = true
        if activity == nil { next.becomeCurrent() }
        activity = next
    }

    /// Brings over the music of the device the person picked up from; false when `activity` is not one of these.
    @discardableResult
    func take(_ activity: NSUserActivity) -> Bool {
        guard activity.activityType == Self.activityType, let device = activity.userInfo?[Self.deviceKey] as? String else { return false }
        MidgarLog.info("Handoff asked for the music of another device", category: .sync)
        Task {
            let service = PlayOnService.shared
            guard await service.reachDevices(), service.canPlayHere(from: device) else {
                service.notify(String(localized: "\(service.name(of: device)) didn't move the music."), .error)
                return
            }
            service.bringHere(from: device)
        }
        return true
    }
}
