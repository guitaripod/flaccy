import FlaccyCore
import Foundation

/// What today's album says of itself, the same on the iPhone, the iPad and the Mac.
struct DiscoverTodayWords: Equatable {

    /// What one publication made of it: "Pitchfork" and "9.3/10".
    struct Verdict: Hashable {
        let by: String
        let said: String
    }

    let title: String
    let artist: String
    /// Why it was picked: "Because you play Thom Yorke".
    let reason: String
    /// Whether the person's own music led to it.
    let isTheirs: Bool
    /// "2007 · Art Rock".
    let facts: String
    /// "10 songs · 42 min", as much of it as is known.
    let length: String
    /// How its story begins.
    let story: String
    let score: Int
    /// "31 reviews", empty when there are none.
    let reviews: String
    let verdicts: [Verdict]
    let place: Discover.Place
    let canPreview: Bool
    let isPreviewing: Bool

    init(_ model: DiscoverAlbumModel, because artist: Int?) {
        let (album, details) = (model.album, model.details)
        title = album.title
        self.artist = album.credit
        isTheirs = artist != nil
        reason = artist.flatMap { place in model.world.map { DiscoverCopy.because($0.catalog.artists[place].name) } } ?? String(localized: "Trending this week")
        facts = DiscoverCardWords.facts(album, in: model.world)
        length = DiscoverCopy.length(songs: details.map { $0.tracks.count }.flatMap { $0 > 0 ? $0 : nil } ?? album.songs, seconds: details?.seconds ?? 0)
        story = model.story?.text ?? ""
        score = album.score
        let count = max(details?.critics?.count ?? 0, album.reviews)
        reviews = count > 0 ? DiscoverCopy.reviews(count) : ""
        verdicts = details?.critics?.reviews.filter { !$0.verdict.isEmpty }.map { Verdict(by: $0.by, said: $0.verdict) } ?? []
        place = model.standing
        canPreview = !model.clips.isEmpty
        isPreviewing = model.isPlaying
    }

    /// The whole card in one sentence, for VoiceOver.
    var spoken: String {
        var parts = [DiscoverCopy.todaysAlbum, String(localized: "\(title) by \(artist)"), reason]
        if !facts.isEmpty { parts.append(facts) }
        if score > 0 { parts.append(String(localized: "critics \(score) out of 100")) }
        if case .wanted = place { parts.append(DiscoverCopy.onYourWantlist) }
        if !story.isEmpty { parts.append(story) }
        return parts.joined(separator: ", ")
    }
}
