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
    /// The same in fewer words, for a place the sentence is too long for: "Like Thom Yorke".
    let shortReason: String
    /// Whether the person's own music led to it.
    let isTheirs: Bool
    /// "2007" and "Art Rock", as much of it as is known.
    let facts: [String]
    /// "10 songs" and "42 min", as much of it as is known.
    let length: [String]
    /// How its story begins.
    let story: String
    let score: Int
    /// "31 reviews", empty when there are none.
    let reviews: String
    let verdicts: [Verdict]
    let place: Discover.Place
    let canPreview: Bool
    let isPreviewing: Bool

    /// What an album says once its page knows it, with the catalogue in hand.
    init(_ model: DiscoverAlbumModel, because artist: Int?) {
        self.init(
            model.album, facts: DiscoverCardWords.facts(model.album, in: model.world),
            because: artist.flatMap { place in model.world.map { $0.catalog.artists[place].name } } ?? "",
            details: model.details, story: model.story?.text ?? "", place: model.standing, canPreview: !model.clips.isEmpty, isPreviewing: model.isPlaying
        )
    }

    /// What it says on Home, where only its leaf is in hand and `details` come later or not at all.
    init(_ leaf: Discover.Leaf, details: Discover.AlbumDetails?, story: String, place: Discover.Place, isPreviewing: Bool) {
        self.init(
            leaf.album, facts: leaf.facts, because: leaf.because, details: details, story: story, place: place, canPreview: leaf.apple > 0, isPreviewing: isPreviewing
        )
    }

    private init(
        _ album: Discover.Album, facts: [String], because name: String, details: Discover.AlbumDetails?, story: String, place: Discover.Place, canPreview: Bool, isPreviewing: Bool
    ) {
        title = album.title
        artist = album.credit
        isTheirs = !name.isEmpty
        reason = name.isEmpty ? String(localized: "Trending this week") : DiscoverCopy.because(name)
        shortReason = name.isEmpty ? reason : DiscoverCopy.like(name)
        self.facts = facts
        length = DiscoverCopy.length(songs: details.map { $0.tracks.count }.flatMap { $0 > 0 ? $0 : nil } ?? album.songs, seconds: details?.seconds ?? 0)
        self.story = story
        score = album.score
        let count = max(details?.critics?.count ?? 0, album.reviews)
        reviews = count > 0 ? DiscoverCopy.reviews(count) : ""
        verdicts = details?.critics?.reviews.filter { !$0.verdict.isEmpty }.map { Verdict(by: $0.by, said: $0.verdict) } ?? []
        self.place = place
        self.canPreview = canPreview
        self.isPreviewing = isPreviewing
    }

    /// The facts and the length, each on a line: "2007 · Art Rock" over "10 songs · 42 min".
    var twoLines: String {
        [facts, length].filter { !$0.isEmpty }.map { $0.joinedByDots() }.joined(separator: "\n")
    }

    /// The whole card in one sentence, for VoiceOver.
    var spoken: String {
        var parts = [DiscoverCopy.todaysAlbum, String(localized: "\(title) by \(artist)"), reason]
        if !facts.isEmpty { parts.append(facts.joinedByDots()) }
        if score > 0 { parts.append(String(localized: "critics \(score) out of 100")) }
        if case .wanted = place { parts.append(DiscoverCopy.onYourWantlist) }
        if !story.isEmpty { parts.append(story) }
        return parts.joined(separator: ", ")
    }
}
