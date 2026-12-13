import CarPlay
import FlaccyCore
import FlaccyEngine
import MidgarCore
import UIKit

/// The car's Now Playing screen: Shuffle, Repeat and Love beside the system's own controls, Up Next opening the
/// queue, and the album button opening the playing song's album.
@MainActor
final class CarPlayNowPlaying: NSObject {

    private weak var browser: CarPlayBrowser?
    private var shownButtonsKey: String?

    init(browser: CarPlayBrowser) {
        self.browser = browser
        super.init()
    }

    private var player: AudioPlaying { AudioPlayer.shared }

    func install() {
        let template = CPNowPlayingTemplate.shared
        template.add(self)
        template.upNextTitle = String(localized: "Up Next")
        refresh()
    }

    func uninstall() {
        CPNowPlayingTemplate.shared.remove(self)
        shownButtonsKey = nil
    }

    func refresh() {
        let template = CPNowPlayingTemplate.shared
        let hasQueue = !player.queue.isEmpty
        if template.isUpNextButtonEnabled != hasQueue { template.isUpNextButtonEnabled = hasQueue }
        let hasAlbum = player.currentTrack != nil
        if template.isAlbumArtistButtonEnabled != hasAlbum { template.isAlbumArtistButtonEnabled = hasAlbum }
        let loved = player.currentTrack.map { LovedTracksService.shared.isLoved(track: $0) } ?? false
        let key = "\(player.currentTrack?.fileURL.path ?? "")|\(loved)|\(player.shuffleEnabled)|\(player.repeatMode.rawValue)"
        guard key != shownButtonsKey else { return }
        shownButtonsKey = key
        template.updateNowPlayingButtons(buttons(loved: loved))
    }

    private func buttons(loved: Bool) -> [CPNowPlayingButton] {
        let shuffle = CPNowPlayingShuffleButton { [weak self] _ in
            MainActor.assumeIsolated { self?.toggleShuffle() }
        }
        shuffle.isSelected = player.shuffleEnabled
        let repeating = CPNowPlayingRepeatButton { [weak self] _ in
            MainActor.assumeIsolated { self?.cycleRepeat() }
        }
        repeating.isSelected = player.repeatMode != .off
        var buttons: [CPNowPlayingButton] = [shuffle, repeating]
        if player.currentTrack != nil, let heart = UIImage(systemName: loved ? "heart.fill" : "heart") {
            buttons.append(CPNowPlayingImageButton(image: heart) { [weak self] _ in
                MainActor.assumeIsolated { self?.toggleLove() }
            })
        }
        return buttons
    }

    private func toggleShuffle() {
        player.toggleShuffle()
        MidgarLog.info("CarPlay shuffle \(player.shuffleEnabled ? "on" : "off")", category: .playback)
        refresh()
    }

    private func cycleRepeat() {
        player.cycleRepeatMode()
        MidgarLog.info("CarPlay repeat \(player.repeatMode.rawValue)", category: .playback)
        refresh()
    }

    private func toggleLove() {
        guard let track = player.currentTrack else { return }
        Task { [weak self] in
            let loved = await LovedTracksService.shared.toggleLove(track: track)
            MidgarLog.info("CarPlay \(loved ? "loved" : "unloved") the playing song", category: .playback)
            self?.refresh()
        }
    }

    /// The queue from the playing song on, as far as one list holds; a tap jumps there.
    private func showQueue() {
        guard let browser else { return }
        let queue = player.queue
        let current = max(player.currentIndex, 0)
        let template = CPListTemplate(title: String(localized: "Up Next"), sections: [])
        template.emptyViewTitleVariants = [String(localized: "Nothing queued — play an album to fill Up Next.")]
        guard current < queue.count else {
            browser.push(template)
            return
        }
        let window = queue[current...].prefix(CarPlayBrowser.maximumItems)
        var covered: [(item: CPListItem, cover: CarPlayArtwork.Cover?)] = []
        let rows = zip(window.indices, window).map { index, track in
            let item = browser.songRow(track, detail: track.artist) { [weak self] in
                guard let self, browser.allowsPlayback() else { return }
                guard index < self.player.queue.count, self.player.queue[index].fileURL == track.fileURL else { return }
                self.player.jumpToIndex(index)
                browser.interface.popTemplate(animated: true, completion: nil)
            }
            covered.append((item, CarPlayBrowser.cover(track)))
            return item
        }
        template.updateSections([CPListSection(items: rows)])
        browser.push(template)
        browser.artwork.fill(covered, for: template)
    }

    private func showAlbum() {
        guard let browser, let track = player.currentTrack, let album = browser.albumContaining(track) else { return }
        browser.openAlbum(album)
    }
}

extension CarPlayNowPlaying: CPNowPlayingTemplateObserver {

    nonisolated func nowPlayingTemplateUpNextButtonTapped(_ nowPlayingTemplate: CPNowPlayingTemplate) {
        MainActor.assumeIsolated { showQueue() }
    }

    nonisolated func nowPlayingTemplateAlbumArtistButtonTapped(_ nowPlayingTemplate: CPNowPlayingTemplate) {
        MainActor.assumeIsolated { showAlbum() }
    }
}
