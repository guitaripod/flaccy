import Foundation

/// Which piece of launch chrome, if any, a client should be showing. Clients may
/// only render what the router asks for; there is deliberately no
/// `showsFullScreen` / `showsBanner` pair left to re-derive it from.
public enum LibrarySurface: Int, Sendable, Equatable, Codable {
    case none, ambient, debut
}

public struct LibrarySurfaceRouter: Sendable, Equatable {

    /// How long a background job must be visibly working before it earns an
    /// ambient line, so a relaunch that finds nothing due never flashes one.
    public static let ambientGrace: TimeInterval = 0.25

    private var debutLatched = false

    public init() {}

    public mutating func route(
        load: LibraryLoadProgress,
        job: EnrichmentJobProgress,
        debutCompleted: Bool,
        hasLibrary: Bool,
        elapsed: TimeInterval
    ) -> LibrarySurface {
        if !debutCompleted && !hasLibrary && (load.phase.blocksLibrary || debutLatched) {
            debutLatched = true
            return .debut
        }
        if debutLatched && !debutCompleted && !hasLibrary { return .debut }
        if load.isActive && hasLibrary { return .ambient }
        if job.activity == .running || job.activity.isPaused {
            guard job.completedThisRun >= 1, elapsed >= Self.ambientGrace else { return .none }
            return .ambient
        }
        return .none
    }

    /// True from the moment the debut goes up until it is released, so also
    /// after it has stepped aside for a library that can be browsed: from there
    /// it is no wall, only something the reader may open. The director is moved
    /// on for as long as this holds, whichever surface is showing. Moved on only
    /// under `.debut`, the show never reaches its end and holds back whatever
    /// waits for it.
    public var debutIsPending: Bool { debutLatched }

    /// Called once the show is over, and when a build produced no albums. Only
    /// a client that calls the debut completed keeps it away for good: after a
    /// build with nothing to show, the next one of a still empty library raises
    /// it again.
    public mutating func releaseDebut() { debutLatched = false }
}
