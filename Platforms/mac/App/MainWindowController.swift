import AppKit
import MidgarCore
import Combine
import FlaccyCore
import UniformTypeIdentifiers

/// The single main window: unified-toolbar chrome with a library search
/// field, drag-and-drop import of audio files anywhere in the window, the
/// floating glass transport bar at the bottom and a local Space key monitor
/// for play/pause that never steals typing from text fields.
final class MainWindowController: NSWindowController {

    private var spaceKeyMonitor: Any?
    private var searchItem: NSSearchToolbarItem?
    private var customizeItem: NSToolbarItem?
    private let scope = SearchScope()

    convenience init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1180, height: 740),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "Flaccy"
        window.titleVisibility = .hidden
        window.toolbarStyle = .unified
        Self.letThePageReachTheTop(of: window)
        window.minSize = Self.minimumSize(at: MacInterfaceScale.current)
        window.center()
        if Self.debugWindowSize() == nil {
            window.setFrameAutosaveName("FlaccyMainWindow")
        }
        window.isReleasedWhenClosed = false
        window.autorecalculatesKeyViewLoop = true

        self.init(window: window)

        let toolbar = NSToolbar(identifier: "MainToolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        window.toolbar = toolbar

        contentViewController = RootContainerViewController()
        MacTheme.shared.dress(window)
        sectionDidChange()
        if let size = Self.debugWindowSize() {
            window.setContentSize(size)
            window.center()
            Self.moveToDebugScreen(window)
        }
        installSpaceKeyMonitor()
        NotificationCenter.default.addObserver(
            self, selector: #selector(focusSearchField), name: .flaccyFocusSearch, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(clearSearchField), name: .flaccyClearSearch, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(interfaceScaleChanged), name: .flaccyInterfaceScaleChanged, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(sectionDidChange), name: .flaccySectionDidChange, object: nil
        )
    }

    /// Every page runs up under the toolbar in its own colours. Left to itself the system paints a plain band there, white
    /// or grey, over each page whose list starts below a heading and over all of them once the queue stands beside.
    private static func letThePageReachTheTop(of window: NSWindow) {
        window.titlebarAppearsTransparent = true
    }

    /// Imports and plays music the Finder or another app handed over.
    func importOpened(_ urls: [URL]) {
        (contentViewController?.view as? AudioDropView)?.importItems(urls, playing: true)
    }

    @objc private func sectionDidChange() {
        customizeItem?.isHidden = ActiveSection.current != .home
        searchItem?.searchField.placeholderString = Self.searchPrompt
    }

    /// What the search field looks through: the library, or on Discover the music that is not in it.
    private static var searchPrompt: String {
        ActiveSection.current == .discover ? DiscoverCopy.searchPrompt : String(localized: "Search library")
    }

    @objc private func customizeHome() {
        NotificationCenter.default.post(name: .flaccyCustomizeHome, object: nil)
    }

    private static let baseMinimumSize = NSSize(width: 960, height: 600)

    /// The content needs proportionally more room as it zooms, so the floor
    /// grows with the scale, capped at what a laptop panel can still show.
    private static func minimumSize(at scale: CGFloat) -> NSSize {
        let grown = NSSize(width: baseMinimumSize.width * scale, height: baseMinimumSize.height * scale)
        let visible = NSScreen.main?.visibleFrame.size ?? grown
        return NSSize(width: min(grown.width, visible.width), height: min(grown.height, visible.height))
    }

    @objc private func interfaceScaleChanged() {
        guard let window else { return }
        let scale = MacInterfaceScale.current
        window.minSize = Self.minimumSize(at: scale)
        var frame = window.frame
        frame.size.width = max(frame.width, window.minSize.width)
        frame.size.height = max(frame.height, window.minSize.height)
        if frame.size != window.frame.size {
            window.setFrame(frame, display: true, animate: true)
        }
        window.contentView?.needsLayout = true
        MacToast.show(String(localized: "Interface \(MacInterfaceScale.percent.formatted(.percent))"), in: window)
    }

    isolated deinit {
        NotificationCenter.default.removeObserver(self)
        if let spaceKeyMonitor {
            NSEvent.removeMonitor(spaceKeyMonitor)
        }
    }

    /// DEBUG-only display for the screenshot rig, from `--window-screen 1`: centres the window on that display, so a
    /// capture larger than the main display can be taken on a bigger one beside it.
    private static func moveToDebugScreen(_ window: NSWindow) {
        #if DEBUG
        guard let index = CommandLine.arguments.firstIndex(of: "--window-screen"),
              index + 1 < CommandLine.arguments.count,
              let number = Int(CommandLine.arguments[index + 1]),
              NSScreen.screens.indices.contains(number) else { return }
        let screen = NSScreen.screens[number].visibleFrame
        let frame = window.frame
        window.setFrameOrigin(NSPoint(x: screen.midX - frame.width / 2, y: screen.midY - frame.height / 2))
        #endif
    }

    /// DEBUG-only fixed content size for the screenshot rig, parsed from a
    /// `--window-size 1440x900` launch argument so captures are exactly the
    /// aspect the Mac App Store expects regardless of any saved frame.
    private static func debugWindowSize() -> NSSize? {
        #if DEBUG
        guard let index = CommandLine.arguments.firstIndex(of: "--window-size"),
              index + 1 < CommandLine.arguments.count else { return nil }
        let parts = CommandLine.arguments[index + 1].lowercased().split(separator: "x")
        guard parts.count == 2, let width = Double(parts[0]), let height = Double(parts[1]) else { return nil }
        return NSSize(width: width, height: height)
        #else
        return nil
        #endif
    }

    @objc private func focusSearchField() {
        window?.makeKeyAndOrderFront(nil)
        searchItem?.beginSearchInteraction()
    }

    @objc private func searchFieldChanged(_ sender: NSSearchField) {
        LibrarySearchState.update(sender.stringValue)
    }

    @objc private func clearSearchField() {
        searchItem?.searchField.stringValue = ""
        LibrarySearchState.update("")
    }

    private func installSpaceKeyMonitor() {
        spaceKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self,
                  event.window === self.window,
                  event.charactersIgnoringModifiers == " ",
                  event.modifierFlags.intersection([.command, .option, .control]).isEmpty,
                  !Self.keepsSpace(self.window?.firstResponder)
            else { return event }
            if !PreviewPlayer.shared.obey(.toggle) { AudioPlayer.shared.togglePlayPause() }
            return nil
        }
    }

    /// Whether Space belongs to what has the keyboard: a text being typed, or a button, switch or slider someone went to
    /// with Tab, which Space presses. In a list of songs it plays and pauses.
    private static func keepsSpace(_ responder: NSResponder?) -> Bool {
        responder is NSText || (responder is NSControl && !(responder is NSTableView)) || (responder as? MacKeyedView)?.isButton == true
    }
}

