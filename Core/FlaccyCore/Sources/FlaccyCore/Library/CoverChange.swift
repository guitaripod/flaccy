/// The releases whose covers were found or changed, as told to the screens that show them.
///
/// A cover is found under the title a song carries, chosen under the album's and shown under either, and a disc or an edition
/// has a title of its own, so titles are compared as the release they name.
public struct CoverChange: Sendable, Equatable {

    /// Any cover may have changed.
    public static let anywhere = CoverChange(releases: nil)

    private let releases: Set<String>?

    private init(releases: Set<String>?) {
        self.releases = releases
    }

    public init(titles: [String]) {
        self.init(releases: Set(titles.map(Self.release)))
    }

    /// Whether what is shown under `title` may have another cover now.
    public func concerns(_ title: String) -> Bool {
        includes(release: Self.release(title))
    }

    /// The same for a release that is already known by the name `release(_:)` gives it.
    public func includes(release: String) -> Bool {
        releases?.contains(release) ?? true
    }

    /// The release `title` names, whichever disc or edition of it.
    public static func release(_ title: String) -> String {
        LibraryHygiene.consolidationBaseTitle(LibraryHygiene.releaseTitle(title))
    }
}
