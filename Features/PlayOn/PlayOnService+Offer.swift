import FlaccyCore
import FlaccyEngine
import Foundation

/// What the card over the mini player shows of the music another device plays, on iPhone, iPad and Mac.
struct PlayOnOfferCard: Equatable {
    let device: String
    let deviceName: String
    let symbol: String
    let title: String
    let artist: String
    let album: String
    let isMovingHere: Bool
}

extension PlayOnService {

    /// The device whose music this one offers to take over while it is quiet itself; while that music is on its way here, the
    /// device it comes from, so what the person pressed can show it coming.
    var offer: String? {
        if let move { return move.to == selfID && target == nil ? move.from : nil }
        guard isAvailable else { return nil }
        return offers.device(among: otherDevices, own: localState, controls: target != nil)
    }

    var offerCard: PlayOnOfferCard? {
        guard let offer, let song = roster[offer]?.song else { return nil }
        let track = shelf.track(for: song)
        return PlayOnOfferCard(
            device: offer, deviceName: name(of: offer), symbol: PlayOnCopy.symbol(for: kind(of: offer)), title: track.title,
            artist: track.artist, album: track.albumTitle, isMovingHere: move != nil
        )
    }

    /// The person put the offer away; it stays away until that device's music stops.
    func declineOffer() {
        guard move == nil, let offer else { return }
        offers.decline(offer)
        AudioPlayer.local.playFeedback(.light)
        announce()
    }
}