extension MainWindowController: NSSearchFieldDelegate {

    /// Down in the search field takes the keys to what the words found.
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard selector == #selector(NSResponder.moveDown(_:)), let window,
              let pages = (contentViewController as? RootContainerViewController)?.splitViewController.contentRouter.view else { return false }
        window.recalculateKeyViewLoop()
        guard let found = pages.nextValidKeyView, found.isDescendant(of: pages), window.makeFirstResponder(found) else { return false }
        _ = (found as? NSCollectionView)?.selectFirstInSight()
        return true
    }
}

extension MainWindowController: NSToolbarDelegate {

    private static let searchIdentifier = NSToolbarItem.Identifier("LibrarySearch")
    private static let customizeIdentifier = NSToolbarItem.Identifier("CustomizeHome")

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.toggleSidebar, .sidebarTrackingSeparator, .flexibleSpace, Self.customizeIdentifier, SearchScope.identifier, Self.searchIdentifier]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(
        _ toolbar: NSToolbar,
        itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier,
        willBeInsertedIntoToolbar flag: Bool
    ) -> NSToolbarItem? {
        if itemIdentifier == Self.customizeIdentifier {
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.image = NSImage(systemSymbolName: "slider.horizontal.3", accessibilityDescription: HomeCopy.customizeHomeMenu)
            item.label = HomeCopy.customizeHomeMenu
            item.toolTip = HomeCopy.customizeHomeMenu
            item.target = self
            item.action = #selector(customizeHome)
            item.isHidden = ActiveSection.current != .home
            customizeItem = item
            return item
        }
        if itemIdentifier == SearchScope.identifier { return scope.item }
        guard itemIdentifier == Self.searchIdentifier else { return nil }
        let item = NSSearchToolbarItem(itemIdentifier: itemIdentifier)
        item.searchField.placeholderString = Self.searchPrompt
        item.searchField.sendsSearchStringImmediately = true
        item.searchField.target = self
        item.searchField.action = #selector(searchFieldChanged(_:))
        item.searchField.delegate = self
        item.preferredWidthForSearchField = 220
        item.resignsFirstResponderWithCancel = true
        searchItem = item
        return item
    }
}

