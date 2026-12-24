import FlaccyCore
import FlaccyEngine
import Foundation
import MidgarCore

/// Opens the library ahead of everything that uses it, so that a launch it cannot be opened in says why instead of ending
/// the app, as on a device without space for what an update adds.
@MainActor
final class LibraryGate {

    static let shared = LibraryGate()

    private(set) var isOpen = false

    /// What the last try met, nil before the first one and once the library is open.
    private(set) var obstacle: LibraryObstacle?

    private let openLibrary: () throws -> Void
    private var waiting: [() -> Void] = []

    init(openLibrary: @escaping () throws -> Void = { try DatabaseManager.openLibrary() }) {
        self.openLibrary = openLibrary
    }

    /// Opens the library unless it is open, and then runs what has waited for it. False while it stays closed.
    @discardableResult
    func open() -> Bool {
        guard !isOpen else { return true }
        do {
            #if DEBUG
            if let posed = Self.posedObstacle { throw posed }
            #endif
            try openLibrary()
        } catch {
            keep(error)
            return false
        }
        isOpen = true
        obstacle = nil
        let started = waiting
        waiting = []
        started.forEach { $0() }
        return true
    }

    /// Keeps why the library stays closed. It is counted once for each reason, since a closed launch tries again for its
    /// window and on every way back to Flaccy.
    private func keep(_ error: any Error) {
        let isHeldBack = DatabaseManager.isLibraryHeldBack
        let met = LibraryObstacle(error, isHeldBack: isHeldBack, freeSpace: Self.freeSpace)
        guard met != obstacle else { return }
        obstacle = met
        MidgarLog.failure(
            .storage, met == .noSpace ? .full : isHeldBack ? .denied : .unknown,
            "The library cannot be opened and was left as it was: \(error)", category: .database
        )
    }

    /// Runs `start` once the library is open, at once when it is.
    func whenOpen(_ start: @escaping () -> Void) {
        if isOpen { start() } else { waiting.append(start) }
    }

    private static var freeSpace: Int64? {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        let values = try? folder?.resourceValues(forKeys: [.volumeAvailableCapacityKey])
        return values?.volumeAvailableCapacity.map(Int64.init)
    }

    #if DEBUG
    /// `FLACCY_ROUTE=library-full` or `library-closed` keeps the library closed for a look at what the person is told, until
    /// `stopPosing()`, which Try Again calls.
    private static var posedObstacle: (any Error)? = switch ProcessInfo.processInfo.environment["FLACCY_ROUTE"] {
    case "library-full": CocoaError(.fileWriteOutOfSpace)
    case "library-closed": CocoaError(.fileReadNoPermission)
    default: nil
    }

    static func stopPosing() {
        posedObstacle = nil
    }
    #endif

    /// Another try, for the person who has made room or restarted the device.
    func tryAgain() -> Bool {
        #if DEBUG
        Self.stopPosing()
        #endif
        return open()
    }
}

/// What the person reads while the library cannot be opened.
enum ClosedLibraryCopy {

    static var title: String { String(localized: "Can\u{2019}t Open Your Library") }

    static func message(_ obstacle: LibraryObstacle?) -> String {
        switch obstacle {
        case .noSpace:
            String(localized: "This device has no free space left, and Flaccy needs a little to open your library. Free some, then try again. Your music, playlists and plays are still here.")
        case .other(let reason):
            String(localized: "Something keeps Flaccy from opening your library (\(reason)). Try again, and restart this device if that doesn\u{2019}t help. Your music, playlists and plays are still here.")
        case nil:
            ""
        }
    }

    /// The first words of a bug report about it, which the person can change.
    static func report(_ obstacle: LibraryObstacle?) -> String {
        "\(title): \(reason(obstacle))"
    }

    private static func reason(_ obstacle: LibraryObstacle?) -> String {
        if case .other(let reason) = obstacle { return reason }
        return message(obstacle)
    }
}
