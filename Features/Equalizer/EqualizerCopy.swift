import FlaccyCore
import Foundation

/// Every word the equalizer says, written once for the iPhone and the Mac.
/// Preset names are looked up by their core key so the table of numbers in
/// FlaccyCore stays free of localization.
enum EqualizerCopy {

    static var title: String { String(localized: "Equalizer") }

    @MainActor
    static var settingsSummary: String {
        let engine = EqualizerEngine.shared
        guard let running = engine.runningProfile else { return String(localized: "Off") }
        return name(of: running)
    }
    static var customProfileName: String { String(localized: "Custom") }

    static func name(of profile: EqualizerProfile) -> String {
        guard let key = EqualizerPresets.key(forID: profile.id) else { return profile.name }
        return presetName(forKey: key)
    }

    static func presetName(forKey key: String) -> String {
        switch key {
        case "flat": return String(localized: "Flat")
        case "bassBoost": return String(localized: "Bass Boost")
        case "bassReducer": return String(localized: "Bass Reducer")
        case "trebleBoost": return String(localized: "Treble Boost")
        case "trebleReducer": return String(localized: "Treble Reducer")
        case "vocal": return String(localized: "Vocal")
        case "spokenWord": return String(localized: "Spoken Word")
        case "soften": return String(localized: "Soften")
        case "loudness": return String(localized: "Loudness")
        case "acoustic": return String(localized: "Acoustic")
        case "classical": return String(localized: "Classical")
        case "rock": return String(localized: "Rock")
        case "electronic": return String(localized: "Electronic")
        case "hipHop": return String(localized: "Hip-Hop")
        case "jazz": return String(localized: "Jazz")
        case "pop": return String(localized: "Pop")
        default: return key
        }
    }

    static func presetSubtitle(forKey key: String) -> String {
        switch key {
        case "flat": return String(localized: "No processing, bit-perfect")
        case "bassBoost": return String(localized: "A fuller low end")
        case "bassReducer": return String(localized: "Tighter, less boom")
        case "trebleBoost": return String(localized: "More air and sparkle")
        case "trebleReducer": return String(localized: "Less sizzle on bright records")
        case "vocal": return String(localized: "Voices step forward")
        case "spokenWord": return String(localized: "Podcasts and audiobooks")
        case "soften": return String(localized: "Tames harsh highs")
        case "loudness": return String(localized: "Fuller sound at low volume")
        case "acoustic": return String(localized: "Natural strings and room")
        case "classical": return String(localized: "Open and airy")
        case "rock": return String(localized: "Punch and bite")
        case "electronic": return String(localized: "Deep lows, bright top")
        case "hipHop": return String(localized: "Heavy low end, clear vocals")
        case "jazz": return String(localized: "Warm and smooth")
        case "pop": return String(localized: "Present midrange")
        default: return ""
        }
    }

    static func typeName(_ type: EqualizerFilterType) -> String {
        switch type {
        case .bell: return String(localized: "Bell")
        case .lowShelf: return String(localized: "Low shelf")
        case .highShelf: return String(localized: "High shelf")
        case .highPass: return String(localized: "High-pass")
        case .lowPass: return String(localized: "Low-pass")
        }
    }

    enum Status: Equatable {
        case off
        case flat
        case processing
        case comparing
    }

    static func status(_ status: Status) -> String {
        switch status {
        case .off: return String(localized: "Off · bit-perfect").dotsKept
        case .flat: return String(localized: "Flat · bit-perfect").dotsKept
        case .processing: return String(localized: "Processing · 32-bit float").dotsKept
        case .comparing: return String(localized: "Hearing original · level-matched").dotsKept
        }
    }

    static func decibels(_ value: Double) -> String {
        let rounded = (value * 10).rounded() / 10
        let digits = abs(rounded).formatted(.number.precision(.fractionLength(1)))
        if rounded == 0 { return digits }
        return (rounded > 0 ? "+" : "\u{2212}") + digits
    }

    /// A level on the plot's scale, such as "+12", "0" or "−6".
    static func wholeDecibels(_ value: Double) -> String {
        let digits = Int(abs(value).rounded()).formatted()
        return value == 0 ? digits : (value > 0 ? "+" : "\u{2212}") + digits
    }

    /// A level with the unit the reader's language writes: "+3.5 dB", in Russian "+3,5 дБ".
    static func level(_ value: Double) -> String {
        String(localized: "\(decibels(value)) dB")
    }

    /// An end of the plot's scale with its unit, such as "+12 dB".
    static func wholeLevel(_ value: Double) -> String {
        String(localized: "\(wholeDecibels(value)) dB")
    }

    static func hertz(_ value: Double) -> String {
        if value >= 1000 {
            let kilo = value / 1000
            return String(localized: "\(kilohertz(kilo)) kHz")
        }
        return String(localized: "\(Int(value.rounded())) Hz")
    }

    static func shortHertz(_ value: Double) -> String {
        if value >= 1000 {
            let kilo = value / 1000
            return kilohertz(kilo) + "k"
        }
        return Int(value.rounded()).formatted(.number.grouping(.never))
    }

    static func q(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(2)).grouping(.never))
    }

    /// Kilohertz as a whole number from 10 kHz up or when it is one, otherwise with one decimal in
    /// the reader's own notation ("2.5" in English, "2,5" in German).
    private static func kilohertz(_ kilo: Double) -> String {
        if kilo >= 10 || abs(kilo - kilo.rounded()) < 0.05 { return Int(kilo.rounded()).formatted(.number.grouping(.never)) }
        return kilo.formatted(.number.precision(.fractionLength(1)))
    }

    /// A profile's name without the "(Simple)" or "(Advanced)" a conversion
    /// added, however many times it was converted, so a copy of a copy keeps one suffix.
    static func baseName(of name: String) -> String {
        let suffixes = Set([
            convertedName(base: "", to: .parametric),
            convertedName(base: "", to: .graphic),
            " (Advanced)",
            " (Simple)",
        ])
        var base = name.trimmingCharacters(in: .whitespaces)
        while let suffix = suffixes.first(where: { base.hasSuffix($0) }) {
            let rest = String(base.dropLast(suffix.count)).trimmingCharacters(in: .whitespaces)
            guard !rest.isEmpty else { break }
            base = rest
        }
        return base
    }

    static func convertedName(base: String, to kind: EqualizerKind) -> String {
        switch kind {
        case .parametric: return String(localized: "\(base) (Advanced)")
        case .graphic: return String(localized: "\(base) (Simple)")
        }
    }

    static func outputChanged(name: String, profile: String) -> String {
        String(localized: "\(name) · \(profile)").dotsKept
    }
}