/// Stacks the split view under the floating transport bar, reserves safe
/// area at the bottom so scrolled content never hides behind the glass, and
/// accepts audio file/folder drops that import into the library root.
///
/// The status strip lives here rather than inside the content column on
/// purpose: the Now Playing overlay takes the whole split view, and a scan
/// surface underneath it is a scan surface nobody sees. Being a later sibling
/// is not enough to stay in front of it — the overlay is installed on this very
/// view and `addSubview(_:)` lands it frontmost — so the strip is re-raised
/// every time anything else joins the stack.
final class RootContainerViewController: NSViewController {

    let splitViewController = MainSplitViewController()
    let transportBarViewController = TransportBarViewController()

    /// Every zoomed surface lives here; full-window overlays must be added to
    /// this host rather than to `view` so they zoom with the rest.
    private let zoomHost = InterfaceZoomHostView(frame: .zero)
    var overlayHost: NSView { zoomHost.content }
    private let statusStrip = MacStatusStripView()
    private let offerStrip = MacPlayOnOfferStrip()
    private lazy var statusStripBottom = statusStrip.bottomAnchor.constraint(
        equalTo: overlayHost.bottomAnchor, constant: -(Self.transportHeight + Self.stripInset)
    )
    private var surfaceCancellable: AnyCancellable?
    private var syncCancellable: AnyCancellable?

    private static let transportHeight: CGFloat = 84
    private static let transportMargin: CGFloat = 12
    private static let stripInset: CGFloat = 20
    private static let stripWidth: CGFloat = 320
    private static let offerHeight: CGFloat = 56
    private static let offerWidth: CGFloat = 520
    private static let offerGap: CGFloat = 8

    override func loadView() {
        let container = AudioDropView()
        view = container
        zoomHost.frame = container.bounds
        zoomHost.content.onSubviewAdded = { [weak self] subview in
            self?.raiseStatusStrip(above: subview)
        }
        container.addSubview(zoomHost, positioned: .below, relativeTo: nil)
        let view = overlayHost

        addChild(splitViewController)
        splitViewController.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(splitViewController.view)

        view.addSubview(statusStrip, positioned: .above, relativeTo: splitViewController.view)
        NSLayoutConstraint.activate([
            statusStrip.leadingAnchor.constraint(
                greaterThanOrEqualTo: view.leadingAnchor, constant: Self.stripInset
            ),
            statusStrip.trailingAnchor.constraint(
                equalTo: view.trailingAnchor, constant: -Self.stripInset
            ),
            statusStripBottom,
            statusStrip.widthAnchor.constraint(equalToConstant: Self.stripWidth),
        ])

        addChild(transportBarViewController)
        transportBarViewController.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(transportBarViewController.view)

        NSLayoutConstraint.activate([
            splitViewController.view.topAnchor.constraint(equalTo: view.topAnchor),
            splitViewController.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            splitViewController.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            splitViewController.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            transportBarViewController.view.leadingAnchor.constraint(
                equalTo: view.leadingAnchor, constant: Self.transportMargin
            ),
            transportBarViewController.view.trailingAnchor.constraint(
                equalTo: view.trailingAnchor, constant: -Self.transportMargin
            ),
            transportBarViewController.view.bottomAnchor.constraint(
                equalTo: view.bottomAnchor, constant: -Self.transportMargin
            ),
            transportBarViewController.view.heightAnchor.constraint(
                equalToConstant: Self.transportHeight
            ),
        ])
        installOfferStrip(in: view)
        makeRoom(forOffer: false)
    }

