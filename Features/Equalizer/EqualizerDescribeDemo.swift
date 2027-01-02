#if DEBUG && (targetEnvironment(simulator) || os(macOS))
import FlaccyCore
import Foundation
import MidgarCore

/// What flaccy-api answers in the demo (`--seed-screenshots`), so that Describe the Sound can be filmed and photographed
/// without asking a model that costs money. Every curve is one the live Worker gave for its sentence on 2027-01-02, and it
/// takes the same way through the app as a fresh one.
///
/// A sentence nobody recorded is declined, as the Worker declines one about nothing it can shape, and never answered with
/// another sentence's curve. `FLACCY_AI_LIVE=1`, the drill (`--exercise-describe-sound`) and the Mac's capture of a given
/// sentence (`--describe-sound`) ask the Worker itself.
nonisolated enum EqualizerDescribeDemo {

    private static let thinking = Duration.milliseconds(1_600)
    private static let closeEnough = 0.6

    static var isActive: Bool {
        ScreenshotSeeder.isActive
            && ProcessInfo.processInfo.environment["FLACCY_AI_LIVE"] != "1"
            && !CommandLine.arguments.contains { ["--exercise-describe-sound", "--describe-sound"].contains($0) }
    }

    static func reply(to asked: EqualizerDescriptionRequest) async throws -> FlaccyAPIClient.ProxyReply {
        try await Task.sleep(for: MidgarFilmPace.stretched(thinking))
        guard asked.language == "English", let recorded = recorded(for: asked) else {
            MidgarLog.notice("Equalizer demo has no recorded curve for this sentence", category: .content)
            return .init(status: 422, body: Data(#"{"error":"request_declined"}"#.utf8), retryAfter: nil)
        }
        return .init(status: 200, body: try JSONEncoder().encode(["curve": recorded.curve]), retryAfter: nil)
    }

    /// The recorded sentence closest to what was typed. One that changes a curve answers only while that curve is in force.
    static func recorded(for asked: EqualizerDescriptionRequest) -> Recorded? {
        let words = words(of: asked.request)
        let standing = corners(asked.bands.map { ($0.type, $0.frequency) })
        let fitting = all.filter { one in
            guard let before = one.after else { return true }
            return all.first { $0.sentence == before }.map { corners($0.curve.bands.map { ($0.type, $0.frequency) }) } == standing
        }
        let closest = fitting.map { (one: $0, near: nearness(words, self.words(of: $0.sentence))) }.max { $0.near < $1.near }
        return closest.flatMap { $0.near >= closeEnough ? $0.one : nil }
    }

    private static func corners(_ bands: [(type: String, frequency: Double)]) -> Set<String> {
        Set(bands.map { "\($0.type) \(Int($0.frequency.rounded()))" })
    }

    private static func words(of sentence: String) -> Set<String> {
        Set(sentence.lowercased().split { !$0.isLetter }.map(String.init))
    }

    /// The share of all the words in two sentences that both have.
    private static func nearness(_ one: Set<String>, _ other: Set<String>) -> Double {
        let together = one.union(other).count
        return together == 0 ? 0 : Double(one.intersection(other).count) / Double(together)
    }

    struct Recorded: Sendable {
        let sentence: String
        /// The sentence whose curve this one changes, or nil for one that stands by itself.
        let after: String?
        let curve: Curve

        init(_ sentence: String, after: String? = nil, curve: Curve) {
            self.sentence = sentence
            self.after = after
            self.curve = curve
        }
    }

    struct Curve: Encodable, Sendable {
        struct Band: Encodable, Sendable {
            let type: String
            let frequency: Double
            let gain: Double
            let q: Double
            let reason: String
        }

        let name: String
        let bands: [Band]
        let note: String
    }

    static let all: [Recorded] = [
        Recorded(
            "Warmer, with softer cymbals",
            curve: Curve(
                name: "Warm and soft",
                bands: [
                    .init(type: "lowShelf", frequency: 100, gain: 3, q: 0.71, reason: "Adds weight and warmth under the vocals and instruments."),
                    .init(type: "highShelf", frequency: 7000, gain: -4, q: 0.71, reason: "Softens the shimmer of cymbals so they sit further back."),
                ],
                note: "")),
        Recorded(
            "More punch in the drums",
            curve: Curve(
                name: "Punchy drums",
                bands: [
                    .init(type: "lowShelf", frequency: 80, gain: 3, q: 0.71, reason: "Adds weight under the kick drum so each hit feels fuller."),
                    .init(type: "bell", frequency: 3500, gain: 2.5, q: 1.2, reason: "Brings out the attack of the snare and stick clicks so the hits cut through."),
                ],
                note: "")),
        Recorded(
            "Clearer voices",
            curve: Curve(
                name: "Clearer voices",
                bands: [
                    .init(type: "lowShelf", frequency: 120, gain: -2, q: 0.71, reason: "Trims a little muddy low-end so the voices stand out more clearly."),
                    .init(type: "bell", frequency: 2500, gain: 3, q: 1, reason: "Lifts the presence range where speech consonants and vocal clarity live."),
                    .init(type: "highShelf", frequency: 8000, gain: -1.5, q: 0.71, reason: "Softens the top edge so the vocals sound smoother and less sibilant."),
                ],
                note: "")),
        Recorded(
            "Easy on the ears, late at night",
            curve: Curve(
                name: "Soft late-night listening",
                bands: [
                    .init(type: "lowShelf", frequency: 90, gain: 2, q: 0.71, reason: "Adds a little warmth and body to the bass so the sound feels full without being loud."),
                    .init(type: "bell", frequency: 3500, gain: -2, q: 1, reason: "Softens the sharp edge in vocals and guitars that can tire the ears over time."),
                    .init(type: "highShelf", frequency: 8000, gain: -3, q: 0.71, reason: "Dims the brightest cymbals and hiss so the top end stays gentle and relaxed."),
                ],
                note: "")),
        Recorded(
            "Less boom in the bass",
            curve: Curve(
                name: "Less bass boom",
                bands: [
                    .init(type: "bell", frequency: 120, gain: -4, q: 1, reason: "Eases the heavy booming under the kick drum and bass so the low end sits back and feels cleaner."),
                ],
                note: "")),
        Recorded(
            "Make it sound like an old radio",
            curve: Curve(
                name: "Old radio",
                bands: [
                    .init(type: "highPass", frequency: 350, gain: 0, q: 0.71, reason: "Removes the deep bass so the sound thins out like an old set."),
                    .init(type: "lowPass", frequency: 3400, gain: 0, q: 0.71, reason: "Dulls the top end so cymbals and air fade, as on an old radio."),
                    .init(type: "bell", frequency: 1500, gain: 3, q: 1, reason: "Pushes the middle forward so voices sound close and slightly boxy."),
                ],
                note: "")),
        Recorded(
            "Much more bass",
            curve: Curve(
                name: "Deep bass boost",
                bands: [
                    .init(type: "lowShelf", frequency: 70, gain: 7, q: 0.71, reason: "Adds weight and rumble under the kick drum and bass notes, which is what headphones handle well."),
                ],
                note: "")),
        Recorded(
            "A little less bass, keep the rest", after: "Much more bass",
            curve: Curve(
                name: "Softer bass",
                bands: [
                    .init(type: "lowShelf", frequency: 70, gain: 4, q: 0.71, reason: "Eases the bass so the kick drum and low notes sit closer to the voices without losing body."),
                ],
                note: "")),
        Recorded(
            "Now bring the bass back", after: "Make it sound like an old radio",
            curve: Curve(
                name: "Bass back, rest kept",
                bands: [
                    .init(type: "lowShelf", frequency: 90, gain: 4, q: 0.71, reason: "Brings the kick drum and the weight of the bass back under the music."),
                    .init(type: "bell", frequency: 1500, gain: 3, q: 1, reason: "Keeps the voices and instruments forward, as before."),
                    .init(type: "lowPass", frequency: 3400, gain: 0, q: 0.71, reason: "Keeps the top soft and smooth, as before."),
                ],
                note: "")),
    ]
}
#endif
