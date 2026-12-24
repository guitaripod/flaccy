import Foundation

extension PlayOn {

    /// Which device's music this one offers to take over while it is quiet itself, and the offers the person put away.
    /// Mirrors `play_on::Offer`.
    public struct Offer: Sendable, Hashable {

        private var declined: Set<String> = []

        public init() {}

        /// The person put the offer of `device` away; it stays away until that device stops playing.
        public mutating func decline(_ device: String) {
            declined.insert(device)
        }

        /// Forgets the offers put away for devices that have stopped playing since. A device missing from `devices` keeps its
        /// place, so a connection that drops and comes back does not bring an offer back with it.
        public mutating func settle(_ devices: [Device]) {
            for device in devices where device.state != .playing { declined.remove(device.id) }
        }

        /// The device to offer: the first that plays and was not put away, while this device plays nothing itself and controls
        /// no other. `devices` come in the order a list shows them.
        public func device(among devices: [Device], own: State, controls: Bool) -> String? {
            guard own != .playing, !controls else { return nil }
            return devices.first { $0.state == .playing && !declined.contains($0.id) }?.id
        }
    }
}
