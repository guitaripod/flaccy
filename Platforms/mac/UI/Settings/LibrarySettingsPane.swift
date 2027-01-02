import AppKit
import MidgarCore
import AuthenticationServices
import Combine
import FlaccyCore
import MidgarPortal
import ServiceManagement
import UserNotifications

/// Library: root folder, storage usage, rescan and AI re-analysis, the live
/// metadata job, and reveals.
final class LibrarySettingsPane: SettingsPane {
    private weak var analyzeNote: NSView?

    let rootLabel = NSTextField(labelWithString: "")
    lazy var offlineNote = explanation(String(localized: "Music folder unavailable — reconnect the drive or choose a new folder."))
    let overviewView = MacLibraryOverviewView()
    var overview = LibraryOverviewSummary.empty
    let storageLabel = NSTextField(labelWithString: String(localized: "Storage: …"))
    let rescanButton = NSButton(title: String(localized: "Rescan Library"), target: nil, action: nil)
    let analyzeButton = NSButton(title: String(localized: "Re-analyze with AI…"), target: nil, action: nil)
    let cleanLibraryCheckbox = NSButton(checkboxWithTitle: LibraryOrganizeCopy.cleanLibraryTitle, target: nil, action: nil)
    let cleanUpButton = NSButton(title: String(localized: "Clean Up Library…"), target: nil, action: nil)
    let activitySpinner = NSProgressIndicator()
    let activityLabel = NSTextField(labelWithString: "")
    let activityDetail = NSTextField(labelWithString: "")
    let activityBar = NSProgressIndicator()
    let metadataCountsLabel = NSTextField(labelWithString: "")
    let metadataStatusLabel = NSTextField(labelWithString: "")
    let tryAgainButton = NSButton(title: EnrichmentJobCopy.tryAgain, target: nil, action: nil)
    let appleMusicCheckbox = NSButton(checkboxWithTitle: String(localized: "Use Apple Music artwork"), target: nil, action: nil)
    let debutLabel = NSTextField(labelWithString: "")
    lazy var debutCaveat = explanation(LibraryDebutCopy.settingsCaveat)
    var isWorking = false
    var restingActivity = ""
    var wasJobActive = false
    var metadataRefresh: Task<Void, Never>?
    var knownAlbumCount = 0

