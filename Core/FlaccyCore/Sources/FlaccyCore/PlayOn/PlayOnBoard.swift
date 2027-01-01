import Foundation

extension PlayOn {

    /// What pressing one of the places on a Play On list does.
    public enum Lead: String, Sendable, Hashable {
        /// There is music in hand, and it moves to the place.
        case send
        /// There is none, so the place is controlled and what the person picks next starts there.
        case start
    }

    /// The two halves of a Play On list, so that sending music away and working music that plays elsewhere are never the same
    /// press. Mirrors `play_on::Board`.
    public struct Board: Sendable, Hashable {
        public var lead: Lead
        /// Where the music can go, nil for this device, which comes first while it controls another.
        public var places: [String?]
        /// The other devices with music of their own, to control or to bring here.
        public var elsewhere: [String]

        /// `devices` are the person's others in the order a list shows them, `own` is what this device does itself, and
        /// `target` is the device it controls. A device that has music is no place to start from when there is none in hand:
        /// it stands in `elsewhere` alone.
        public init(devices: [Device], own: State, target: String?) {
            let driven = target.map { target in devices.first { $0.id == target }?.state ?? .offline } ?? own
            let lead: Lead = driven.hasMusic ? .send : .start
            let others = devices.filter { $0.state != .offline && $0.id != target }
            self.lead = lead
            places = (target == nil ? [] : [nil]) + others.filter { lead == .send || !$0.state.hasMusic }.map(\.id)
            elsewhere = others.filter(\.state.hasMusic).map(\.id)
        }
    }
}

extension PlayOn.State {

    /// Whether a device in this state has a song to move, to control or to bring over.
    public var hasMusic: Bool { self == .playing || self == .paused }
}
