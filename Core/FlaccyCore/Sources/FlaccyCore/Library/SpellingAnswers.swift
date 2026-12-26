import Synchronization

/// The answers of a pure function of one spelling, kept up to a bound.
///
/// The same credit or title is asked about once per song and once per play (a library of twelve thousand songs and a
/// history of a hundred and sixty thousand plays name a few thousand artists) and each answer is a fold or a dozen
/// searches, which was most of the CPU an iPad spent settling album credits and building Recap at launch. An answer never
/// changes for a spelling, so it is kept.
final class SpellingAnswers<Answer: Sendable>: Sendable {

    private static var limit: Int { 50_000 }

    private let work: @Sendable (String) -> Answer
    private let known = Mutex<[String: Answer]>([:])

    init(_ work: @escaping @Sendable (String) -> Answer) {
        self.work = work
    }

    func callAsFunction(_ spelling: String) -> Answer {
        if let answer = known.withLock({ $0[spelling] }) { return answer }
        let answer = work(spelling)
        known.withLock { known in
            if known.count >= Self.limit { known.removeAll(keepingCapacity: true) }
            known[spelling] = answer
        }
        return answer
    }
}
