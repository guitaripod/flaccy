import Foundation
import MidgarCommerce
import Testing
@testable import flaccy

struct ReviewListeningTests {
    /// Holds one review state in memory. Reads and writes happen under one lock.
    private final class MemoryStorage: MidgarReviewStorage, @unchecked Sendable {
        private let lock = NSLock()
        private var state = MidgarReviewState()

        func load() -> MidgarReviewState {
            lock.withLock { state }
        }

        func save(_ state: MidgarReviewState) -> Bool {
            lock.withLock { self.state = state }
            return true
        }
    }

    private func freshDefaults() -> UserDefaults {
        let suite = "flaccy.tests.review.listening.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    @Test func theAskWaitsForAnAlbumsWorthOfDifferentSongs() {
        let listening = ReviewListening(defaults: freshDefaults())
        for song in 1..<ReviewListening.songsBeforeAsking {
            #expect(!listening.noteSongFinished(title: "Song \(song)", artist: "Harbor"), "song \(song)")
        }
        #expect(listening.noteSongFinished(title: "Last Song", artist: "Harbor"))
        #expect(listening.finishedSongs == ReviewListening.songsBeforeAsking)
    }

    @Test func oneSongOnRepeatNeverEarnsTheAsk() {
        let listening = ReviewListening(defaults: freshDefaults())
        for round in 1...40 {
            #expect(!listening.noteSongFinished(title: "Tide", artist: "Harbor"), "round \(round)")
        }
        #expect(listening.finishedSongs == 1)
    }

    @Test func theSameSongInAnotherFileOrSpellingCountsOnce() {
        let listening = ReviewListening(defaults: freshDefaults())
        _ = listening.noteSongFinished(title: "Déjà Vu", artist: "Harbor")
        _ = listening.noteSongFinished(title: "deja vu ", artist: "HARBOR")
        #expect(listening.finishedSongs == 1)
        _ = listening.noteSongFinished(title: "Déjà Vu", artist: "Another Band")
        #expect(listening.finishedSongs == 2)
    }

    @Test func everySongAfterTheAlbumCountsAndTheListStopsGrowing() {
        let defaults = freshDefaults()
        let listening = ReviewListening(defaults: defaults)
        for song in 0..<(ReviewListening.songsBeforeAsking + 5) {
            _ = listening.noteSongFinished(title: "Song \(song)", artist: "Harbor")
        }
        #expect(listening.noteSongFinished(title: "Song 0", artist: "Harbor"))
        #expect(listening.finishedSongs == ReviewListening.songsBeforeAsking)
        #expect(ReviewListening(defaults: defaults).noteSongFinished(title: "Song 99", artist: "Harbor"))
    }

    @Test func theSongThatCompletesTheAlbumAsksInTheFirstEvening() {
        let policy = MidgarReviewPolicy(
            storage: MemoryStorage(), appVersion: "2.2.0", clock: { Date(timeIntervalSince1970: 1_800_000_000) },
            center: NotificationCenter(), floors: ReviewPrompt.floors)
        policy.beginSession()
        #expect(policy.noteMoment(ReviewPrompt.songMoment(heardEnough: false)) == .hold(.momentTooSmall))
        #expect(policy.noteMoment(ReviewPrompt.songMoment(heardEnough: true)) == .prompt)
    }

    @Test func aStraySongEndWithNothingBeforeItDoesNotAsk() {
        let policy = MidgarReviewPolicy(
            storage: MemoryStorage(), appVersion: "2.2.0", clock: { Date(timeIntervalSince1970: 1_800_000_000) },
            center: NotificationCenter(), floors: ReviewPrompt.floors)
        policy.beginSession()
        #expect(policy.noteMoment(ReviewPrompt.songMoment(heardEnough: true)) == .hold(.momentTooSmall))
    }

    @Test func theSharedFloorsWouldHaveHeldTheSameListenerBack() {
        let policy = MidgarReviewPolicy(
            storage: MemoryStorage(), appVersion: "2.2.0", clock: { Date(timeIntervalSince1970: 1_800_000_000) },
            center: NotificationCenter())
        policy.beginSession()
        policy.noteMoment(ReviewPrompt.songMoment(heardEnough: false))
        #expect(policy.noteMoment(ReviewPrompt.songMoment(heardEnough: true)) == .hold(.tooFewSessions))
    }
}
