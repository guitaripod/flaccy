import FlaccyEngine
import Foundation
import MidgarStage
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// How Flaccy's paywall hero looks on the stage every Midgar app shares (`MidgarHeroView`), on iPhone, iPad and
/// the Mac: the listener's most played covers as a hand of cards, sharp, with the front cover's own colours
/// pouring out from behind it. A library with no art yet gets Flaccy's waveform in the paywall's palette.
enum PaywallHeroStage {

    /// The colours of a paywall that has no cover to take them from.
    static let paletteSeed = "flaccy-lifetime"

    static func look(palette: ArtworkPalette, followsCovers: Bool) -> MidgarHeroLook {
        MidgarHeroLook(
            atmosphere: .glow,
            palette: palette.simdColors.prefix(4).map { MidgarHeroColor(red: Double($0.x), green: Double($0.y), blue: Double($0.z)) },
            motes: .dust,
            moteCount: 36,
            arrangement: .fan,
            lightFollowsCards: followsCovers,
            cardHeight: 0.76
        )
    }

    /// The sidebar's Flaccy Pro stage: the paywall's light over the listener's own covers, taking each front cover's
    /// colours as the hand moves on.
    static var sidebarLook: MidgarHeroLook {
        look(palette: ArtworkPaletteExtractor.fallbackPalette(seed: paletteSeed), followsCovers: true)
    }

    /// The light at the floor of an owner's sidebar: the song that plays as Share Lyrics' bars, live, in the colours
    /// of its cover raised to full brightness, with dust rising through them. Without a cover, the paywall's palette.
    /// On light glass the cover's own deeper colours, which read there.
    static func floorLook(cover: [MidgarHeroColor]? = nil) -> MidgarHeroLook {
        var floor = sidebarLook
        let colours = cover.flatMap { $0.isEmpty ? nil : $0 } ?? floor.palette
        floor.atmosphere = .spectrum
        floor.palette = colours.map(lit)
        floor.paletteOnLight = colours
        floor.lightFollowsCards = false
        floor.moteCount = floorDust
        return floor
    }

    /// A cover's palette as the hero's colours.
    static func colours(of palette: ArtworkPalette) -> [MidgarHeroColor] {
        palette.simdColors.prefix(4).map { MidgarHeroColor(red: Double($0.x), green: Double($0.y), blue: Double($0.z)) }
    }

    /// `color` at full brightness with its hue kept, a fifth of the way to white.
    static func lit(_ color: MidgarHeroColor) -> MidgarHeroColor {
        let peak = max(color.red, color.green, color.blue, 0.001)
        let raise = { (part: Double) in min(part / peak, 1) * (1 - litLift) + litLift }
        return MidgarHeroColor(red: raise(color.red), green: raise(color.green), blue: raise(color.blue))
    }

    static func cards(from hand: [PaywallCover.Art]) -> [MidgarHeroCard] {
        hand.map { MidgarHeroCard(id: $0.key, image: $0.image, corner: coverCorner) }
    }

    /// The card for a library with no art: the waveform alone, cut out, lit by the palette.
    static var waveform: [MidgarHeroCard] {
        MidgarHeroCard.symbol("waveform", color: .white, weight: .semibold).map { [$0] } ?? []
    }

    /// The hero's height in a sheet `sheetHeight` tall. A short sheet, such as an iPad's form sheet on its side,
    /// gets a smaller hero so the plans start higher.
    static func height(inSheet sheetHeight: CGFloat) -> CGFloat {
        min(244, max(176, sheetHeight * 0.3)).rounded()
    }

    /// A cover's corner radius as a share of its side.
    private static let coverCorner = 0.075
    private static let floorDust = 120
    private static let litLift = 0.2
}

/// Tells the hero how lively the music is while the paywall is up: it reads the equalizer's meter while a song
/// plays and a tap already measures it. It never attaches a tap of its own, which would put the paywall in the
/// audio path of a song that was bit-perfect; a song nothing measures still moves the light at a steady level.
@MainActor
final class PaywallHeroMeter {
    private let onEnergy: (Double) -> Void
    private var observer: NSObjectProtocol?
    private var timer: Timer?

    private static let interval: TimeInterval = 1.0 / 15
    /// The energy of music whose level nothing measures.
    private static let unmeasured = 0.35

    init(onEnergy: @escaping (Double) -> Void) {
        self.onEnergy = onEnergy
    }

    func start() {
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(
            forName: PlaybackEngine.playbackStateDidChange, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        refresh()
    }

    func stop() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        timer?.invalidate()
        timer = nil
    }

    private func refresh() {
        guard AudioPlayer.shared.isPlaying else {
            timer?.invalidate()
            timer = nil
            onEnergy(0)
            return
        }
        guard timer == nil else { return }
        let timer = Timer(timeInterval: Self.interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.read() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        read()
    }

    private func read() {
        onEnergy(Self.energy(peak: EqualizerEngine.shared.meter()?.peak))
    }

    /// The light's energy for a song at `peak`, or for one nothing measures.
    static func energy(peak: Float?) -> Double {
        guard let peak else { return unmeasured }
        return unmeasured + (1 - unmeasured) * Double(min(max(peak, 0), 1))
    }
}