    override func buildForm() {
        formStack.addArrangedSubview(sectionLabel(String(localized: "Music Folder")))
        rootLabel.font = .systemFont(ofSize: 12)
        rootLabel.lineBreakMode = .byTruncatingMiddle
        let changeButton = NSButton(title: String(localized: "Change…"), target: self, action: #selector(changeFolder))
        changeButton.bezelStyle = .rounded
        changeButton.controlSize = .small
        let resetButton = NSButton(title: String(localized: "Use Default"), target: self, action: #selector(resetFolder))
        resetButton.bezelStyle = .rounded
        resetButton.controlSize = .small
        addRow([rootLabel, changeButton, resetButton], spacing: 10)
        rootLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 300).isActive = true
        offlineNote.textColor = MacColors.words(in: .systemOrange)
        addFullWidth(offlineNote)
        addFullWidth(explanation(String(localized: "Flaccy indexes the folder in place — nothing is copied or moved. Files added to the folder appear automatically.")))
        formStack.addArrangedSubview(separator())

        formStack.addArrangedSubview(sectionLabel(String(localized: "Library")))
        storageLabel.font = .systemFont(ofSize: 13)
        overviewView.configure(overview)
        addFullWidth(overviewView)
        formStack.addArrangedSubview(storageLabel)

        rescanButton.bezelStyle = .rounded
        rescanButton.target = self
        rescanButton.action = #selector(rescanTapped)
        analyzeButton.bezelStyle = .rounded
        analyzeButton.target = self
        analyzeButton.action = #selector(analyzeTapped)
        analyzeButton.isHidden = !FlaccyModelRegion.modelsAvailable
        buildActivityRow()
        let analyzeNote = explanation(String(localized: "Re-analyze cleans up titles, artists and albums from file names with AI."))
        self.analyzeNote = analyzeNote
        addFullWidth(analyzeNote)
        formStack.addArrangedSubview(separator())

        buildMetadataGroup()

        formStack.addArrangedSubview(sectionLabel(String(localized: "Tidy Up")))
        cleanLibraryCheckbox.target = self
        cleanLibraryCheckbox.action = #selector(cleanLibraryToggled)
        cleanLibraryCheckbox.setAccessibilityIdentifier("settings.cleanLibrary")
        formStack.addArrangedSubview(cleanLibraryCheckbox)
        addFullWidth(explanation(LibraryOrganizeCopy.cleanLibraryFooter))
        cleanUpButton.bezelStyle = .rounded
        cleanUpButton.image = NSImage(systemSymbolName: "sparkles", accessibilityDescription: nil)
        cleanUpButton.imagePosition = .imageLeading
        cleanUpButton.target = self
        cleanUpButton.action = #selector(cleanUpTapped)
        addRow([cleanUpButton], spacing: 12)
        addFullWidth(explanation(String(localized: "Finds duplicate tracks and merges album editions. You\u{2019}ll see exactly what changes before anything happens; removed duplicates go to the Trash.")))
        let hiddenButton = NSButton(title: HiddenSongsCopy.titleMenu, target: self, action: #selector(hiddenSongsTapped))
        hiddenButton.bezelStyle = .rounded
        hiddenButton.image = NSImage(systemSymbolName: "eye.slash", accessibilityDescription: nil)
        hiddenButton.imagePosition = .imageLeading
        hiddenButton.setAccessibilityIdentifier("settings.hiddenSongs")
        addRow([hiddenButton], spacing: 12)
        addFullWidth(explanation(HiddenSongsCopy.footer))
        formStack.addArrangedSubview(separator())

        formStack.addArrangedSubview(sectionLabel(String(localized: "Remove")))
        let removeButton = NSButton(title: LocalMusicRemovalCopy.rowTitle, target: self, action: #selector(removeLocalMusicTapped))
        removeButton.bezelStyle = .rounded
        removeButton.image = NSImage(systemSymbolName: "trash", accessibilityDescription: nil)
        removeButton.imagePosition = .imageLeading
        removeButton.contentTintColor = .systemRed
        removeButton.setAccessibilityIdentifier("settings.removeLocalMusic")
        addRow([removeButton], spacing: 12)
        addFullWidth(explanation(LocalMusicRemovalCopy.rowFooter))
        formStack.addArrangedSubview(separator())

        formStack.addArrangedSubview(sectionLabel(String(localized: "Reveal")))
        let revealLibrary = NSButton(title: String(localized: "Show Library in Finder"), target: self, action: #selector(revealLibrary))
        revealLibrary.bezelStyle = .rounded
        let revealLogs = NSButton(title: String(localized: "Show Logs in Finder"), target: self, action: #selector(revealLogs))
        revealLogs.bezelStyle = .rounded
        addRow([revealLibrary, revealLogs], spacing: 10)
    }

    /// One row for whatever the library is doing right now: a determinate bar
    /// for the bounded disk work of a scan, and a spinner beside a countdown for
    /// the unbounded metadata job, which has no fraction to draw.
    func buildActivityRow() {
        activitySpinner.style = .spinning
        activitySpinner.controlSize = .small
        activitySpinner.isDisplayedWhenStopped = true
        activityLabel.font = .systemFont(ofSize: 12)
        activityLabel.textColor = .secondaryLabelColor
        activityDetail.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        activityDetail.textColor = .secondaryLabelColor
        activityBar.isIndeterminate = false
        activityBar.minValue = 0
        activityBar.maxValue = 1
        activityBar.controlSize = .small
        activityBar.setAccessibilityRole(.progressIndicator)
        activitySpinner.setAccessibilityRole(.progressIndicator)
        addRow([rescanButton, analyzeButton, activitySpinner, activityLabel, activityDetail], spacing: 10)
        addFullWidth(activityBar)
    }

    func buildMetadataGroup() {
        formStack.addArrangedSubview(sectionLabel(String(localized: "Metadata")))
        metadataCountsLabel.font = .systemFont(ofSize: 13)
        metadataStatusLabel.font = .systemFont(ofSize: 12)
        metadataStatusLabel.textColor = .secondaryLabelColor
        tryAgainButton.bezelStyle = .rounded
        tryAgainButton.controlSize = .small
        tryAgainButton.target = self
        tryAgainButton.action = #selector(tryAgainTapped)
        tryAgainButton.isEnabled = false
        addRow([metadataCountsLabel, tryAgainButton], spacing: 12)
        formStack.addArrangedSubview(metadataStatusLabel)
        addFullWidth(explanation(String(localized: "Re-fetch artwork and release dates for albums Flaccy gave up on.")))

        appleMusicCheckbox.target = self
        appleMusicCheckbox.action = #selector(appleMusicArtworkToggled)
        formStack.addArrangedSubview(appleMusicCheckbox)
        addFullWidth(explanation(String(localized: "Flaccy asks Apple Music for covers it can't find anywhere else. Turning this on asks for permission once.")))

        debutLabel.font = .systemFont(ofSize: 12)
        debutLabel.textColor = .secondaryLabelColor
        debutLabel.isHidden = true
        debutCaveat.isHidden = true
        formStack.addArrangedSubview(debutLabel)
        addFullWidth(debutCaveat)
        formStack.addArrangedSubview(separator())
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        refresh()
        refreshMetadata()
        renderActivity()
        cleanLibraryCheckbox.state = CleanLibrarySetting.isEnabled ? .on : .off
        appleMusicCheckbox.state = AppleMusicArtworkSetting.isEnabled ? .on : .off
        NotificationCenter.default.addObserver(
            self, selector: #selector(libraryChanged), name: Library.didUpdateNotification, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(modelRegionDidChange), name: FlaccyModelRegion.didChangeNotification, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(libraryChanged), name: LibraryRoot.didChange, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(scanProgressed), name: Library.progressDidChange, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(activityChanged), name: EnrichmentCoordinator.progressDidChange, object: nil
        )
    }

    @objc func cleanLibraryToggled() {
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        CleanLibrarySetting.set(cleanLibraryCheckbox.state == .on)
    }

    @objc func removeLocalMusicTapped() {
        presentAsSheet(RemoveLocalMusicPanelViewController())
    }

    @objc func hiddenSongsTapped() {
        presentAsSheet(HiddenSongsPanelViewController())
    }

    @objc func cleanUpTapped() {
        LibraryCleanup.run(in: view.window)
    }

    override func viewWillDisappear() {
        super.viewWillDisappear()
        NotificationCenter.default.removeObserver(self)
    }

    @objc func libraryChanged() {
        refresh()
        refreshMetadata()
    }

    /// The library posts scan progress from its background scan, so this entry carries no actor isolation (Swift 6
    /// traps a main-actor `@objc` entry the moment it runs elsewhere) and hops to the main queue.
    @objc nonisolated func scanProgressed() {
        DispatchQueue.main.async { [weak self] in self?.activityChanged() }
    }

    /// Both streams are re-read from their live sources rather than from the
    /// notification, so a delivery that arrives out of order can only ever
    /// repaint newer state. The job publishes four times a second at most, and
    /// the counts are read again every other time.
    @objc func activityChanged() {
        renderActivity()
        let isJobActive = EnrichmentCoordinator.shared.progress.isActive
        if (isJobActive || wasJobActive) && metadataRefresh == nil {
            metadataRefresh = Task { [weak self] in
                try? await Task.sleep(for: .seconds(0.5))
                self?.metadataRefresh = nil
                self?.refreshMetadata()
            }
        }
        wasJobActive = isJobActive
    }

    func refresh() {
        let offlinePath = LibraryRoot.shared.offlineFolderPath
        let path = offlinePath ?? LibraryRoot.current.path
        rootLabel.stringValue = path
        rootLabel.toolTip = path
        offlineNote.isHidden = offlinePath == nil
        refreshOverview()
        refreshStorage()
    }

    /// Reads the overview off the main thread and draws it once it lands.
    func refreshOverview() {
        let albums = Library.shared.albums
        Task { [weak self] in
            guard let summary = await LibraryOverviewSummary.load(albums: albums),
                  let self, summary != self.overview else { return }
            self.overview = summary
            self.overviewView.configure(summary)
        }
    }

    func renderActivity() {
        let load = Library.shared.loadProgress
        guard !load.isActive else {
            renderLoadActivity(load, fraction: Library.shared.loadFraction)
            return
        }
        let job = EnrichmentCoordinator.shared.progress
        guard job.isActive else {
            renderRestingActivity()
            return
        }
        renderJobActivity(job)
    }

    func renderLoadActivity(_ load: LibraryLoadProgress, fraction: Double) {
        activitySpinner.stopAnimation(nil)
        activitySpinner.isHidden = true
        activityLabel.stringValue = LibraryLoadPhaseCopy.headline(for: load.phase)
        activityDetail.stringValue = LibraryLoadPhaseCopy.detail(for: load)
        activityBar.isHidden = false
        activityBar.isIndeterminate = !load.isDeterminate
        if load.isDeterminate {
            activityBar.stopAnimation(nil)
            activityBar.doubleValue = min(1, max(0, fraction))
        } else {
            activityBar.startAnimation(nil)
        }
        activityBar.setAccessibilityValueDescription(
            LibraryLoadPhaseCopy.accessibilityValue(for: load, fraction: fraction)
        )
    }

    /// The job is counted, never measured: a spinner and a countdown, because
    /// the work behind it is unbounded and any bar drawn for it would be a lie.
    func renderJobActivity(_ job: EnrichmentJobProgress) {
        activityBar.stopAnimation(nil)
        activityBar.isHidden = true
        activitySpinner.isHidden = false
        switch job.activity {
        case .running:
            activitySpinner.startAnimation(nil)
            activityLabel.stringValue = EnrichmentJobCopy.headline(for: job.scope)
            activityDetail.stringValue = EnrichmentJobCopy.detail(remaining: job.remaining)
        case .waitingForNetwork, .dailyLimit, .serviceUnavailable:
            activitySpinner.stopAnimation(nil)
            let pause = EnrichmentJobCopy.pause(for: job)
            activityLabel.stringValue = pause.headline
            activityDetail.stringValue = pause.detail
        case .needsEntitlement:
            activitySpinner.stopAnimation(nil)
            activityLabel.stringValue = EnrichmentJobCopy.needsEntitlement
            activityDetail.stringValue = ""
        case .idle:
            renderRestingActivity()
            return
        }
        activitySpinner.setAccessibilityValueDescription(EnrichmentJobCopy.accessibilityValue(for: job))
    }

    func renderRestingActivity() {
        activitySpinner.stopAnimation(nil)
        activitySpinner.isHidden = true
        activityBar.stopAnimation(nil)
        activityBar.isHidden = true
        activityLabel.stringValue = restingActivity
        activityDetail.stringValue = ""
    }

    /// Reads the counts the job publishes from the database, for the launches
    /// where the job never runs at all — the tenth-launch case, where nothing is
    /// due and the pane still owes the reader an answer.
    func refreshMetadata() {
        let albumCount = Library.shared.albums.count
        Task.detached(priority: .utility) { [weak self] in
            let db = DatabaseManager.shared
            let scope = EnrichmentScope.album
            let inProgress = (try? db.countUnfinished(scope: scope)) ?? 0
            let gaveUp = (try? db.countExhausted(scope: scope)) ?? 0
            let debut = try? db.libraryDebut()
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.knownAlbumCount = albumCount
                self.applyMetadataCounts(inProgress: inProgress, gaveUp: gaveUp)
                self.applyDebutSummary(debut)
            }
        }
    }

    func applyMetadataCounts(inProgress: Int, gaveUp: Int) {
        let complete = max(0, knownAlbumCount - inProgress - gaveUp)
        metadataCountsLabel.stringValue = EnrichmentJobCopy.reportCounts(
            complete: complete, inProgress: inProgress, gaveUp: gaveUp
        )
        metadataStatusLabel.stringValue = EnrichmentJobCopy.settled(remaining: inProgress, gaveUp: gaveUp)
        tryAgainButton.isEnabled = gaveUp > 0
    }

    func applyDebutSummary(_ summary: LibraryDebutSummary?) {
        guard let summary else {
            debutLabel.isHidden = true
            debutCaveat.isHidden = true
            return
        }
        debutLabel.stringValue = LibraryDebutCopy.settingsSummary(
            builtOn: summary.completedAt,
            trackCount: summary.trackCount,
            aiCleanedTracks: summary.aiCleanedTracks
        )
        debutLabel.isHidden = false
        debutCaveat.isHidden = false
    }

    @objc func tryAgainTapped() {
        tryAgainButton.isEnabled = false
        Task { [weak self] in
            await EnrichmentCoordinator.shared.retryExhausted(scope: .album)
            self?.refreshMetadata()
        }
    }

    /// Turning the source on asks for permission the one time it is flipped;
    /// the checkbox reflects what was actually granted, not what was clicked.
    @objc func appleMusicArtworkToggled() {
        guard appleMusicCheckbox.state == .on else {
            AppleMusicArtworkSetting.set(false)
            return
        }
        appleMusicCheckbox.isEnabled = false
        Task { [weak self] in
            let granted = await MusicKitService.shared.enableArtworkSource()
            guard let self else { return }
            self.appleMusicCheckbox.isEnabled = true
            self.appleMusicCheckbox.state = granted ? .on : .off
            guard !granted else { return }
            MidgarLog.info("Apple Music artwork source declined", category: .content)
            MacToast.show(
                String(localized: "Flaccy needs Apple Music access to use its artwork."),
                style: .error, in: self.view.window
            )
        }
    }

    func refreshStorage() {
        guard !LibraryRoot.shared.isFallbackActive else {
            storageLabel.stringValue = String(localized: "Storage: …")
            return
        }
        let root = LibraryRoot.current
        Task.detached(priority: .utility) { [weak self] in
            let size = Self.folderSize(root)
            await MainActor.run { [weak self] in
                self?.storageLabel.stringValue = String(localized: "Storage: \(ByteCountFormatter.size(size))")
            }
        }
    }

    nonisolated static func folderSize(_ root: URL) -> Int64 {
        var total: Int64 = 0
        guard let enumerator = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: [.fileSizeKey], options: [.skipsHiddenFiles]
        ) else { return 0 }
        for case let fileURL as URL in enumerator {
            if let size = (try? fileURL.resourceValues(forKeys: [.fileSizeKey]))?.fileSize {
                total += Int64(size)
            }
        }
        return total
    }

    @objc func changeFolder() {
        guard let window = view.window else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = String(localized: "Use This Folder")
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try LibraryRoot.shared.chooseFolder(url)
                self?.refresh()
            } catch {
                MidgarLog.error("Bookmark creation failed: \(error.localizedDescription)", category: .content)
                MacToast.show(String(localized: "Couldn't use \u{201C}\(url.lastPathComponent)\u{201D} as your music folder — macOS wouldn't grant Flaccy lasting access: \(error.localizedDescription)"), style: .error, in: self?.view.window)
            }
        }
    }

    @objc func resetFolder() {
        LibraryRoot.shared.resetToDefault()
        refresh()
    }

    @objc func rescanTapped() {
        guard !isWorking else { return }
        runWork(label: String(localized: "Rescanning…")) {
            await Library.shared.reload()
        }
    }

    @objc private func modelRegionDidChange() {
        analyzeButton.isHidden = !FlaccyModelRegion.modelsAvailable
        analyzeNote?.isHidden = !FlaccyModelRegion.modelsAvailable
    }

    @objc func analyzeTapped() {
        guard FlaccyModelRegion.modelsAvailable, !isWorking, let window = view.window else { return }
        let alert = NSAlert()
        alert.messageText = String(localized: "Re-analyze Library with AI")
        alert.informativeText = String(localized: "This re-analyzes every track's metadata with AI and rewrites titles, artists, and album grouping in the database. It may take a few minutes for large libraries.")
        alert.addButton(withTitle: String(localized: "Re-analyze"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            self?.runWork(label: String(localized: "Re-analyzing with AI…")) {
                await Library.shared.resetAndReload()
            }
        }
    }

    /// Names the action until the first progress snapshot arrives; from then on
    /// the live row narrates the phases and counts instead of one fixed word.
    func runWork(label: String, _ work: @escaping () async -> Void) {
        isWorking = true
        rescanButton.isEnabled = false
        analyzeButton.isEnabled = false
        restingActivity = label
        renderActivity()
        Task { [weak self] in
            await work()
            guard let self else { return }
            self.isWorking = false
            self.rescanButton.isEnabled = true
            self.analyzeButton.isEnabled = true
            self.restingActivity = String(localized: "Done")
            self.renderActivity()
            self.refresh()
            self.refreshMetadata()
        }
    }

    @objc func revealLibrary() {
        NSWorkspace.shared.activateFileViewerSelecting([LibraryRoot.current])
    }

    @objc func revealLogs() {
        let logs = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Logs", isDirectory: true)
        NSWorkspace.shared.activateFileViewerSelecting([logs])
    }
}
