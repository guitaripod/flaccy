import FlaccyCore
import FlaccyEngine
import UIKit

/// The player's buttons, in two rows: what moves the music, and what to see and do beside it. The name of the round button under
/// the focus is written below them, since a symbol alone says little from a sofa.
final class TVPlayerControls: UIView {

    var onPanel: ((TVPlayerPanel) -> Void)?

    private let shuffle = TVButton(nil, symbol: "shuffle", style: .round(76)) { AudioPlayer.shared.toggleShuffle() }
    private let previous = TVButton(nil, symbol: "backward.fill", style: .round(84)) { AudioPlayer.shared.previousTrack() }
    let play = TVButton(nil, symbol: "play.fill", style: .round(104)) { TVPlayPause.press() }
    private let forward = TVButton(nil, symbol: "forward.fill", style: .round(84)) { AudioPlayer.shared.nextTrack() }
    private let again = TVButton(nil, symbol: "repeat", style: .round(76)) { AudioPlayer.shared.cycleRepeatMode() }
    private lazy var love = TVButton(nil, symbol: "heart", style: .round(68)) {
        if let track = AudioPlayer.shared.currentTrack { TVTrackMenu.love(track) }
    }
    private lazy var lyrics = TVButton(nil, symbol: "quote.bubble", style: .round(68)) { [weak self] in self?.onPanel?(.lyrics) }
    private lazy var float = TVButton(nil, symbol: "pip.enter", style: .round(68)) { TVFloatingLyrics.shared.toggle() }
    private lazy var queue = TVButton(nil, symbol: "list.bullet", style: .round(68)) { [weak self] in self?.onPanel?(.queue) }
    private lazy var sleep = TVButton(nil, symbol: "moon.zzz", style: .round(68))
    private lazy var devices = TVButton(nil, symbol: PlayOnCopy.buttonSymbol, style: .round(68)) { [weak self] in self?.onPanel?(.devices) }
    private lazy var volume = TVButton(nil, symbol: "speaker.wave.3.fill", style: .round(68))
    private lazy var more = TVButton(nil, symbol: "ellipsis", style: .round(68))
    private let name = UILabel.tv(font: TVFont.small, color: TVColor.secondInk, alignment: .center)

    private let rows = UIStackView.tv(.vertical, spacing: 26, alignment: .center, [])
    private var nameMiddle: NSLayoutConstraint?
    private lazy var acrossWidth = rows.widthAnchor.constraint(equalTo: widthAnchor)

    /// Whether both rows stand beside each other, the music's buttons first, as wide as the controls are.
    var isInOneRow = false {
        didSet {
            guard isInOneRow != oldValue else { return }
            rows.axis = isInOneRow ? .horizontal : .vertical
            rows.distribution = isInOneRow ? .equalSpacing : .fill
            acrossWidth.isActive = isInOneRow
            putName(under: names.first { $0.0.isFocused }?.0)
        }
    }

    private var transport: [TVButton] { [shuffle, previous, play, forward, again] }
    private var extras: [TVButton] { [love, lyrics, float, queue, devices, volume, sleep, more] }