    /// Floats the strip that offers another device's music over the transport, in the middle of the window.
    private func installOfferStrip(in view: NSView) {
        view.addSubview(offerStrip, positioned: .above, relativeTo: splitViewController.view)
        NSLayoutConstraint.activate([
            offerStrip.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            offerStrip.bottomAnchor.constraint(
                equalTo: view.bottomAnchor, constant: -(Self.transportHeight + Self.transportMargin + Self.offerGap)
            ),
            offerStrip.heightAnchor.constraint(equalToConstant: Self.offerHeight),
            offerStrip.widthAnchor.constraint(equalToConstant: Self.offerWidth),
        ])
        offerStrip.onShown = { [weak self] shown in self?.makeRoom(forOffer: shown) }
    }

    /// Keeps the last rows of a page clear of the glass at the bottom, and the status strip over the offer while both show.
    private func makeRoom(forOffer shown: Bool) {
        let offer = shown ? Self.offerHeight + Self.offerGap : 0
        splitViewController.view.additionalSafeAreaInsets = NSEdgeInsets(
            top: 0, left: 0, bottom: Self.transportHeight + Self.transportMargin * 2 + offer, right: 0
        )
        statusStripBottom.constant = -(Self.transportHeight + Self.stripInset + offer)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        offerStrip.start()
        surfaceCancellable = MacLibrarySurfaceModel.shared.state
            .removeDuplicates()
            .sink { [weak self] state in
                self?.render(state)
            }
        render(MacLibrarySurfaceModel.shared.state.value)
        syncCancellable = NotificationCenter.default.publisher(for: RemoteSyncStatus.didChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.render(MacLibrarySurfaceModel.shared.state.value) }
    }

    /// The strip carries the ambient surface and nothing else. A Debut has its
    /// own stage in the onboarding panel, and `.none` genuinely means silence —
    /// a relaunch that finds no work due shows no chrome at all.
    private func render(_ state: MacLibrarySurfaceModel.State) {
        if state.surface != .debut, let sync = RemoteSyncStatus.shared.current {
            statusStrip.update(.server(sync))
            statusStrip.setVisible(true)
            raiseStatusStrip()
            return
        }
        guard state.surface == .ambient else {
            statusStrip.setVisible(false)
            return
        }
        statusStrip.update(state.load.isActive ? .load(state.load, state.fraction) : .job(state.job))
        statusStrip.setVisible(true)
        raiseStatusStrip()
    }

    /// Answers a newcomer to the stack — in practice the full-window Now Playing
    /// overlay, which `MainSplitViewController` installs on this view — by
    /// lifting the strip back over it. Ignores the strip's own re-insertion so
    /// the raise cannot recurse.
    private func raiseStatusStrip(above subview: NSView) {
        guard subview !== statusStrip else { return }
        raiseStatusStrip()
    }

    /// Moves the strip to the front of its superview's z-order. Re-inserting a
    /// view that is already a subview only reorders it: constraints and frame
    /// survive, so this is safe to call on every render.
    private func raiseStatusStrip() {
        guard statusStrip.superview === overlayHost else { return }
        overlayHost.addSubview(statusStrip, positioned: .above, relativeTo: nil)
    }
}

/// Full-window drop target: highlights on drag-over with audio files, folders
/// or playlists, copies the music into the library root and triggers a rescan.
final class AudioDropView: NSView {

