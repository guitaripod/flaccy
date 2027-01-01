import AuthenticationServices
import MidgarCore
import FlaccyCore
import StoreKit
import MidgarPortal
import UIKit

extension SettingsViewController {

    func makeSpinnerAccessory() -> UIActivityIndicatorView {
        let spinner = UIActivityIndicatorView(style: .medium)
        spinner.startAnimating()
        return spinner
    }

    func makeCleanLibrarySwitch() -> UISwitch {
        let toggle = UISwitch()
        toggle.isOn = CleanLibrarySetting.isEnabled
        toggle.accessibilityLabel = LibraryOrganizeCopy.cleanLibraryTitle
        toggle.accessibilityIdentifier = "settings.cleanLibrary"
        toggle.addAction(UIAction { [weak self] action in
            guard let toggle = action.sender as? UISwitch else { return }
            self?.selectionFeedback.selectionChanged()
            CleanLibrarySetting.set(toggle.isOn)
        }, for: .valueChanged)
        return toggle
    }

    /// Turning it on asks Apple Music for permission exactly once. A refusal
    /// snaps the switch back rather than leaving a setting on that the system
    /// will silently ignore.
    func makeAppleMusicArtworkSwitch(isEnabled: Bool) -> UISwitch {
        let toggle = UISwitch()
        toggle.isOn = isEnabled
        toggle.accessibilityLabel = String(localized: "Use Apple Music artwork")
        toggle.addAction(UIAction { [weak self] action in
            guard let toggle = action.sender as? UISwitch else { return }
            self?.selectionFeedback.selectionChanged()
            self?.setAppleMusicArtwork(enabled: toggle.isOn, toggle: toggle)
        }, for: .valueChanged)
        return toggle
    }

    func setAppleMusicArtwork(enabled: Bool, toggle: UISwitch) {
        guard enabled else {
            AppleMusicArtworkSetting.set(false)
            return
        }
        toggle.isEnabled = false
        Task { [weak self] in
            let granted = await MusicKitService.shared.enableArtworkSource()
            toggle.isEnabled = true
            toggle.setOn(granted, animated: true)
            guard let self else { return }
            if granted {
                await EnrichmentCoordinator.shared.resume()
            } else {
                self.notificationFeedback.notificationOccurred(.warning)
                MidgarLog.info("Apple Music artwork declined", category: .content)
            }
            self.applySnapshot(animated: false)
        }
    }

    /// Turning reminders on asks the system once; a refusal snaps the switch
    /// back and points at the one place that can change the answer.
    func makeTrialRemindersSwitch(isEnabled: Bool) -> UISwitch {
        let toggle = UISwitch()
        toggle.isOn = isEnabled
        toggle.accessibilityLabel = String(localized: "Trial reminders")
        toggle.addAction(UIAction { [weak self] action in
            guard let toggle = action.sender as? UISwitch else { return }
            self?.selectionFeedback.selectionChanged()
            self?.setTrialReminders(enabled: toggle.isOn, toggle: toggle)
        }, for: .valueChanged)
        return toggle
    }

    func setTrialReminders(enabled: Bool, toggle: UISwitch) {
        let scheduler = TrialReminderScheduler.shared
        scheduler.markAsked()
        guard enabled else {
            scheduler.disable()
            refreshTrialSectionVisibility()
            return
        }
        toggle.isEnabled = false
        Task { [weak self] in
            let granted = await scheduler.enable()
            toggle.isEnabled = true
            toggle.setOn(granted, animated: true)
            guard let self else { return }
            if !granted {
                self.notificationFeedback.notificationOccurred(.warning)
                ToastView.show(String(localized: "Turn on notifications for Flaccy in Settings"), in: self.presenter.view, style: .info)
            }
            self.refreshTrialSectionVisibility()
        }
    }

    func makeFloatsWhenLeavingSwitch() -> UISwitch {
        let toggle = UISwitch()
        toggle.isOn = FloatingLyricsSetting.opensWhenLeaving
        toggle.accessibilityLabel = FloatingLyricsCopy.opensWhenLeaving
        toggle.addAction(UIAction { [weak self] action in
            guard let toggle = action.sender as? UISwitch else { return }
            self?.selectionFeedback.selectionChanged()
            FloatingLyricsSetting.opensWhenLeaving = toggle.isOn
        }, for: .valueChanged)
        return toggle
    }