    override init(frame: CGRect) {
        super.init(frame: frame)
        let first = UIStackView.tv(.horizontal, spacing: 36, alignment: .center, transport)
        first.semanticContentAttribute = .playback
        let second = UIStackView.tv(.horizontal, spacing: 30, alignment: .center, extras)
        rows.addArrangedSubview(first)
        rows.addArrangedSubview(second)
        add(rows, name)
        let wide = rows.leadingAnchor.constraint(equalTo: leadingAnchor)
        wide.priority = .defaultHigh
        NSLayoutConstraint.activate([
            wide,
            rows.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor),
            rows.centerXAnchor.constraint(equalTo: centerXAnchor),
            rows.topAnchor.constraint(equalTo: topAnchor),
            name.topAnchor.constraint(equalTo: rows.bottomAnchor, constant: 18),
            name.bottomAnchor.constraint(equalTo: bottomAnchor),
            name.heightAnchor.constraint(equalToConstant: 32),
            name.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor),
            name.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
        ])
        putName(under: nil)
        for button in [volume, sleep, more] { button.showsMenuAsPrimaryAction = true }
        float.isHidden = !TVFloatingLyrics.isSupported
        refresh()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var preferredFocusEnvironments: [any UIFocusEnvironment] { [play] }

    private var names: [(TVButton, String)] {
        let player = AudioPlayer.shared
        let isLoved = player.currentTrack.map { LovedTracksService.shared.isLoved(track: $0) } ?? false
        return [
            (shuffle, HomeCopy.shuffle), (previous, String(localized: "Previous Track")),
            (play, player.isPlaying ? String(localized: "Pause") : HomeCopy.play), (forward, String(localized: "Next Track")),
            (again, repeatName(player.repeatMode)), (love, isLoved ? String(localized: "Unlove") : String(localized: "Love")),
            (lyrics, String(localized: "Lyrics")), (float, String(localized: "Picture in Picture")), (queue, String(localized: "Up Next")), (devices, PlayOnCopy.title),
            (volume, volumeName), (sleep, sleepName), (more, HomeCopy.more),
        ]
    }

    private func repeatName(_ mode: RepeatMode) -> String {
        switch mode {
        case .off: String(localized: "Repeat")
        case .all: String(localized: "Repeating the queue")
        case .one: String(localized: "Repeating this song")
        }
    }

    private var sleepName: String {
        let player = AudioPlayer.shared
        if player.sleepAtEndOfTrack { return String(localized: "Flaccy stops at the end of this song.") }
        guard let left = player.sleepTimerRemaining else { return String(localized: "Sleep Timer") }
        return String(localized: "Flaccy stops in \(max(Int((left / 60).rounded(.up)), 1)) minutes.")
    }

    /// Whether the song is asked for and has not arrived.
    var isWaiting = false {
        didSet { if isWaiting != oldValue { play.isBusy = isWaiting } }
    }

    func show(panel: TVPlayerPanel?) {
        lyrics.isOn = panel == .lyrics
        queue.isOn = panel == .queue
        devices.isOn = panel == .devices || PlayOnService.shared.target != nil
    }

    func refresh() {
        let player = AudioPlayer.shared
        let track = player.currentTrack
        play.set(nil, symbol: player.isPlaying ? "pause.fill" : "play.fill")
        shuffle.isOn = player.shuffleEnabled
        again.isOn = player.repeatMode != .off
        again.set(nil, symbol: player.repeatMode == .one ? "repeat.1" : "repeat")
        float.isOn = TVFloatingLyrics.shared.isOn
        float.set(nil, symbol: float.isOn ? "pip.exit" : "pip.enter")
        let isLoved = track.map { LovedTracksService.shared.isLoved(track: $0) } ?? false
        love.isOn = isLoved
        love.set(nil, symbol: isLoved ? "heart.fill" : "heart")
        let sleeps = player.sleepTimerRemaining != nil || player.sleepAtEndOfTrack
        sleep.isOn = sleeps
        sleep.set(nil, symbol: sleeps ? "moon.zzz.fill" : "moon.zzz")
        sleep.offer(sleepMenu(isOn: sleeps))
        refreshVolume()
        more.offer(track.map { TVTrackMenu.playerMenu(for: $0) })
        for button in [love, float, more] { button.isEnabled = track != nil }
        for (button, name) in names { button.accessibilityLabel = name }
        nameFocused()
    }

    /// The level of whatever plays the music: this Apple TV's own, or that of the device it controls, nil when that has none.
    private var level: Double? {
        let service = PlayOnService.shared
        return service.target == nil ? Double(AudioPlayer.shared.volume) : service.remoteVolume
    }

    private var volumeName: String {
        [String(localized: "Volume"), TVVolumeView.words(level ?? 0)].joinedByDots()
    }

    /// Follows the level alone, which a finger on another device's slider changes several times a second.
    func refreshVolume() {
        let level = level
        volume.isHidden = level == nil
        guard let level else { return }
        volume.set(nil, symbol: TVVolumeView.symbol(level))
        volume.accessibilityLabel = volumeName
        volume.offer(volumeMenu(at: level))
        nameFocused()
    }

    private func volumeMenu(at level: Double) -> UIMenu {
        let lines = [1, 0.8, 0.6, 0.4, 0.2, 0].map { step in
            UIAction(
                title: step == 0 ? String(localized: "Mute") : TVVolumeView.words(step), image: UIImage(systemName: TVVolumeView.symbol(step)),
                state: TVVolumeView.words(step) == TVVolumeView.words(level) ? .on : .off
            ) { _ in
                AudioPlayer.shared.volume = Float(step)
                TVRouter.shared.showVolume(step)
            }
        }
        return UIMenu(title: volumeName, children: lines)
    }

    private func sleepMenu(isOn: Bool) -> UIMenu {
        var lines: [UIMenuElement] = [15, 30, 45, 60].map { minutes in
            UIAction(title: String(localized: "\(minutes) minutes"), image: UIImage(systemName: "timer")) { [weak self] _ in
                AudioPlayer.shared.setSleepTimer(minutes: minutes)
                self?.saySleep()
            }
        }
        lines.append(UIAction(title: String(localized: "End of Track"), image: UIImage(systemName: "forward.end")) { [weak self] _ in
            AudioPlayer.shared.setSleepTimerEndOfTrack()
            self?.saySleep()
        })
        if isOn {
            lines.append(UIAction(title: String(localized: "Cancel Timer"), image: UIImage(systemName: "xmark.circle"), attributes: .destructive) { [weak self] _ in
                AudioPlayer.shared.cancelSleepTimer()
                self?.refresh()
            })
        }
        return UIMenu(title: String(localized: "Sleep Timer"), children: lines)
    }

    private func saySleep() {
        refresh()
        TVRouter.shared.toast(sleepName, style: .success)
    }

    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        nameFocused()
    }

    /// One wide row leaves no middle to read a name in, so there it stands under its own button.
    private func putName(under button: TVButton?) {
        let anchor = isInOneRow ? button?.centerXAnchor ?? centerXAnchor : centerXAnchor
        guard nameMiddle?.secondAnchor != anchor else { return }
        nameMiddle?.isActive = false
        nameMiddle = name.centerXAnchor.constraint(equalTo: anchor)
        nameMiddle?.priority = .defaultHigh
        nameMiddle?.isActive = true
    }

    private func nameFocused() {
        let focused = names.first { $0.0.isFocused }
        name.text = focused?.1 ?? " "
        putName(under: focused?.0)
    }
}

extension TVTrackMenu {

    /// The player's own menu: where the song leads, and what else can be done with it.
    static func playerMenu(for track: Track) -> UIMenu {
        var lines = Array(menu(for: track).children.dropFirst(3))
        #if FLACCY_MUSIC_VIDEO
        lines += videoSwitch()
        #endif
        return UIMenu(title: track.title, children: lines)
    }
}
