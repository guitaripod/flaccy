import FlaccyCore
import Foundation

/// The lists on an album's page as lines of a name and what goes with it, the same on the iPhone, the iPad and the Mac.
enum DiscoverAlbumLines {

    struct Line: Hashable {
        let name: String
        let value: String
        /// The artist whose page a press opens, `nil` for a line that is only read.
        var artist: String?
        /// Whether the line names the ones under it.
        var isGroup = false
    }

    /// Who made the album: the musicians, the guests and the people behind the desk, each group under its name when there
    /// is more than one.
    static func people(_ model: DiscoverAlbumModel) -> [Line] {
        let people = model.details?.people ?? []
        let groups = Discover.Credit.Part.allCases.map { part in (part, people.filter { $0.part == part }) }.filter { !$0.1.isEmpty }
        return groups.flatMap { part, people in
            (groups.count > 1 ? [Line(name: DiscoverCopy.part(part), value: "", isGroup: true)] : [])
                + people.map { Line(name: $0.name, value: $0.did, artist: $0.name) }
        }
    }

    /// Where it charted and what it was certified, country by country, the person's own first.
    static func world(_ model: DiscoverAlbumModel) -> [Line] {
        guard let details = model.details else { return [] }
        let own = Locale.current.region?.identifier ?? ""
        let peaks = Dictionary(details.charts.map { ($0.country, $0.place) }, uniquingKeysWith: min)
        let awards = Dictionary(details.certifications.map { ($0.country, DiscoverCopy.award($0)) }, uniquingKeysWith: { first, _ in first })
        let countries = Set(peaks.keys).union(awards.keys).sorted { one, other in
            let (first, second) = (peaks[one] ?? .max, peaks[other] ?? .max)
            return (one == own ? 0 : 1, first, one) < (other == own ? 0 : 1, second, other)
        }
        return countries.map { country in
            let said = [peaks[country].map { String(localized: "No. \($0)") }, awards[country]].compactMap(\.self)
            let flag = DiscoverCopy.flag(country)
            return Line(name: (flag.isEmpty ? "" : "\(flag) ") + DiscoverCopy.name(ofCountry: country), value: said.joined(separator: " \u{00B7} "))
        }
    }

    static func honours(_ model: DiscoverAlbumModel) -> [Line] {
        (model.details?.honours ?? []).map { Line(name: $0.by, value: DiscoverCopy.line(of: $0)) }
    }

    static func details(_ model: DiscoverAlbumModel) -> [Line] {
        guard let details = model.details else { return [] }
        return DiscoverCopy.facts(of: model.album, details, in: model.world).map { Line(name: $0.name, value: $0.value) }
    }
}
