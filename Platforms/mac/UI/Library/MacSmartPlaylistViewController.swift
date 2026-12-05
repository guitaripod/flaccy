import AppKit
import FlaccyCore
import FlaccyEngine
import GRDB
import MidgarCore

/// A smart playlist's page on the Mac: a mosaic hero with its name, its rules in words, Play, Shuffle, Edit Rules and
/// More over the songs the rules pick now, in the layout the listener chose. It follows the database, so a play, a
/// love, an edit of its rules or a change to the library lands as it happens; deleting the playlist closes the page.
final class MacSmartPlaylistViewController: NSViewController {

    let playlistID: Int64
    var onVanish: (() -> Void)?
    private(set) var name: String
    private(set) var tracks: [Track] = []
    private var rules: SmartPlaylistRules?
    private var songs: SmartPlaylistSongs?
    private let mosaic = MosaicArtworkView()
    private let eyebrowLabel = NSTextField(labelWithString: "")
    private let nameLabel = NSTextField(wrappingLabelWithString: "")
    private let rulesLabel = NSTextField(wrappingLabelWithString: "")
    private let summaryLabel = NSTextField(labelWithString: "")
    private let moreButton = GlassCapsuleButton(title: String(localized: "More"), symbolName: "ellipsis", iconOnly: true)
    private let emptyLabel = NSTextField(wrappingLabelWithString: SmartPlaylistCopy.noSongsMessage)
    private let model = TrackPageModel(kind: .playlist)
    private var pageFrame: TrackPageFrameView?
    private var songsSection: TrackPageSongs?
    private var songsToken: AnyDatabaseCancellable?
    private var recordsToken: AnyDatabaseCancellable?

