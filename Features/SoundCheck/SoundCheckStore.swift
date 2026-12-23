import FlaccyCore
import FlaccyEngine
import Foundation
import MidgarCore
#if canImport(UIKit)
import UIKit
#endif

/// Sound Check as the app runs it: whether it is on, every file's measured
/// loudness (kept in the library database), and one background worker that
/// measures what is missing. The playing song and the next two always come
/// first; the rest of the library is swept on the Mac at any time and on the
/// iPhone and iPad while they charge. A song whose file once stopped the app is
/// left at its own level. A measured song's level reaches the equalizer's taps
/// at once, so the playing song glides to it.
@MainActor
final class SoundCheckStore {

    static let shared = SoundCheckStore()

    static let didChange = Notification.Name("com.midgarcorp.flaccy.SoundCheckDidChange")

    private nonisolated static let enabledKey = "soundCheckEnabled"

    private(set) var isOn: Bool
    private var measurements: [String: SoundCheckMeasurement] = [:]
    private var hasLoaded = false
    private var urgent: [Track] = []
    private var sweepCursor = 0
    private var failed = Set<String>()
    private var worker: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []
    private var lastAnnounced = Date.distantPast
    private(set) var measuredThisSession = 0

    private init() {
        isOn = UserDefaults.standard.bool(forKey: Self.enabledKey)
    }

