import AVFoundation
import MidgarCore
import FlaccyCore

extension PlaybackEngine {

    /// Purges deleted files from the queue: keeps position when the playing
    /// track survives, advances to the nearest remaining track when it was
    /// deleted mid-play, and stops cleanly when nothing is left.
    public func handleDeletedTracks(_ urls: Set<URL>) {
        guard !queue.isEmpty, queue.contains(where: { urls.contains($0.fileURL) }) else { return }
        let playingURL = currentTrack?.fileURL
        let wasPlaying = isPlaying
        originalQueue.removeAll { urls.contains($0.fileURL) }
        var remaining = queue
        remaining.removeAll { urls.contains($0.fileURL) }

        if remaining.isEmpty {
            queue = []
            currentIndex = 0
            player?.pause()
            player?.removeAllItems()
            playingItem = nil
            preloadedItem = nil
            preloadedIndex = nil
            isPlaying = false
            host?.playbackStateDidUpdate()
            postOnMain(PlaybackEngine.trackDidChange)
            postOnMain(PlaybackEngine.playbackStateDidChange)
            postOnMain(PlaybackEngine.queueDidChange)
            return
        }

        if let playingURL, !urls.contains(playingURL) {
            queue = remaining
            currentIndex = remaining.firstIndex { $0.fileURL == playingURL } ?? 0
            resyncPreloadedItems()
        } else {
            let survivorsBefore = queue[..<currentIndex].filter { !urls.contains($0.fileURL) }.count
            queue = remaining
            currentIndex = min(survivorsBefore, remaining.count - 1)
            loadTrack(at: currentIndex)
            if !wasPlaying {
                userPausedPlayback = true
                player?.pause()
                isPlaying = false
                host?.playbackStateDidUpdate()
                postOnMain(PlaybackEngine.playbackStateDidChange)
            }
        }
        postOnMain(PlaybackEngine.queueDidChange)
    }

    /// Swaps queued songs for the same songs at a new address, a song that now plays from a server,
    /// keeping the order, the position and the item already playing, which finishes from what it opened.
    public func replaceTracks(_ replacements: [URL: Track]) {
        guard !replacements.isEmpty,
              queue.contains(where: { replacements[$0.fileURL] != nil })
                || originalQueue.contains(where: { replacements[$0.fileURL] != nil })
        else { return }
        queue = queue.map { replacements[$0.fileURL] ?? $0 }
        originalQueue = originalQueue.map { replacements[$0.fileURL] ?? $0 }
        resyncPreloadedItems()
        saveQueueState()
        postOnMain(PlaybackEngine.queueDidChange)
    }

    /// Looks for the queue's songs in `folder` from now on, the library's own that is back, instead of in the stand-in for it,
    /// where a queue restored without its drive had been looking. What does not sound yet is opened anew where it stopped.
    public func libraryFolderCameBack(_ folder: URL, insteadOf standIn: URL) {
        let inside = standIn.path + "/"
        let away = (queue + originalQueue).filter { $0.fileURL.isFileURL && $0.fileURL.path.hasPrefix(inside) }
        guard !away.isEmpty else { return }
        let found = Dictionary(away.map { track in
            let path = Self.libraryPath(of: track, libraryRoot: standIn)
            return (track.fileURL, track.moved(to: folder.appendingPathComponent(path, isDirectory: false)))
        }, uniquingKeysWith: { first, _ in first })
        MidgarLog.info("The library folder is back; the queue looks for its \(found.count) songs in it", category: .playback)
        replaceTracks(found)
        if !isPlaying { rebuildPlayerPaused(at: lastKnownPlaybackPosition) }
    }

    /// The songs whose files the player has open: the one playing and the one waiting behind it.
    public var trackURLsInUse: [URL] {
        [playingItem, preloadedItem].compactMap { $0?.sourceTrackURL }
    }

    public func toggleShuffle() {
        shuffleEnabled.toggle()
        host?.playFeedback(.light)
        queueIdentity = UUID().uuidString

        if queue.count > 1 {
            let current = currentTrack
            if shuffleEnabled {
                originalQueue = queue
                var remaining = queue
                remaining.remove(at: currentIndex)
                remaining = historyAwareShuffle(remaining)
                if let current {
                    queue = [current] + remaining
                } else {
                    queue = remaining
                }
                currentIndex = 0
            } else {
                if let current, let idx = originalQueue.firstIndex(of: current) {
                    queue = originalQueue
                    currentIndex = idx
                } else {
                    queue = originalQueue
                    currentIndex = 0
                }
            }
        }

        resyncPreloadedItems()
        postOnMain(PlaybackEngine.shuffleRepeatDidChange)
        postOnMain(PlaybackEngine.queueDidChange)
    }

