import FlaccyCore
import Foundation

/// The catalogue as it stands today: the day's feed and a country's charts laid over it, ready to be asked.
nonisolated struct DiscoverEdition: Sendable {

    /// The country whose charts stand in for one Apple keeps none of.
    static let otherCountry = "us"

    /// Tells one from the next, whose albums may stand in other places.
    let id = UUID()
    let world: Discover.World
    /// Whether the catalogue itself is in it, and not the day's feed alone.
    let isWhole: Bool
    /// The country its charts are of, in two letters.
    let country: String

    /// The day its newest part was made, "2026-12-23".
    var date: String { world.catalog.date }

    /// Reads an edition from the files kept, `nil` when there is neither a catalogue nor a feed among them.
    @concurrent
    static func kept(in files: DiscoverFiles, country: String) async -> DiscoverEdition? {
        let catalog = await read(.catalog, in: files)
        let feed = await read(.feed, in: files)
        guard var whole = catalog ?? feed else { return nil }
        let isWhole = catalog != nil
        if isWhole, let feed { whole.merge(feed) }
        var chartsAreOf = country
        if let charts = await read(.charts(country), in: files) {
            whole.merge(charts)
        } else if let charts = await read(.charts(otherCountry), in: files) {
            whole.merge(charts)
            chartsAreOf = otherCountry
        }
        if let date = feed?.date { whole.date = max(whole.date, date) }
        return DiscoverEdition(world: Discover.World(whole), isWhole: isWhole, country: chartsAreOf)
    }

    /// One file read as a catalogue. One that cannot be read is let go of, to be fetched anew.
    private static func read(_ file: DiscoverClient.File, in files: DiscoverFiles) async -> Discover.Catalog? {
        guard let text = await files.kept(file) else { return nil }
        guard let catalog = Discover.Catalog(text: text) else {
            await files.forget(file)
            return nil
        }
        return catalog
    }
}
