import MidgarCommerce
import MidgarCommerceUI
import MidgarCore
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// Flaccy's rating ask, made by the shared ``MidgarReviewPrompter`` a beat after a good moment, only while the app is in
/// front with nothing else over the screen.
///
/// A song of the person's own heard through to its natural end is what a music player is for. Before
/// ``ReviewListening/songsBeforeAsking`` different ones, about an album, a song's end only adds to the momentum; after
/// it, a song's end is a good moment, which asks when another moment came in the half hour before it, so in a sitting
/// of listening rather than at a stray song. A Year in Music sent or saved is the peak; a lyric video, a playlist, a
/// song link, a cover or a chart passed on, and a made playlist kept, are good moments.
///
/// Flaccy holds nobody to the shared floors of days and visits: a music player stays alive behind the lock screen for
/// days, and the people who listened an album through in their first evening were never asked at all.
@MainActor
enum ReviewPrompt {

    /// No wait in days or visits: the album's worth of different finished songs is the proof of use.
    nonisolated static let floors = MidgarReviewFloors(daysSinceFirstLaunch: 0, sessions: 0)

    nonisolated static let policy: MidgarReviewPolicy = {
        let storage = MidgarReviewFileStorage(appID: FlaccyMidgar.appID)
        LegacyReviewState.migrate(from: .standard, into: storage)
        return MidgarReviewPolicy(storage: storage, floors: floors)
    }()

    private static let prompter = MidgarReviewPrompter(policy: policy)
    private static let listening = ReviewListening()

    /// Counts this launch and every return to Flaccy after a while away. Call it once at launch.
    static func start() {
        prompter.start()
    }

    #if canImport(UIKit)
    /// Reports a moment as it ends, over the screen it ended on, or over the whole window when there is none.
    static func note(_ moment: MidgarReviewMoment, from anchor: UIViewController? = nil) {
        prompter.note(moment, from: anchor)
    }
    #else
    /// Reports a moment as it ends, in the view controller it ended in, or in the key window when there is none.
    static func note(_ moment: MidgarReviewMoment, from anchor: NSViewController? = nil) {
        prompter.note(moment, from: anchor)
    }
    #endif

    /// Call when the song `title` by `artist` plays through to its natural end (not a manual skip). A repeat-one loop
    /// reports the same song each time round, which counts once toward the album's worth.
    static func noteSongFinished(title: String, artist: String) {
        note(songMoment(heardEnough: listening.noteSongFinished(title: title, artist: artist)))
    }

    /// A song's end: a good moment once an album's worth of different songs has been heard through, momentum before.
    nonisolated static func songMoment(heardEnough: Bool) -> MidgarReviewMoment {
        heardEnough ? .good(.completion) : .minor(.completion)
    }
}
