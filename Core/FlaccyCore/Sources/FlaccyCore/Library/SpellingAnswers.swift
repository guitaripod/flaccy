import Synchronization

/// The answers of a pure function of one spelling, kept up to a bound.
///
/// The same credit or title is asked about once per song and once per play (a library of twelve thousand songs and a
/// history of a hundred and sixty thousand plays name a few thousand artists) and each answer is a fold or a dozen
/// searches, which was most of the CPU an iPad spent settling album credits and building Recap at launch. An answer never
/// changes for a spelling, so it is kept.
final class SpellingAnswers: Sendable {

    private static let limit = 50_000

    private let work: @Sendable (String) -> String
    private let known = Mutex<[String: String]>([:])

    init(_ work: @escaping @Sendable (String) -> String) {
        self.work = work
    }

    func callAsFunction(_ spelling: String) -> String {
        if let answer = known.withLock({ $0[spelling] }) { return answer }
        let answer = work(spelling)
        known.withLock { known in
            if known.count >= Self.limit { known.removeAll(keepingCapacity: true) }
            known[spelling] = answer
        }
        return answer
    }
}
