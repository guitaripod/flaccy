import Foundation
import QuartzCore

/// What has just been laid on the tape.
struct ResonanceLaid: Sendable {
    /// The blows in it, whose columns are the song's, and by how much the tape's are more.
    var blows: [ResonanceBlow] = []
    var shift = 0
    /// The tape's column from which on it counts, in place of what was there.
    var from: Int
    var isSilence = false
}

/// Keeps the tape written ahead of the moment on screen. The drawing thread asks once a frame and never waits for a file:
/// silence it writes at once, and sound is read and worked out elsewhere and laid down when it is ready.
final class ResonanceScribe: @unchecked Sendable {
    private struct Job {
        let song: ResonanceSong
        let first: Int
        let columns: Int
        let at: Int
        let start: ResonancePlan.Start
        let edition: Int
    }

    private let tape: ResonanceTape
    private let reader = ResonanceReader()
    private let lock = NSLock()
    /// Guarded by `lock`, as is every word on the tape: sound that was asked for before the song jumped is thrown away.
    private var edition = 0
    private let jobs: AsyncStream<Job>.Continuation
    private let work: Task<Void, Never>
    private let heard: @Sendable (ResonanceLaid) -> Void

    /// Waves that start in the middle of a song swell up over so many columns.
    private static let swell = 22

    /// - Parameter heard: told of everything that is laid down.
    init(tape: ResonanceTape, heard: @escaping @Sendable (ResonanceLaid) -> Void) {
        self.tape = tape
        self.heard = heard
        let (stream, jobs) = AsyncStream.makeStream(of: Job.self)
        self.jobs = jobs
        let box = Box()
        work = Task.detached(priority: .userInitiated) {
            for await job in stream { await box.scribe?.write(job) }
        }
        box.scribe = self
    }

    deinit {
        jobs.finish()
        work.cancel()
    }

    /// Lets the worker reach its scribe without keeping it. Safe: it is filled in once, before the first job is handed
    /// over, and reading a weak reference is safe from any thread.
    private final class Box: @unchecked Sendable {
        weak var scribe: ResonanceScribe?
    }

    /// Carries out what the plan asks for. Called from the drawing thread.
    func follow(_ orders: [ResonancePlan.Order]) {
        for order in orders {
            switch order {
            case .silence(let from, let until):
                lock.withLock {
                    edition += 1
                    tape.silence(from: from, columns: until - from)
                }
                heard(ResonanceLaid(from: from, isSilence: true))
            case .sound(let song, let first, let columns, let at, let start):
                let edition = lock.withLock {
                    if start != .along { self.edition += 1 }
                    return self.edition
                }
                jobs.yield(Job(song: song, first: first, columns: columns, at: at, start: start, edition: edition))
            }
        }
    }

    /// Lets go of the song's file.
    func rest() {
        Task { [reader] in await reader.close() }
    }

    private func write(_ job: Job) async {
        guard isWanted(job) else { return }
        var stretch = await reader.stretch(of: job.song, first: job.first, columns: job.columns)
        let isSwelling = job.start == .swelling
        let skipped = isSwelling ? max(Self.column(at: CACurrentMediaTime()) + ResonancePlan.lead - job.at, 0) : 0
        if isSwelling { stretch = stretch.swelling(from: skipped, over: Self.swell) }
        let isLaid = lock.withLock {
            guard job.edition == edition else { return false }
            tape.write(stretch, at: job.at, skipping: skipped)
            return true
        }
        guard isLaid else { return }
        heard(ResonanceLaid(blows: stretch.blows, shift: job.at - job.first, from: job.at + skipped))
    }

    private func isWanted(_ job: Job) -> Bool {
        lock.withLock { job.edition == edition }
    }

    /// The tape's column a moment on the display's clock falls in.
    static func column(at moment: Double) -> Int {
        Int((moment * Double(ResonanceStretch.columnsPerSecond)).rounded(.down))
    }
}
