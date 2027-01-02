import AuthenticationServices
import MidgarCore
import FlaccyCore
import StoreKit
import MidgarPortal
import MidgarUI
import UIKit

extension SettingsViewController {

    func cell(for row: Row, at indexPath: IndexPath, in tableView: UITableView) -> UITableViewCell {
        if case .appearance(let current, let locked) = row {
            return appearanceCell(current: current, locked: locked, in: tableView, at: indexPath)
        }
        if case .midgarEntry = row {
            return tableView.dequeueReusableCell(withIdentifier: MidgarEntryCell.reuseID, for: indexPath)
        }
        if case .signalPath(let path) = row,
           let cell = tableView.dequeueReusableCell(withIdentifier: SignalPathCell.reuseID, for: indexPath) as? SignalPathCell {
            cell.configure(path)
            return cell
        }
        if case .libraryOverview(let overview) = row,
           let cell = tableView.dequeueReusableCell(withIdentifier: LibraryOverviewCell.reuseID, for: indexPath) as? LibraryOverviewCell {
            cell.configure(overview)
            return cell
        }
        if case .plan(let summary) = row,
           let cell = tableView.dequeueReusableCell(withIdentifier: SettingsPlanCell.reuseID, for: indexPath) as? SettingsPlanCell {
            cell.configure(summary)
            return cell
        }

        let cell = tableView.dequeueReusableCell(withIdentifier: Self.cellReuseIdentifier, for: indexPath)
        cell.accessoryType = .none
        cell.accessoryView = nil
        cell.selectionStyle = .default
        cell.accessibilityTraits = .button
        cell.accessibilityValue = nil
        cell.accessibilityHint = nil
        cell.accessibilityIdentifier = nil

        var content = Self.baseContent(for: row)

        switch row {
        case .appearance, .midgarEntry, .bugBoard, .plan, .signalPath, .libraryOverview:
            break

        case .guideCard(_, let title, let symbolName):
            content.image = RowIcon.image(systemName: symbolName, tint: .systemCyan)
            content.text = title
            cell.accessoryType = .disclosureIndicator
            cell.accessibilityLabel = title
            cell.accessibilityHint = String(localized: "Opens this card of the Listening Guide")

        case .listeningGuide:
            content.image = RowIcon.image(systemName: "book.fill", tint: .systemCyan)
            content.text = String(localized: "Listening Guide")
            cell.accessoryType = .disclosureIndicator
            cell.accessibilityLabel = String(localized: "Listening Guide")
            cell.accessibilityIdentifier = "settings.row.listeningGuide"

        case .songVolumes(let count):
            content.image = RowIcon.image(systemName: "speaker.wave.2.fill", tint: .systemOrange)
            content.text = String(localized: "Song Volumes")
            content.secondaryText = count == 0 ? String(localized: "None") : count.formatted()
            cell.accessoryType = .disclosureIndicator
            cell.accessibilityLabel = String(localized: "Song Volumes")
            cell.accessibilityValue = content.secondaryText
            cell.accessibilityIdentifier = "settings.row.songVolumes"

        case .soundCheck(let isOn, let detail):
            content.image = RowIcon.image(systemName: "waveform", tint: .systemTeal)
            content.text = SoundCheckCopy.title
            content.secondaryText = detail
            cell.selectionStyle = .none
            cell.accessoryView = makeSoundCheckSwitch(isOn: isOn)
            cell.accessibilityTraits = []
            cell.accessibilityIdentifier = "settings.row.soundCheck"

        case .theme(let name):
            content.image = RowIcon.image(systemName: "paintpalette.fill", tint: .systemIndigo)
            content.text = ThemeCopy.theme
            content.secondaryText = name
            cell.accessoryType = .disclosureIndicator
            cell.accessibilityLabel = ThemeCopy.theme
            cell.accessibilityValue = name
            cell.accessibilityIdentifier = "settings.row.theme"

        case .homeScreen(let visibleSections):
            content.image = RowIcon.image(systemName: "house.fill", tint: .systemOrange)
            content.text = String(localized: "Home Screen")
            content.secondaryText = String(localized: "\(visibleSections) sections")
            cell.accessoryType = .disclosureIndicator
            cell.accessibilityLabel = String(localized: "Home Screen")
            cell.accessibilityValue = content.secondaryText
            cell.accessibilityIdentifier = "settings.row.homeScreen"

        case .playerButtons(let isCustom):
            content.image = RowIcon.image(systemName: "circle.grid.3x3.fill", tint: .systemPink)
            content.text = String(localized: "Player Buttons")
            content.secondaryText = isCustom ? String(localized: "Reset") : String(localized: "Original Order")
            if isCustom {
                content.secondaryTextProperties.color = .tintColor
            } else {
                cell.selectionStyle = .none
            }
            cell.accessibilityLabel = String(localized: "Player Buttons")
            cell.accessibilityValue = isCustom ? String(localized: "Custom order") : String(localized: "Original Order")
            cell.accessibilityHint = isCustom ? String(localized: "Puts the buttons under Now Playing back in their original order") : nil

        case .scrobbled(let count):
            content.image = RowIcon.image(systemName: "chart.bar.fill", tint: .systemRed)
            content.text = String(localized: "Plays")
            content.secondaryText = count.formatted()
            cell.selectionStyle = .none
            cell.accessibilityTraits = .staticText
            cell.accessibilityLabel = String(localized: "Plays")
            cell.accessibilityValue = content.secondaryText

        case .page(let page, let value):
            content.image = RowIcon.image(systemName: page.symbolName, tint: page.tint)
            content.text = page.title
            content.secondaryText = value
            cell.accessoryType = .disclosureIndicator
            cell.accessibilityLabel = page.title
            cell.accessibilityValue = value
            cell.accessibilityIdentifier = page.accessibilityIdentifier

        case .version(let version):
            content.text = String(localized: "Version")
            content.secondaryText = version
            cell.selectionStyle = .none
            cell.accessibilityTraits = .staticText
            cell.accessibilityLabel = String(localized: "Version")
            cell.accessibilityValue = version

        case .usageCounts(let status):
            content.image = RowIcon.image(systemName: "chart.bar.fill", tint: .systemIndigo)
            content.text = MidgarUsageCounts.title
            content.secondaryText = status
            cell.accessoryType = .disclosureIndicator
            cell.accessibilityLabel = MidgarUsageCounts.title
            cell.accessibilityValue = status
            cell.accessibilityIdentifier = "settings.usageCounts"

        case .privacyPolicy:
            content.image = RowIcon.image(systemName: "hand.raised.fill", tint: .systemBlue)
            content.text = String(localized: "Privacy Policy")
            cell.accessoryType = .disclosureIndicator
            cell.accessibilityLabel = String(localized: "Privacy Policy")

        case .termsOfUse:
            content.image = RowIcon.image(systemName: "doc.text.fill", tint: .systemGray)
            content.text = String(localized: "Terms of Use")
            cell.accessoryType = .disclosureIndicator
            cell.accessibilityLabel = String(localized: "Terms of Use")

        case .rate:
            let rate = MidgarSettingsRow.rate(appStoreID: FlaccyMidgar.appStoreID)
            content.image = RowIcon.image(systemName: "star.fill", tint: .systemYellow)
            content.text = rate.title
            cell.accessoryType = .disclosureIndicator
            cell.accessibilityLabel = rate.title

        case .trialReminders(let enabled):
            content.image = RowIcon.image(systemName: "bell.badge.fill", tint: .systemOrange)
            content.text = String(localized: "Trial reminders")
            cell.selectionStyle = .none
            cell.accessoryView = makeTrialRemindersSwitch(isEnabled: enabled)
            cell.accessibilityTraits = []
            cell.accessibilityLabel = String(localized: "Trial reminders")
            cell.accessibilityIdentifier = "settings.row.trialReminders"

        case .lastFMAccount(let username):
            content.image = RowIcon.image(systemName: "dot.radiowaves.left.and.right", tint: .systemRed)
            if let username {
                content.text = String(localized: "Last.fm Account")
                content.secondaryText = username
                cell.accessoryType = .disclosureIndicator
                cell.accessibilityHint = String(localized: "Shows account options")
            } else {
                content.text = String(localized: "Connect to Last.fm")
                cell.accessoryType = .disclosureIndicator
                cell.accessibilityHint = String(localized: "Signs in to Last.fm to scrobble your listens")
            }
            cell.accessibilityLabel = content.text
            cell.accessibilityValue = content.secondaryText

        case .pendingScrobbles(let count):
            content.image = RowIcon.image(systemName: "clock.arrow.circlepath", tint: .systemOrange)
            content.text = String(localized: "Retry Pending Scrobbles")
            content.secondaryText = count.formatted()
            content.textProperties.color = .tintColor
            cell.accessibilityLabel = String(localized: "Retry pending scrobbles")
            cell.accessibilityValue = String(localized: "\(count) pending scrobbles")

        case .historySync:
            let status = ListenHistorySync.shared.status
            content.image = RowIcon.image(systemName: "arrow.triangle.2.circlepath", tint: .systemPink)
            content.text = String(localized: "History Sync")
            content.secondaryText = status.summary
            cell.accessibilityLabel = String(localized: "History Sync")
            cell.accessibilityValue = status.summary
            if status.isBusy {
                cell.accessoryView = makeSpinnerAccessory()
                cell.selectionStyle = .none
            } else {
                cell.accessibilityHint = String(localized: "Syncs your Last.fm listening history now")
            }

        case .yearInMusic:
            content.image = RowIcon.image(systemName: "sparkles", tint: .systemIndigo)
            content.text = String(localized: "Year in Music")
            cell.accessoryType = .disclosureIndicator
            cell.accessibilityLabel = String(localized: "Year in Music")
            cell.accessibilityHint = String(localized: "Shows your yearly listening recap with shareable story cards")
            cell.accessibilityIdentifier = "settings.row.yearInMusic"

        case .recapNotifications(let frequency):
            content.image = RowIcon.image(systemName: "bell.badge.fill", tint: .systemRed)
            content.text = String(localized: "Recap Notifications")
            content.secondaryText = frequency
            cell.accessoryType = .disclosureIndicator
            cell.accessibilityLabel = String(localized: "Recap Notifications")
            cell.accessibilityValue = frequency
            cell.accessibilityHint = String(localized: "Chooses how often flaccy reminds you about your recap")

        case .equalizer(let summary):
            content.image = RowIcon.image(systemName: "slider.vertical.3", tint: .systemPink)
            content.text = EqualizerCopy.title
            content.secondaryText = summary
            cell.accessoryType = .disclosureIndicator
            cell.accessibilityLabel = EqualizerCopy.title
            cell.accessibilityValue = summary
            cell.accessibilityHint = String(localized: "Shapes the sound with a response curve and presets")
            cell.accessibilityIdentifier = "settings.row.equalizer"

        case .gaplessPlayback:
            content.image = RowIcon.image(systemName: "infinity", tint: .systemPurple)
            content.text = String(localized: "Gapless Playback")
            content.secondaryText = String(localized: "Always on")
            cell.selectionStyle = .none
            cell.accessibilityLabel = String(localized: "Gapless Playback")
            cell.accessibilityValue = String(localized: "Always on")
            cell.accessibilityTraits = []

        case .autoplaySimilar:
            content.image = RowIcon.image(systemName: "infinity.circle", tint: .systemPink)
            content.text = String(localized: "Autoplay Similar")
            cell.selectionStyle = .none
            cell.accessoryView = makeAutoplaySwitch()
            cell.accessibilityTraits = []

        case .interruptionResume(let choice):
            content.image = RowIcon.image(systemName: "arrow.uturn.forward", tint: .systemGreen)
            content.text = InterruptionCopy.title
            cell.selectionStyle = .none
            cell.accessibilityTraits = []
            cell.accessoryView = makeInterruptionResumeButton(selected: choice)
            cell.accessibilityIdentifier = "settings.row.interruptionResume"

        case .playerEffect(let effect):
            content.image = RowIcon.image(systemName: "water.waves", tint: .systemTeal)
            content.text = PlayerEffectCopy.title
            cell.selectionStyle = .none
            cell.accessoryView = makePlayerEffectButton(selected: effect)
            cell.accessibilityTraits = []
            cell.accessibilityIdentifier = "settings.row.playerEffect"

        case .playerEffectsBeta:
            content.image = RowIcon.image(systemName: "flask.fill", tint: .systemIndigo)
            content.text = PlayerEffectCopy.about
            cell.accessoryView = makeBadgeAndChevron(.beta())
            cell.accessibilityLabel = PlayerEffectCopy.about
            cell.accessibilityIdentifier = "settings.row.playerEffectsBeta"

        case .floatsWhenLeaving:
            content.image = RowIcon.image(systemName: "pip", tint: .systemIndigo)
            content.text = FloatingLyricsCopy.opensWhenLeaving
            cell.selectionStyle = .none
            cell.accessoryView = makeFloatsWhenLeavingSwitch()
            cell.accessibilityTraits = []
            cell.accessibilityIdentifier = "settings.row.floatsWhenLeaving"

        case .libraryRadio:
            content.image = RowIcon.image(systemName: "dot.radiowaves.left.and.right", tint: .systemOrange)
            content.text = String(localized: "Library Radio")
            content.textProperties.color = .tintColor
            cell.accessibilityLabel = String(localized: "Library Radio")
            cell.accessibilityHint = String(localized: "Plays a station from your most-played tracks")

        case .crateDig:
            content.image = RowIcon.image(systemName: "opticaldisc.fill", tint: .systemIndigo)
            content.text = String(localized: "Crate Dig")
            content.textProperties.color = .tintColor
            cell.accessibilityLabel = String(localized: "Crate Dig")
            cell.accessibilityHint = String(localized: "Plays deep cuts from albums you already love")

        case .watchSync(let syncedCount, let profile):
            content.image = RowIcon.image(systemName: "applewatch", tint: .systemGray)
            content.text = String(localized: "Apple Watch")
            content.secondaryText = syncedCount > 0 ? [syncedCount.formatted(), profile.displayName].joinedByDots() : profile.displayName
            cell.accessoryType = .disclosureIndicator
            cell.accessibilityLabel = String(localized: "Apple Watch")
            cell.accessibilityIdentifier = "settings.row.watch"
            let spoken = [syncedCount > 0 ? String(localized: "\(syncedCount) tracks synced") : nil, profile.displayName]
            cell.accessibilityValue = spoken.compactMap { $0 }.joined(separator: ", ")

        case .importFiles:
            content.image = RowIcon.image(systemName: "square.and.arrow.down", tint: .systemGreen)
            content.text = String(localized: "Import Files")
            content.textProperties.color = .tintColor
            cell.accessibilityLabel = String(localized: "Import Files")
            cell.accessibilityHint = String(localized: "Opens the file browser to add music")

        case .rescanLibrary:
            content.image = RowIcon.image(systemName: "arrow.clockwise", tint: .systemIndigo)
            if isRescanning {
                content.text = String(localized: "Rescanning Library")
                content.textProperties.color = .flaccySecondaryLabel
                cell.accessoryView = makeSpinnerAccessory()
                cell.selectionStyle = .none
                cell.accessibilityLabel = String(localized: "Rescanning Library")
            } else {
                content.text = String(localized: "Rescan Library")
                content.textProperties.color = .tintColor
                cell.accessibilityLabel = String(localized: "Rescan Library")
                cell.accessibilityHint = String(localized: "Re-analyzes all tracks")
            }

        case .cleanLibrary:
            content.image = RowIcon.image(systemName: "sparkles", tint: .systemTeal)
            content.text = LibraryOrganizeCopy.cleanLibraryTitle
            cell.selectionStyle = .none
            cell.accessibilityTraits = .none
            cell.accessoryView = makeCleanLibrarySwitch()
            cell.accessibilityLabel = LibraryOrganizeCopy.cleanLibraryTitle
            cell.accessibilityHint = LibraryOrganizeCopy.cleanLibraryHint

        case .hiddenSongs(let count):
            content.image = RowIcon.image(systemName: "eye.slash.fill", tint: .systemIndigo)
            content.text = HiddenSongsCopy.title
            content.secondaryText = count == 0 ? String(localized: "None") : count.formatted()
            cell.accessoryType = .disclosureIndicator
            cell.accessibilityLabel = HiddenSongsCopy.title
            cell.accessibilityValue = content.secondaryText
            cell.accessibilityIdentifier = "settings.row.hiddenSongs"

        case .metadataReport(let complete, let gaveUp):
            content.image = RowIcon.image(systemName: "tag.fill", tint: .systemBlue)
            content.text = String(localized: "Metadata")
            content.secondaryText = EnrichmentJobCopy.reportCounts(
                complete: complete, inProgress: metadataViewModel.counts.inProgress, gaveUp: gaveUp
            )
            cell.accessoryType = .disclosureIndicator
            cell.accessibilityLabel = String(localized: "Metadata")
            cell.accessibilityValue = content.secondaryText
            cell.accessibilityIdentifier = "settings.row.metadata"

        case .findMissingArtwork(let count):
            content.image = RowIcon.image(systemName: "photo.on.rectangle.angled", tint: .systemPink)
            content.text = EnrichmentJobCopy.findMissingArtwork
            content.secondaryText = EnrichmentJobCopy.detail(remaining: count)
            content.textProperties.color = .tintColor
            cell.accessibilityLabel = EnrichmentJobCopy.findMissingArtwork
            cell.accessibilityValue = content.secondaryText

        case .appleMusicArtwork(let isEnabled):
            content.image = RowIcon.image(systemName: "music.note", tint: .systemRed)
            content.text = String(localized: "Use Apple Music artwork")
            cell.selectionStyle = .none
            cell.accessibilityTraits = []
            cell.accessoryView = makeAppleMusicArtworkSwitch(isEnabled: isEnabled)
            cell.accessibilityLabel = String(localized: "Use Apple Music artwork")

        case .libraryDebutSummary:
            content.image = RowIcon.image(systemName: "checkmark.seal.fill", tint: .systemGreen)
            content.text = LibraryDebutCopy.cardTitle
            content.secondaryText = libraryDebut.map {
                LibraryDebutCopy.settingsSummary(
                    builtOn: $0.completedAt, trackCount: $0.trackCount, aiCleanedTracks: $0.aiCleanedTracks
                )
            }
            cell.selectionStyle = .none
            cell.accessibilityTraits = .staticText
            cell.accessibilityLabel = LibraryDebutCopy.cardTitle
            cell.accessibilityValue = content.secondaryText

        case .libraryStats(let albums, let tracks):
            content.image = RowIcon.image(systemName: "chart.bar.fill", tint: .systemTeal)
            content.text = String(localized: "Library")
            content.secondaryText = String(localized: "\(albums) albums, \(tracks) tracks")
            cell.selectionStyle = .none
            cell.accessibilityTraits = .staticText
            cell.accessibilityLabel = String(localized: "Library")
            cell.accessibilityValue = content.secondaryText

        case .server, .addFlaccyServer, .addServer, .downloadQuality, .cacheLimit, .cacheUsage, .clearCache, .removeDownloads:
            configureServerRow(row, cell: cell, content: &content)

        case .storage(let used):
            content.image = RowIcon.image(systemName: "internaldrive.fill", tint: .systemGray)
            content.text = String(localized: "Storage Used")
            content.secondaryText = used
            cell.selectionStyle = .none
            cell.accessibilityTraits = .staticText
            cell.accessibilityLabel = String(localized: "Storage Used")
            cell.accessibilityValue = used

        case .removeLocalMusic:
            content.image = RowIcon.image(systemName: "trash.fill", tint: .systemRed)
            content.text = LocalMusicRemovalCopy.rowTitle
            content.textProperties.color = .systemRed
            cell.accessibilityLabel = LocalMusicRemovalCopy.title
            cell.accessibilityIdentifier = "settings.row.removeLocalMusic"
        }

        if isSelectable(row) {
            cell.contentView.highlightsUnderPointer(cornerRadius: 12)
        } else {
            cell.contentView.hoverStyle = nil
        }
        cell.contentConfiguration = content
        return cell
    }

