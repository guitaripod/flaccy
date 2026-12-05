import Foundation

/// The words for Sound Check on the iPhone, iPad and Mac.
enum SoundCheckCopy {

    static var title: String { String(localized: "Sound Check") }

    static var hint: String { String(localized: "Plays every song at the same loudness") }

    /// What the switch's row says under its name: what it does while off, how
    /// far the measuring got while on.
    static func detail(isOn: Bool, measured: Int, total: Int, waitsForPower: Bool) -> String {
        guard isOn else { return hint }
        guard measured < total else { return String(localized: "Every song measured") }
        let progress = String(localized: "\(measured.formatted()) of \(total.formatted()) songs measured")
        return waitsForPower ? String(localized: "\(progress) · the rest while charging") : progress
    }
}