    init(playlistID: Int64, name: String) {
        self.playlistID = playlistID
        self.name = name
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func loadView() {
        view = NSView()
        mosaic.translatesAutoresizingMaskIntoConstraints = false
        let coverHost = NSView()
        coverHost.addSubview(mosaic)
        NSLayoutConstraint.activate([
            mosaic.topAnchor.constraint(equalTo: coverHost.topAnchor),
            mosaic.leadingAnchor.constraint(equalTo: coverHost.leadingAnchor),
            mosaic.trailingAnchor.constraint(equalTo: coverHost.trailingAnchor),
            mosaic.bottomAnchor.constraint(equalTo: coverHost.bottomAnchor),
        ])

        eyebrowLabel.stringValue = SmartPlaylistCopy.smartPlaylist.localizedUppercase
        eyebrowLabel.font = .systemFont(ofSize: 11, weight: .semibold)
        eyebrowLabel.textColor = .controlAccentColor
        let gear = NSImageView(image: NSImage(systemSymbolName: "gearshape.fill", accessibilityDescription: nil) ?? NSImage())
        gear.symbolConfiguration = .init(pointSize: 10, weight: .semibold)
        gear.contentTintColor = .controlAccentColor
        let eyebrow = NSStackView(views: [gear, eyebrowLabel])
        eyebrow.spacing = 4

        nameLabel.stringValue = name
        nameLabel.font = .systemFont(ofSize: 28, weight: .bold)
        nameLabel.textColor = MacColors.primaryLabel
        nameLabel.maximumNumberOfLines = 2
        nameLabel.setAccessibilityIdentifier("smartPlaylist.name")
        rulesLabel.font = .systemFont(ofSize: 12)
        rulesLabel.textColor = .secondaryLabelColor
        rulesLabel.maximumNumberOfLines = 3
        rulesLabel.setAccessibilityIdentifier("smartPlaylist.rules")
        summaryLabel.font = .systemFont(ofSize: 12)
        summaryLabel.textColor = .secondaryLabelColor

        let play = GlassCapsuleButton(title: String(localized: "Play"), symbolName: "play.fill", prominent: true)
        play.onClick = { [weak self] in self?.play(shuffled: false) }
        let shuffle = GlassCapsuleButton(title: String(localized: "Shuffle"), symbolName: "shuffle")
        shuffle.onClick = { [weak self] in self?.play(shuffled: true) }
        let edit = GlassCapsuleButton(title: SmartPlaylistCopy.editRules, symbolName: "slider.horizontal.3")
        edit.onClick = { [weak self] in
            guard let self else { return }
            MacSmartPlaylistActions.edit(id: self.playlistID, in: self.view.window)
        }
        moreButton.onClick = { [weak self] in self?.showMore() }
        let actions = MacLiquidGlass.buttonGroup([play, shuffle, edit, moreButton], spacing: 10)

        let meta = NSStackView(views: [eyebrow, nameLabel, rulesLabel, summaryLabel, actions])
        meta.orientation = .vertical
        meta.alignment = .leading
        meta.spacing = 8
        meta.setCustomSpacing(4, after: eyebrow)

        emptyLabel.font = .systemFont(ofSize: 13)
        emptyLabel.textColor = MacColors.secondaryLabel
        emptyLabel.isHidden = true

        model.pageName = { [weak self] in self?.name ?? "" }
        model.play = { [weak self] tracks, index in
            guard let self else { return }
            AudioPlayer.shared.play(tracks, startingAt: index, context: SmartPlaylistLibrary.context(id: self.playlistID, name: self.name))
        }
        model.menu = { entry, anchor in MacTrackMenuFactory.menu(for: entry.track, anchor: anchor) }

        let hero = TrackHeroView(cover: coverHost, text: meta)
        let pageFrame = TrackPageFrameView(hero: hero)
        pageFrame.translatesAutoresizingMaskIntoConstraints = false
        let songsSection = TrackPageSongs(model: model, frame: pageFrame) { model in
            TrackBlocksSurface(model: model, columns: false)
        }
        pageFrame.setBody([songsSection.view, emptyLabel])
        view.addSubview(pageFrame)
        self.pageFrame = pageFrame
        self.songsSection = songsSection
        NSLayoutConstraint.activate([
            pageFrame.topAnchor.constraint(equalTo: view.topAnchor),
            pageFrame.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            pageFrame.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            pageFrame.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(libraryChanged), name: Library.didUpdateNotification, object: nil)
        center.addObserver(self, selector: #selector(playbackChanged), name: AudioPlayer.trackDidChange, object: nil)
        center.addObserver(self, selector: #selector(playbackChanged), name: AudioPlayer.playbackStateDidChange, object: nil)
        center.addObserver(self, selector: #selector(lovedChanged), name: LovedTracksService.didChange, object: nil)
        songsToken = DatabaseManager.shared.observeSmartPlaylistSongs(id: playlistID) { [weak self] songs in
            guard let self else { return }
            guard let songs else {
                self.vanished()
                return
            }
            self.songs = songs
            self.render()
        }
        recordsToken = DatabaseManager.shared.observeSmartPlaylists { [weak self] records in
            guard let self, let record = records.first(where: { $0.id == self.playlistID }) else { return }
            self.name = record.name
            self.rules = record.decodedRules
            self.renderText()
        }
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func libraryChanged() {
        render()
    }

    @objc private func playbackChanged() {
        guard view.window != nil else { return }
        songsSection?.refreshPlaying()
    }

    @objc private func lovedChanged() {
        guard view.window != nil else { return }
        songsSection?.refreshLoved()
    }

    private func render() {
        guard let songs else { return }
        tracks = SmartPlaylistLibrary.tracks(songs)
        mosaic.configure(with: tracks, fallbackSeed: name)
        emptyLabel.isHidden = !tracks.isEmpty
        let entries = tracks.enumerated().map { index, track in TrackPageEntry(track: track, number: index + 1, rowID: nil) }
        pageFrame?.preservingScroll {
            songsSection?.update(entries: entries, sections: nil)
        }
        renderText()
        MidgarLog.debug("Smart playlist page \(playlistID) shows \(tracks.count) songs", category: .ui)
    }

    private func renderText() {
        nameLabel.stringValue = name
        rulesLabel.stringValue = rules.map(SmartPlaylistCopy.summary) ?? ""
        summaryLabel.stringValue = songs == nil
            ? "" : SmartPlaylistCopy.size(songs: tracks.count, seconds: tracks.reduce(0) { $0 + $1.duration })
    }

    private func play(shuffled: Bool) {
        guard !tracks.isEmpty else {
            MacToast.show(SmartPlaylistCopy.nothingToPlay(name), style: .info, in: view.window)
            return
        }
        AudioPlayer.shared.play(
            shuffled ? tracks.shuffled() : tracks, startingAt: 0, context: SmartPlaylistLibrary.context(id: playlistID, name: name)
        )
    }

    private func showMore() {
        let menu = NSMenu()
        MacSmartPlaylistActions.menuItems(id: playlistID, name: name, window: view.window).forEach(menu.addItem)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: moreButton.bounds.height + 4), in: moreButton)
    }

    private func vanished() {
        songsToken = nil
        recordsToken = nil
        onVanish?()
    }
}