    /// Rows whose secondary text is a sentence rather than a value get the
    /// subtitle layout, because a trailing value cell truncates the counts to
    /// nothing on a phone.
    static func baseContent(for row: Row) -> UIListContentConfiguration {
        var content: UIListContentConfiguration
        switch row {
        case .metadataReport, .libraryDebutSummary, .server, .soundCheck:
            content = .subtitleCell()
            content.secondaryTextProperties.font = .preferredFont(forTextStyle: .footnote)
            content.secondaryTextProperties.numberOfLines = 0
        default:
            content = .valueCell()
            content.secondaryTextProperties.font = .preferredFont(forTextStyle: .body)
        }
        content.textProperties.font = .preferredFont(forTextStyle: .body)
        content.textProperties.adjustsFontForContentSizeCategory = true
        content.secondaryTextProperties.adjustsFontForContentSizeCategory = true
        content.secondaryTextProperties.color = .flaccySecondaryLabel
        content.imageProperties.maximumSize = CGSize(width: RowIcon.side, height: RowIcon.side)
        return content
    }

    /// The light and dark switch. A theme drawn for one mode shows that mode
    /// and holds it, and the footer under the row says which theme does.
    func appearanceCell(
        current: AppAppearance, locked: Bool, in tableView: UITableView, at indexPath: IndexPath
    ) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: AppearanceCell.reuseID, for: indexPath) as! AppearanceCell
        let held: AppAppearance = AppTheme.shared.look.appearance == .light ? .light : .dark
        cell.configure(selected: locked ? held : current, locked: locked)
        cell.onChange = { [weak self] appearance in
            guard let self else { return }
            self.selectionFeedback.selectionChanged()
            AppAppearance.current = appearance
            AppearanceApplier.apply(appearance, animated: true)
            MidgarLog.info("Appearance set to \(appearance.displayName)", category: .ui)
        }
        return cell
    }
}
