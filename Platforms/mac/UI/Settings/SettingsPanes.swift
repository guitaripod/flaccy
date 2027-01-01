import AppKit
import MidgarBoardUI
import MidgarCore
import MidgarOffers
import AuthenticationServices
import Combine
import FlaccyCore
import MidgarPortal
import ServiceManagement
import UserNotifications

extension Notification.Name {
    static let flaccyMenuBarExtraSettingChanged = Notification.Name("flaccy.mac.menuBarExtraChanged")
}

/// The one deep link into System Settings the app ever needs: Flaccy's own
/// notification switch, for the recap and the trial reminders alike.
enum MacSystemSettings {
    static func openNotifications() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") else { return }
        NSWorkspace.shared.open(url)
    }
}

enum MenuBarExtraSetting {
    static let key = "flaccy.mac.menuBarExtra"

    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? true
    }

    static func set(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: key)
        NotificationCenter.default.post(name: .flaccyMenuBarExtraSettingChanged, object: nil)
    }
}

/// General: entitlement status, playback behavior, launch and menu-bar
/// preferences.
final class GeneralSettingsPane: SettingsPane {

    let planStage = MacPlanStageView()
    let unlockButton = NSButton(title: String(localized: "Get Lifetime…"), target: nil, action: nil)
    let restoreButton = NSButton(title: String(localized: "Restore Purchases"), target: nil, action: nil)
    let manageButton = NSButton(title: String(localized: "Manage Subscription…"), target: nil, action: nil)
    let passesButton = NSButton(title: "", target: nil, action: nil)
    let restoreSpinner = NSProgressIndicator()
    let remindersCheckbox = NSButton(checkboxWithTitle: String(localized: "Trial reminders"), target: nil, action: nil)
    let remindersExplanation = NSTextField(wrappingLabelWithString: "")
    let autoplayCheckbox = NSButton(checkboxWithTitle: String(localized: "Keep the music going when the queue ends"), target: nil, action: nil)
    let loginCheckbox = NSButton(checkboxWithTitle: String(localized: "Open Flaccy at login"), target: nil, action: nil)
    let menuBarCheckbox = NSButton(checkboxWithTitle: String(localized: "Show Flaccy in the menu bar"), target: nil, action: nil)
    let floatsCheckbox = NSButton(checkboxWithTitle: FloatingLyricsCopy.opensWhenLeaving, target: nil, action: nil)
    let clicksCheckbox = NSButton(checkboxWithTitle: FloatingLyricsCopy.letsClicksThrough, target: nil, action: nil)
    let groundSlider = NSSlider(value: 0.9, minValue: 0, maxValue: 1, target: nil, action: nil)
    let launchPopUp = NSPopUpButton()
    var isRestoring = false

