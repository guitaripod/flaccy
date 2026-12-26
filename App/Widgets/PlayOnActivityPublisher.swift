import ActivityKit
import FlaccyCore
import Foundation
import MidgarCore
import UIKit

/// Keeps the lock screen's remote in step with the device this iPhone or iPad controls: it appears once the person takes
/// control, follows the song for as long as Flaccy hears of it, and goes the moment control ends. An Apple TV gets none, since
/// iOS shows its own remote for one.
@MainActor
final class PlayOnActivityPublisher {

    static let shared = PlayOnActivityPublisher()

    private var activity: Activity<PlayOnActivityAttributes>?
    private var shown: PlayOnActivityAttributes.ContentState?
    private var shownUntil: Date?
    private var observers: [NSObjectProtocol] = []
    private var updates: Task<Void, Never>?

    private static let pausedLifetime: TimeInterval = 30 * 60

    private init() {}

    func start() {
        guard observers.isEmpty else { return }
        activity = Activity<PlayOnActivityAttributes>.activities.first
        for name in [PlayOnService.didChange, WidgetShelfPublisher.didChange, UIApplication.didBecomeActiveNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            })
        }
        refresh()
    }

    private func refresh() {
        let service = PlayOnService.shared
        guard let target = service.target else {
            if !service.controlsAnother { end() }
            return
        }
        guard service.kind(of: target) != .tv else { return end() }
        guard service.isOnline else { return }
        guard let song = service.remoteCurrentTrack else { return end() }
        let shelf = WidgetShelfPublisher.shared.shelf.nowPlaying
        let state = PlayOnActivityAttributes.ContentState(
            device: service.name(of: target), symbol: PlayOnCopy.symbol(for: service.kind(of: target)), title: song.title,
            artist: song.artist, artworkFile: shelf?.title == song.title ? shelf?.artworkFile : nil, isPlaying: service.remotePlaying
        )
        show(state, until: end(of: song, service))
    }

    /// When the song this device last heard of must be over; a paused one is trusted for half an hour.
    private func end(of song: Track, _ service: PlayOnService) -> Date {
        guard service.remotePlaying else { return Date().addingTimeInterval(Self.pausedLifetime) }
        let left = TimeInterval(service.remoteDurationMs - service.remotePositionMs) / 1000
        return Date().addingTimeInterval(max(left, 5) + 2)
    }

    private func show(_ state: PlayOnActivityAttributes.ContentState, until: Date) {
        let moved = shownUntil.map { abs($0.timeIntervalSince(until)) > 5 } ?? true
        guard state != shown || moved else { return }
        let content = ActivityContent(state: state, staleDate: until)
        if let activity, activity.activityState == .active || activity.activityState == .stale {
            shown = state
            shownUntil = until
            let id = activity.id
            enqueue { await Self.update(id, with: content) }
            return
        }
        guard ActivityAuthorizationInfo().areActivitiesEnabled, UIApplication.shared.applicationState == .active else { return }
        do {
            activity = try Activity.request(attributes: PlayOnActivityAttributes(), content: content)
            shown = state
            shownUntil = until
            MidgarLog.info("The lock screen shows the remote for another device", category: .ui)
        } catch {
            MidgarLog.notice("The lock screen's remote could not start: \(error.localizedDescription)", category: .ui)
        }
    }

    private func end() {
        shown = nil
        shownUntil = nil
        activity = nil
        let left = Set(Activity<PlayOnActivityAttributes>.activities.map(\.id))
        guard !left.isEmpty else { return }
        enqueue { await Self.end(left) }
    }

    private nonisolated static func update(_ id: String, with content: ActivityContent<PlayOnActivityAttributes.ContentState>) async {
        for activity in Activity<PlayOnActivityAttributes>.activities where activity.id == id {
            await activity.update(content)
        }
    }

    private nonisolated static func end(_ ids: Set<String>) async {
        for activity in Activity<PlayOnActivityAttributes>.activities where ids.contains(activity.id) {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }

    /// Hands the system one change at a time, in the order they were made.
    private func enqueue(_ change: @escaping @Sendable () async -> Void) {
        let earlier = updates
        updates = Task {
            await earlier?.value
            await change()
        }
    }
}
