import AppKit
import FlaccyCore
import FlaccyEngine
import MidgarCore

/// The lyrics in a small window over every other app. It opens when it is asked for, and by itself only for a person who chose
/// that in Settings, while they are in another app and the song has words to follow.
@MainActor
final class MacFloatingLyrics: NSObject {

    static let shared = MacFloatingLyrics()
    static let didChange = Notification.Name("flaccy.mac.floatingLyricsDidChange")

    /// The longest the words go without a look at the clock, which a seek or a stall may have moved.
    private static let longestNap: TimeInterval = 0.5

    private let reader = FloatingLyricsReader()
    private var presence = FloatingLyricsPresence()
    private var panel: MacFloatingLyricsPanel?
    private var nap: Timer?
    private var isStarted = false

    private(set) var isOn = false {
        didSet { if isOn != oldValue { NotificationCenter.default.post(name: Self.didChange, object: nil) } }
    }

    func start() {
        guard !isStarted else { return }
        isStarted = true
        reader.onFilm = { [weak self] in self?.filmChanged() }
        let center = NotificationCenter.default
        for name in [AudioPlayer.trackDidChange, AudioPlayer.playbackStateDidChange, FloatingLyricsSetting.didChange] {
            center.addObserver(self, selector: #selector(look), name: name, object: nil)
        }
        for name in [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification] {
            center.addObserver(self, selector: #selector(look), name: name, object: nil)
        }
        center.addObserver(self, selector: #selector(offsetChanged(_:)), name: LyricsService.offsetDidChange, object: nil)
        look()
    }

    func toggle() {
        isOn ? presence.close() : presence.open()
        look()
    }

    private func close() {
        presence.close()
        look()
    }

    @objc private func offsetChanged(_ note: Notification) {
        guard let change = note.object as? LyricsOffsetChange, let film = reader.film, film.title == change.track, film.artist == change.artist else { return }
        reader.setOffset(Double(change.offsetMs) / 1000)
    }

    /// Takes in everything that decides whether the window is there, and shows or hides it.
    @objc private func look() {
        nap?.invalidate()
        nap = nil
        presence.opensWhenAway = FloatingLyricsSetting.opensWhenLeaving
        presence.setAway(!NSApp.isActive)
        let now = ProcessInfo.processInfo.systemUptime
        presence.setPlaying(AudioPlayer.shared.isPlaying, now: now)
        let isWanted = isOn || presence.opensWhenAway || presence.shows(now: now)
        if isWanted, let track = AudioPlayer.shared.currentTrack { reader.read(track) }
        presence.setWords(reader.words)
        show(presence.shows(now: now) && AudioPlayer.shared.currentTrack != nil)
        guard isOn else {
            if !presence.opensWhenAway { reader.forget() }
            return
        }
        panel?.apply(ground: FloatingLyricsSetting.ground, letsClicksThrough: FloatingLyricsSetting.letsClicksThrough)
        draw()
    }

    private func filmChanged() {
        presence.setWords(reader.words)
        guard isOn else { return reader.words == .timed ? look() : () }
        draw()
    }

    private func show(_ shows: Bool) {
        guard shows != isOn else { return }
        isOn = shows
        guard shows else {
            MidgarLog.info("Floating lyrics closed", category: .ui)
            panel?.orderOut(nil)
            panel = nil
            return
        }
        let panel = self.panel ?? makePanel()
        self.panel = panel
        panel.orderFrontRegardless()
        MidgarLog.info("Floating lyrics opened, by itself: \(presence.cameByItself)", category: .ui)
    }

    private func makePanel() -> MacFloatingLyricsPanel {
        let panel = MacFloatingLyricsPanel()
        panel.lyrics.onClose = { [weak self] in self?.close() }
        panel.lyrics.onOpen = { [weak self] in self?.openFlaccy() }
        panel.lyrics.onStill = { [weak self] in self?.rest() }
        panel.lyrics.position = { AudioPlayer.shared.currentTime }
        return panel
    }

    private func openFlaccy() {
        NSApp.activate()
        (NSApp.delegate as? MacAppDelegate)?.showMainWindow()
    }

    private func draw() {
        guard let film = reader.film, let panel else { return }
        panel.lyrics.show(film, plays: AudioPlayer.shared.isPlaying)
        rest()
    }

    /// Sleeps until something is due to move, so that words that stand still cost next to nothing.
    private func rest() {
        nap?.invalidate()
        guard isOn, let film = reader.film else { return }
        let time = AudioPlayer.shared.currentTime
        let due = AudioPlayer.shared.isPlaying ? film.timeline.nextChange(after: time).map { $0 - time + 0.002 } : nil
        let timer = Timer(timeInterval: min(max(due ?? Self.longestNap, 0.005), Self.longestNap), repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.look() }
        }
        RunLoop.main.add(timer, forMode: .common)
        nap = timer
    }
}