    override func buildForm() {
        addMidgarEntry()
        formStack.addArrangedSubview(sectionLabel(String(localized: "Flaccy Lifetime")))
        addFullWidth(planStage)
        unlockButton.bezelStyle = .rounded
        unlockButton.target = self
        unlockButton.action = #selector(unlockTapped)
        restoreButton.bezelStyle = .rounded
        restoreButton.target = self
        restoreButton.action = #selector(restoreTapped)
        manageButton.bezelStyle = .rounded
        manageButton.target = self
        manageButton.action = #selector(manageTapped)
        passesButton.bezelStyle = .rounded
        passesButton.target = self
        passesButton.action = #selector(passesTapped)
        restoreSpinner.style = .spinning
        restoreSpinner.controlSize = .small
        restoreSpinner.isDisplayedWhenStopped = false
        addRow([unlockButton, passesButton, restoreButton, manageButton, restoreSpinner], spacing: 10)
        remindersCheckbox.target = self
        remindersCheckbox.action = #selector(remindersToggled)
        formStack.addArrangedSubview(remindersCheckbox)
        remindersExplanation.stringValue = PaywallCopy.reminderSummary
        remindersExplanation.font = .systemFont(ofSize: 11)
        remindersExplanation.textColor = .secondaryLabelColor
        addFullWidth(remindersExplanation)
        formStack.addArrangedSubview(separator())

        formStack.addArrangedSubview(sectionLabel(String(localized: "Playback")))
        autoplayCheckbox.target = self
        autoplayCheckbox.action = #selector(autoplayToggled)
        formStack.addArrangedSubview(autoplayCheckbox)
        addFullWidth(explanation(String(localized: "Gapless is exact on lossless files. MP3 and AAC files can keep tiny encoder gaps.")))
        formStack.addArrangedSubview(separator())

        addFloatingLyrics()
        formStack.addArrangedSubview(separator())

        formStack.addArrangedSubview(sectionLabel(String(localized: "System")))
        launchPopUp.addItems(withTitles: [HomeCopy.home, HomeCopy.whereYouLeftOff])
        launchPopUp.target = self
        launchPopUp.action = #selector(launchChoiceChanged)
        launchPopUp.setAccessibilityLabel(HomeCopy.openAtLaunch)
        let launchTitle = NSTextField(labelWithString: HomeCopy.openAtLaunch)
        launchTitle.font = .systemFont(ofSize: 13)
        let customizeHomeButton = NSButton(title: HomeCopy.customizeHomeMenu, target: self, action: #selector(customizeHomeTapped))
        customizeHomeButton.bezelStyle = .rounded
        addRow([launchTitle, launchPopUp], spacing: 8)
        formStack.addArrangedSubview(customizeHomeButton)
        loginCheckbox.target = self
        loginCheckbox.action = #selector(loginToggled)
        formStack.addArrangedSubview(loginCheckbox)
        menuBarCheckbox.target = self
        menuBarCheckbox.action = #selector(menuBarToggled)
        formStack.addArrangedSubview(menuBarCheckbox)
        addFullWidth(explanation(String(localized: "The menu bar player shows the current track with transport and love controls.")))
    }

    /// Whether the words float by themselves, and how much of what is behind them they leave to see and to click.
    private func addFloatingLyrics() {
        formStack.addArrangedSubview(sectionLabel(FloatingLyricsCopy.title))
        floatsCheckbox.target = self
        floatsCheckbox.action = #selector(floatsToggled)
        formStack.addArrangedSubview(floatsCheckbox)
        clicksCheckbox.target = self
        clicksCheckbox.action = #selector(clicksToggled)
        formStack.addArrangedSubview(clicksCheckbox)
        let groundTitle = NSTextField(labelWithString: FloatingLyricsCopy.ground)
        groundTitle.font = .systemFont(ofSize: 13)
        groundSlider.target = self
        groundSlider.action = #selector(groundMoved)
        groundSlider.setAccessibilityLabel(FloatingLyricsCopy.ground)
        groundSlider.widthAnchor.constraint(equalToConstant: 180).isActive = true
        addRow([groundTitle, groundSlider], spacing: 8)
        addFullWidth(explanation(FloatingLyricsCopy.macExplanation))
    }

    /// The window's own menu changes these too, while the pane may be open.
    @objc private func showFloatingLyrics() {
        floatsCheckbox.state = FloatingLyricsSetting.opensWhenLeaving ? .on : .off
        clicksCheckbox.state = FloatingLyricsSetting.letsClicksThrough ? .on : .off
        groundSlider.doubleValue = FloatingLyricsSetting.ground
    }

    @objc private func floatsToggled() {
        FloatingLyricsSetting.opensWhenLeaving = floatsCheckbox.state == .on
    }

    @objc private func clicksToggled() {
        FloatingLyricsSetting.letsClicksThrough = clicksCheckbox.state == .on
    }

    @objc private func groundMoved() {
        FloatingLyricsSetting.ground = groundSlider.doubleValue
    }

    /// The Midgar portal doorway and the cards to write to me and to rate the app under it sit above
    /// everything else in Settings, followed by the same rule that divides every
    /// other section.
    func addMidgarEntry() {
        let entry = MidgarEntryView(config: FlaccyMidgar.shared.portalConfig)
        addFullWidth(entry)
        entry.heightAnchor.constraint(equalToConstant: MidgarEntryView.preferredHeight).isActive = true
        addFullWidth(MidgarFeedbackView(appStoreID: FlaccyMidgar.appStoreID))
        formStack.addArrangedSubview(separator())
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        refreshEntitlement()
        autoplayCheckbox.state = AudioPlayer.shared.autoplaySimilarWhenQueueEnds ? .on : .off
        showFloatingLyrics()
        launchPopUp.selectItem(at: LaunchSectionSetting.choice() == .home ? 0 : 1)
        loginCheckbox.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menuBarCheckbox.state = MenuBarExtraSetting.isEnabled ? .on : .off
        NotificationCenter.default.addObserver(
            self, selector: #selector(showFloatingLyrics), name: FloatingLyricsSetting.didChange, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(entitlementChanged), name: PurchaseManager.stateDidChange, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(entitlementChanged), name: PurchaseManager.entitlementsDidLoad, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(entitlementChanged), name: MidgarPasses.didChange, object: nil
        )
        Task { [weak self] in
            await PurchaseManager.shared.loadOffersIfNeeded()
            await PurchaseManager.shared.loadLapsedOfferIfNeeded()
            self?.refreshEntitlement()
        }
    }

    override func viewWillDisappear() {
        super.viewWillDisappear()
        NotificationCenter.default.removeObserver(self)
    }

    @objc func customizeHomeTapped() {
        guard presentedViewControllers?.isEmpty ?? true else { return }
        presentAsSheet(MacHomeCustomizeViewController())
    }

    @objc func passesTapped() {
        MidgarPassDoor.present(from: self)
    }

    @objc func entitlementChanged() {
        refreshEntitlement()
    }

    func refreshEntitlement() {
        let manager = PurchaseManager.shared
        let state = manager.state
        planStage.show(
            state: state, sentence: PaywallCopy.settingsSentence(state: state, lifetime: manager.lifetimeOfferToPresent),
            subscriptionRenews: manager.renewsBesideLifetime
        )
        unlockButton.isHidden = !state.leavesAPlanToTake
        restoreButton.isHidden = state.isPurchased
        manageButton.isHidden = !state.isSubscription && !manager.renewsBesideLifetime
        passesButton.isHidden = !MidgarPassDoor.isOpen
        passesButton.title = [MidgarPassDoor.row.title, MidgarPassDoor.row.detail].compactMap { $0 }.joined(separator: ": ")
        refreshRemindersRow(state: state)
    }

    /// The reminders switch stays while a trial can still use it, and lingers
    /// after a purchase only as long as a `trial.*` request is still pending,
    /// so nothing can fire that the reader cannot see and turn off.
    func refreshRemindersRow(state: EntitlementState) {
        let scheduler = TrialReminderScheduler.shared
        remindersCheckbox.state = scheduler.isEnabled ? .on : .off
        guard state.isPurchased else {
            setRemindersRow(visible: true)
            return
        }
        Task { [weak self] in
            let pending = await scheduler.hasPendingRequests()
            self?.setRemindersRow(visible: pending)
        }
    }

    func setRemindersRow(visible: Bool) {
        remindersCheckbox.isHidden = !visible
        remindersExplanation.isHidden = !visible
    }

    @objc func unlockTapped() {
        PurchaseManager.shared.requestPaywall()
    }

    @objc func restoreTapped() {
        guard !isRestoring else { return }
        isRestoring = true
        restoreButton.isEnabled = false
        restoreSpinner.startAnimation(nil)
        Task { [weak self] in
            let outcome = await PurchaseManager.shared.restore()
            guard let self else { return }
            self.isRestoring = false
            self.restoreButton.isEnabled = true
            self.restoreSpinner.stopAnimation(nil)
            self.showRestoreOutcome(outcome)
        }
    }

    func showRestoreOutcome(_ outcome: PurchaseManager.RestoreOutcome) {
        switch outcome {
        case .restored:
            let lifetime = PurchaseManager.shared.state == .purchased(.lifetime)
            MacToast.show(
                lifetime ? String(localized: "You own Flaccy. Thank you.") : String(localized: "Purchase restored"),
                style: .success, in: view.window
            )
        case .nothingToRestore:
            MacToast.show(String(localized: "No previous purchase was found for this Apple Account."), style: .info, in: view.window)
        case .cancelled:
            break
        case .failed:
            MacToast.show(String(localized: "Couldn't reach the App Store. Check your connection and try again."), style: .error, in: view.window)
        }
    }

    @objc func manageTapped() {
        SubscriptionDoor.open()
    }

    /// A decision made here counts as the consent question answered, so the
    /// completed-play alert never asks someone who already chose in Settings.
    @objc func remindersToggled() {
        let scheduler = TrialReminderScheduler.shared
        scheduler.markAsked()
        guard remindersCheckbox.state == .on else {
            scheduler.disable()
            return
        }
        remindersCheckbox.isEnabled = false
        Task { [weak self] in
            let enabled = await scheduler.enable()
            guard let self else { return }
            self.remindersCheckbox.isEnabled = true
            guard !enabled else { return }
            self.remindersCheckbox.state = .off
            MacToast.show(PaywallCopy.notificationsOffHint, style: .info, in: self.view.window)
            MacSystemSettings.openNotifications()
        }
    }

    @objc func autoplayToggled() {
        AudioPlayer.shared.autoplaySimilarWhenQueueEnds = autoplayCheckbox.state == .on
    }

    @objc func loginToggled() {
        do {
            if loginCheckbox.state == .on {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            MidgarLog.error("Login item change failed: \(error.localizedDescription)", category: .general)
            loginCheckbox.state = SMAppService.mainApp.status == .enabled ? .on : .off
        }
    }

    @objc func launchChoiceChanged() {
        LaunchSectionSetting.setChoice(launchPopUp.indexOfSelectedItem == 0 ? .home : .whereYouLeftOff)
    }

    @objc func menuBarToggled() {
        MenuBarExtraSetting.set(menuBarCheckbox.state == .on)
    }
}