    /// Starts following the player and the library. Called once at launch.
    func start() {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AudioPlayer.trackDidChange, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { SoundCheckStore.shared.queueAroundPlayback() }
        })
        observers.append(center.addObserver(forName: Library.didUpdateNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                SoundCheckStore.shared.sweepCursor = 0
                SoundCheckStore.shared.wake()
            }
        })
        #if os(iOS)
        UIDevice.current.isBatteryMonitoringEnabled = true
        observers.append(center.addObserver(forName: UIDevice.batteryStateDidChangeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { SoundCheckStore.shared.wake() }
        })
        #endif
        queueAroundPlayback()
    }

    /// Whether Sound Check is on, read from where the setting is kept, for code that is not on the main actor.
    nonisolated static var storedIsOn: Bool {
        UserDefaults.standard.bool(forKey: enabledKey)
    }

    /// Turns Sound Check on or off where the person changed it, and queues the change for Flaccy Server so every
    /// other device follows.
    func setOn(_ on: Bool) {
        guard on != isOn else { return }
        apply(on)
        Task.detached(priority: .utility) {
            do {
                try DatabaseManager.shared.recordSyncedSetting(key: SyncedSettings.soundCheck, value: .bool(on))
            } catch {
                MidgarLog.error("Sound Check could not be queued for Flaccy Server: \(error.localizedDescription)", category: .sync)
            }
        }
    }

    /// Takes the setting another device chose, through Flaccy Server, without sending it back.
    func adoptSynced(_ on: Bool) {
        guard on != isOn else { return }
        MidgarLog.info("Sound Check follows Flaccy Server", category: .sync)
        apply(on)
    }

    /// Every queued song moves to its new level at once.
    private func apply(_ on: Bool) {
        isOn = on
        UserDefaults.standard.set(on, forKey: Self.enabledKey)
        MidgarLog.info("Sound Check \(on ? "on" : "off")", category: .playback)
        loadIfNeeded()
        let levels = levelsBySongKey()
        EqualizerEngine.shared.setSoundCheck { on ? (levels[$0] ?? 0) : 0 }
        NotificationCenter.default.post(name: Self.didChange, object: self)
        if on { queueAroundPlayback() } else { stopWorker() }
    }

    /// The key a file's measurement is kept under: its path inside the library
    /// folder, or its `remote://` address for a song on a server.
    func key(for track: Track) -> String {
        track.remoteSong == nil ? LibraryPaths.relativePath(of: track.fileURL) : track.fileURL.absoluteString
    }

    /// The song's measured loudness, nil until it is measured.
    func measurement(for track: Track) -> SoundCheckMeasurement? {
        loadIfNeeded()
        return measurements[key(for: track)]
    }

    /// The Sound Check level the song plays at: 0 while Sound Check is off or the song is unmeasured.
    func tenths(for track: Track) -> Int {
        guard isOn else { return 0 }
        return measurement(for: track)?.tenths ?? 0
    }

    /// How many of `tracks` are measured.
    func measuredCount(of tracks: [Track]) -> Int {
        loadIfNeeded()
        return tracks.reduce(0) { $0 + (measurements[key(for: $1)] == nil ? 0 : 1) }
    }

    /// Puts `tracks` at the front of the line, the first one measured first.
    func measureSoon(_ tracks: [Track]) {
        guard isOn else { return }
        loadIfNeeded()
        let fresh = tracks.filter { measurements[key(for: $0)] == nil && !failed.contains(key(for: $0)) }
        urgent.removeAll { candidate in fresh.contains { key(for: $0) == key(for: candidate) } }
        urgent.insert(contentsOf: fresh, at: 0)
        wake()
    }

    /// Measures one song now, whatever the switch says, and keeps the result. For the exercise.
    func measureNow(_ track: Track) async -> SoundCheckMeasurement? {
        guard let url = Self.audioURL(for: track) else { return nil }
        let measured = try? await Task.detached(priority: .userInitiated) { try await SoundCheckFile.measure(url) }.value
        if let measured { keep(measured, for: track) }
        return measured
    }

    /// Takes measurements filed elsewhere, such as a server's, and moves every queued song to its new level.
    func absorb(_ adopted: [String: SoundCheckMeasurement]) {
        guard !adopted.isEmpty else { return }
        if hasLoaded {
            measurements.merge(adopted) { _, new in new }
        } else {
            loadIfNeeded()
        }
        if isOn {
            let levels = levelsBySongKey()
            EqualizerEngine.shared.setSoundCheck { levels[$0] ?? 0 }
        }
        NotificationCenter.default.post(name: Self.didChange, object: self)
    }

    private func queueAroundPlayback() {
        let player = AudioPlayer.local
        let index = player.currentIndex
        let queue = player.queue
        guard queue.indices.contains(index) else { return wake() }
        measureSoon(Array(queue[index..<min(index + 3, queue.count)]))
    }

    private var maySweep: Bool {
        #if os(iOS)
        let state = UIDevice.current.batteryState
        return state == .charging || state == .full
        #else
        return true
        #endif
    }

    private func wake() {
        guard isOn, worker == nil else { return }
        worker = Task { [weak self] in
            await self?.drain()
            self?.worker = nil
        }
    }

    private func stopWorker() {
        worker?.cancel()
        worker = nil
        urgent.removeAll()
    }

    private func drain() async {
        let quarantined = ScanJournal.quarantinedPaths()
        while isOn, !Task.isCancelled, let track = nextTrack() {
            let key = key(for: track)
            guard !quarantined.contains(key), let url = Self.audioURL(for: track) else {
                failed.insert(key)
                continue
            }
            let known = measurements[key]
            let started = Date()
            do {
                let measured = try await Task.detached(priority: .utility) { () -> SoundCheckMeasurement? in
                    if let known, let stamp = SoundCheckFile.stamp(of: url), known.matches(sizeBytes: stamp.sizeBytes, modifiedMs: stamp.modifiedMs) {
                        return nil
                    }
                    return try await SoundCheckFile.measure(url)
                }.value
                guard let measured else { continue }
                keep(measured, for: track)
                measuredThisSession += 1
                if measuredThisSession <= 3 || measuredThisSession % 100 == 0 {
                    MidgarLog.info(
                        "Sound Check measured \(track.title): \(measured.lufs.map { String(format: "%.1f", $0) } ?? "silent") LUFS, peak \(String(format: "%.3f", measured.peak)), level \(measured.tenths) tenths in \(Int(Date().timeIntervalSince(started) * 1000)) ms (\(measuredThisSession) this session)",
                        category: .playback
                    )
                }
            } catch is CancellationError {
                return
            } catch {
                failed.insert(key)
                MidgarLog.notice("Sound Check could not measure \(url.lastPathComponent): \(error)", category: .playback)
            }
        }
    }

    /// The next song to measure: the urgent line first, then the library in order while sweeping is allowed.
    private func nextTrack() -> Track? {
        if !urgent.isEmpty { return urgent.removeFirst() }
        guard maySweep else { return nil }
        let tracks = Library.shared.allTracks
        while sweepCursor < tracks.count {
            let track = tracks[sweepCursor]
            sweepCursor += 1
            let key = key(for: track)
            if failed.contains(key) { continue }
            if measurements[key] == nil || track.remoteSong == nil { return track }
        }
        return nil
    }

    private func keep(_ measured: SoundCheckMeasurement, for track: Track) {
        let key = key(for: track)
        measurements[key] = measured
        do {
            try DatabaseManager.shared.recordSoundCheck(fileKey: key, measurement: measured)
        } catch {
            MidgarLog.error("Sound Check could not keep a measurement: \(error.localizedDescription)", category: .database)
        }
        if isOn, let songKey = SongVolumeStore.shared.key(for: track) {
            EqualizerEngine.shared.setSoundCheck(measured.tenths, songKey: songKey)
        }
        if Date().timeIntervalSince(lastAnnounced) > 1 {
            lastAnnounced = Date()
            NotificationCenter.default.post(name: Self.didChange, object: self)
        }
    }

    /// The Sound Check level of every measured song in the library, by the song key the equalizer files it under.
    private func levelsBySongKey() -> [String: Int] {
        var levels: [String: Int] = [:]
        for track in Library.shared.allTracks {
            guard let measured = measurements[key(for: track)], let songKey = SongVolumeStore.shared.key(for: track) else { continue }
            levels[songKey] = measured.tenths
        }
        return levels
    }

    /// The file to decode: the library file itself, or a server song's cached copy once it is whole.
    private nonisolated static func audioURL(for track: Track) -> URL? {
        if let song = track.remoteSong {
            return RemoteStreamCache.shared.completeFileURL(for: song)
        }
        return FileManager.default.fileExists(atPath: track.fileURL.path) ? track.fileURL : nil
    }

    private func loadIfNeeded() {
        guard !hasLoaded else { return }
        hasLoaded = true
        do {
            measurements = try DatabaseManager.shared.soundCheckMeasurements()
        } catch {
            MidgarLog.error("Sound Check measurements could not be read: \(error.localizedDescription)", category: .database)
        }
    }
}