    func makeAutoplaySwitch() -> UISwitch {
        let toggle = UISwitch()
        toggle.isOn = AudioPlayer.shared.autoplaySimilarWhenQueueEnds
        toggle.accessibilityLabel = String(localized: "Autoplay Similar")
        toggle.accessibilityHint = String(localized: "Keeps a similar-music station going when the queue ends")
        toggle.addAction(UIAction { [weak self] action in
            guard let toggle = action.sender as? UISwitch else { return }
            self?.selectionFeedback.selectionChanged()
            AudioPlayer.shared.autoplaySimilarWhenQueueEnds = toggle.isOn
        }, for: .valueChanged)
        return toggle
    }

    /// A pull-down of what happens after another app took the sound, each with when it plays again.
    func makePlayerEffectButton(selected: PlayerEffect?) -> UIView {
        makePullDown(
            title: PlayerEffectCopy.name(selected), for: PlayerEffectCopy.title,
            menu: UIMenu(children: PlayerEffectSetting.makeChoices()), identifier: "settings.playerEffect"
        )
    }

    func makeInterruptionResumeButton(selected: InterruptionResume) -> UIView {
        let menu = UIMenu(children: InterruptionResume.allCases.map { choice in
            UIAction(
                title: InterruptionCopy.name(choice),
                subtitle: InterruptionCopy.detail(choice),
                state: choice == selected ? .on : .off
            ) { [weak self] _ in
                guard let self else { return }
                self.selectionFeedback.selectionChanged()
                AudioPlayer.shared.interruptionResume = choice
                self.applySnapshot(animated: false)
            }
        })
        return makePullDown(
            title: InterruptionCopy.name(selected), for: InterruptionCopy.title, menu: menu, identifier: "settings.interruptionResume"
        )
    }

    /// The button at the end of a row that says what is chosen and opens the menu of choices.
    private func makePullDown(title: String, for setting: String, menu: UIMenu, identifier: String) -> UIButton {
        var configuration = UIButton.Configuration.plain()
        configuration.title = title
        configuration.image = UIImage(systemName: "chevron.up.chevron.down")
        configuration.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        configuration.imagePlacement = .trailing
        configuration.imagePadding = 4
        configuration.baseForegroundColor = .flaccySecondaryLabel
        configuration.sitFlush(vertical: 6)
        let button = UIButton(configuration: configuration)
        button.menu = menu
        button.showsMenuAsPrimaryAction = true
        button.accessibilityLabel = setting
        button.accessibilityValue = title
        button.accessibilityIdentifier = identifier
        button.fitToPullDownTitle()
        return button
    }

    func makeVersionFooter() -> UIView {
        let info = Bundle.main.infoDictionary
        let name = info?["CFBundleDisplayName"] as? String
            ?? info?["CFBundleName"] as? String
            ?? "flaccy"
        let version = info?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = info?["CFBundleVersion"] as? String ?? "1"

        let nameLabel = UILabel()
        nameLabel.text = name
        nameLabel.font = UIFontMetrics(forTextStyle: .footnote)
            .scaledFont(for: .systemFont(ofSize: 13, weight: .semibold))
        nameLabel.adjustsFontForContentSizeCategory = true
        nameLabel.textColor = .flaccySecondaryLabel
        nameLabel.textAlignment = .center

        let versionLabel = UILabel()
        versionLabel.text = String(localized: "Version \(version) (\(build))")
        versionLabel.font = .preferredFont(forTextStyle: .footnote)
        versionLabel.adjustsFontForContentSizeCategory = true
        versionLabel.textColor = .flaccySecondaryLabel
        versionLabel.textAlignment = .center

        let stack = UIStackView(arrangedSubviews: [nameLabel, versionLabel])
        stack.axis = .vertical
        stack.spacing = 2
        stack.alignment = .center
        stack.isLayoutMarginsRelativeArrangement = true
        stack.layoutMargins = UIEdgeInsets(top: 20, left: 16, bottom: 24, right: 16)
        stack.isAccessibilityElement = true
        stack.accessibilityLabel = String(localized: "\(name), version \(version), build \(build)")

        let width = view.bounds.width
        let size = stack.systemLayoutSizeFitting(
            CGSize(width: width, height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel
        )
        stack.frame = CGRect(origin: .zero, size: CGSize(width: width, height: size.height))
        return stack
    }

    func lastFMFooter() -> String? {
        if LastFMService.shared.isAuthenticated {
            return nil
        }
        return String(localized: "Optional. Scrobble your plays and bring your Last.fm history into Recap.")
    }
}