    public func cycleRepeatMode() {
        switch repeatMode {
        case .off: repeatMode = .all
        case .all: repeatMode = .one
        case .one: repeatMode = .off
        }
        host?.playFeedback(.light)
        resyncPreloadedItems()
        postOnMain(PlaybackEngine.shuffleRepeatDidChange)
    }

    public func clearUpNext() {
        let firstUpcomingIndex = currentIndex + 1
        guard firstUpcomingIndex < queue.count else { return }
        let removed = Array(queue[firstUpcomingIndex...])
        queue.removeSubrange(firstUpcomingIndex...)
        for track in removed {
            if let origIdx = originalQueue.firstIndex(of: track) {
                originalQueue.remove(at: origIdx)
            }
        }
        resyncPreloadedItems()
        host?.playFeedback(.medium)
        postOnMain(PlaybackEngine.queueDidChange)
    }

    public func jumpToIndex(_ index: Int) {
        guard index >= 0, index < queue.count else { return }
        host?.trackWillBeSkipped()
        host?.playFeedback(.selection)
        loadTrack(at: index)
    }

    public func removeFromQueue(at index: Int) {
        guard index >= 0, index < queue.count, index != currentIndex else { return }
        let track = queue[index]
        queue.remove(at: index)
        if let origIdx = originalQueue.firstIndex(of: track) {
            originalQueue.remove(at: origIdx)
        }
        if index < currentIndex {
            currentIndex -= 1
        }
        resyncPreloadedItems()
        host?.playFeedback(.light)
        postOnMain(PlaybackEngine.queueDidChange)
    }

    public func moveInQueue(from sourceIndex: Int, to destinationIndex: Int) {
        guard sourceIndex >= 0, sourceIndex < queue.count,
              destinationIndex >= 0, destinationIndex < queue.count,
              sourceIndex != destinationIndex
        else { return }

        let hadCurrent = currentTrack != nil
        let track = queue.remove(at: sourceIndex)
        queue.insert(track, at: destinationIndex)
        if hadCurrent {
            currentIndex = Self.index(of: currentIndex, afterMovingFrom: sourceIndex, to: destinationIndex)
        }

        resyncPreloadedItems()
        postOnMain(PlaybackEngine.queueDidChange)
    }

    /// Where the song at `index` sits once one song has moved from `source` to
    /// `destination`. Found by position, never by value, because a queue can
    /// hold the same song twice and the playing copy must not jump to another.
    nonisolated static func index(of index: Int, afterMovingFrom source: Int, to destination: Int) -> Int {
        if index == source { return destination }
        if source < index, destination >= index { return index - 1 }
        if source > index, destination <= index { return index + 1 }
        return index
    }

    public func insertNext(_ track: Track) {
        let wasEmpty = queue.isEmpty
        let insertIndex = min(currentIndex + 1, queue.count)
        queue.insert(track, at: insertIndex)
        if let current = currentTrack, let origIdx = originalQueue.firstIndex(of: current) {
            originalQueue.insert(track, at: min(origIdx + 1, originalQueue.count))
        } else {
            originalQueue.append(track)
        }
        resyncPreloadedItems()
        refreshDerivedContext()
        host?.playFeedback(.light)
        postOnMain(PlaybackEngine.queueDidChange)
        if wasEmpty {
            postOnMain(PlaybackEngine.trackDidChange)
        }
    }

    public func addToQueue(_ track: Track) {
        let wasEmpty = queue.isEmpty
        queue.append(track)
        originalQueue.append(track)
        resyncPreloadedItems()
        refreshDerivedContext()
        host?.playFeedback(.light)
        postOnMain(PlaybackEngine.queueDidChange)
        if wasEmpty {
            postOnMain(PlaybackEngine.trackDidChange)
        }
    }

    /// Shuffle that de-weights recently-played tracks using each track's `lastPlayed`
    /// timestamp, so a shuffle surfaces neglected music before recent repeats while
    /// still touching everything.
    func historyAwareShuffle(_ tracks: [Track]) -> [Track] {
        let weights = recencyWeights()
        return WeightedShuffle.shuffled(tracks) { weights[$0.fileURL.standardizedFileURL] ?? 1.0 }
    }

    func recencyWeights() -> [URL: Double] {
        guard let docs = host?.libraryRoot, let keys = try? DatabaseManager.shared.fetchTrackSortKeys() else { return [:] }
        let now = Date()
        let halfLife: Double = 3 * 24 * 3600
        var map: [URL: Double] = [:]
        for entry in keys {
            let url = RemoteTrackPath(path: entry.fileURL)?.assetURL ?? docs.appendingPathComponent(entry.fileURL).standardizedFileURL
            guard let lastPlayed = entry.lastPlayed else { map[url] = 1.0; continue }
            let age = max(0, now.timeIntervalSince(lastPlayed))
            map[url] = max(0.05, age / (age + halfLife))
        }
        return map
    }
}