    private let highlight = NSView()
    private var isImporting = false
    /// Music opened while an import was running, which starts when that import ends.
    private var openedWhileImporting: [URL] = []

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL])

        highlight.wantsLayer = true
        highlight.layer?.borderColor = NSColor.flaccyAccent.cgColor
        highlight.layer?.borderWidth = 3
        highlight.layer?.themedCornerRadius = 14
        highlight.layer?.cornerCurve = .continuous
        highlight.isHidden = true
        highlight.translatesAutoresizingMaskIntoConstraints = false
        addSubview(highlight)
        NSLayoutConstraint.activate([
            highlight.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            highlight.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            highlight.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            highlight.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard !droppableURLs(from: sender).isEmpty else { return [] }
        highlight.isHidden = false
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        highlight.isHidden = true
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        highlight.isHidden = true
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        highlight.isHidden = true
        return importItems(droppableURLs(from: sender), playing: false)
    }

    /// Copies files and folders into the library through the shared import and reports how it ended in a toast.
    /// Music opened from the Finder or handed over by another app also starts playing once it is in, because that is
    /// what opening a song means; a drop only adds. Music opened while an import runs waits for it to end, where a
    /// drop is refused and slides back. Playlists among the files come last, so they find the music they came with.
    @discardableResult
    func importItems(_ urls: [URL], playing: Bool) -> Bool {
        let (playlists, music) = PlaylistImporter.split(urls)
        guard !music.isEmpty else {
            if !playlists.isEmpty { MacPlaylistImport.run(playlists, in: window) }
            return !playlists.isEmpty
        }
        guard !isImporting else {
            if playing {
                openedWhileImporting += urls
                MidgarLog.info("\(urls.count) opened item(s) wait for the running import", category: .content)
            }
            return false
        }
        guard !LibraryRoot.shared.isFallbackActive else {
            MacToast.show(String(localized: "Music folder unavailable — reconnect the drive or choose a new folder."), style: .error, in: window)
            return false
        }
        isImporting = true
        MidgarLog.info("Importing \(urls.count) \(playing ? "opened" : "dropped") item(s)", category: .content)
        let toast = MacToast.showImport(in: window)
        Task { [weak self] in
            async let files = PlaylistImporter.read(playlists)
            let outcome = await Library.shared.importFiles(
                from: music,
                progress: { toast.update($0) },
                decideReplacements: { [weak self] prompt in await ImportReplacementAlert.ask(prompt, in: self?.window) }
            )
            self?.isImporting = false
            toast.finish(reporting: outcome)
            if playing { Self.play(landedBy: outcome) }
            await MacPlaylistImport.finish(await files, after: outcome, in: self?.window)
            self?.importOpenedWhileImporting()
        }
        return true
    }

    private static func play(landedBy outcome: LibraryImportOutcome) {
        let tracks = OpenedMusic.tracks(landedBy: outcome, among: Library.shared.allTracks)
        guard !tracks.isEmpty else { return }
        MidgarLog.info("Playing \(tracks.count) opened song(s)", category: .content)
        AudioPlayer.shared.play(tracks, startingAt: 0)
    }

    private func importOpenedWhileImporting() {
        let waiting = openedWhileImporting
        openedWhileImporting = []
        importItems(waiting, playing: true)
    }

    /// Music the library plays is taken, and so are playlists; a format it does not play, or a zip, is taken too so the
    /// import can say why nothing came of it.
    private static func importsOrExplains(_ pathExtension: String) -> Bool {
        Library.audioExtensions.contains(pathExtension)
            || PlaylistFile.extensions.contains(pathExtension)
            || ImportPlan.recognizedAudioExtensions.contains(pathExtension)
            || ImportPlan.archiveExtensions.contains(pathExtension)
    }

    private func droppableURLs(from info: NSDraggingInfo) -> [URL] {
        let urls = info.draggingPasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL] ?? []
        return Self.importable(urls)
    }

    /// The folders and files among `urls` that an import takes or can at least explain.
    static func importable(_ urls: [URL]) -> [URL] {
        urls.filter { url in
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
                return false
            }
            return isDirectory.boolValue || Self.importsOrExplains(url.pathExtension.lowercased())
        }
    }
}
