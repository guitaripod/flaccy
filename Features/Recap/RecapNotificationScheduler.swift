import UIKit
import MidgarCore
import UserNotifications

enum RecapNotificationFrequency: String, CaseIterable {
    case off
    case weekly
    case monthly

    var displayName: String {
        switch self {
        case .off: String(localized: "Off")
        case .weekly: String(localized: "Weekly")
        case .monthly: String(localized: "Monthly")
        }
    }
}

/// Schedules rich local Recap notifications from on-device play history. Content
/// is regenerated with fresh stats every time the app becomes active, so the
/// next pending notification always carries a current teaser and story-card
/// attachment. The annual Year in Music drop is scheduled alongside whichever
/// periodic cadence the user picks.
final class RecapNotificationScheduler {

    static let shared = RecapNotificationScheduler()

    static let destinationUserInfoKey = "recap.destination"
    static let yearInMusicDestination = "yearInMusic"

    private static let frequencyKey = "recap.notificationFrequency"
    private static let hourKey = "recap.notificationHour"
    private static let minuteKey = "recap.notificationMinute"
    private static let weekdayKey = "recap.notificationWeekday"
    private static let monthDayKey = "recap.notificationMonthDay"
    private static let lastRefreshKey = "recap.lastScheduleRefresh"
    private static let periodicIdentifier = "recap.periodic"
    private static let yearlyIdentifier = "recap.yearly"
    private static let testIdentifier = "recap.test"
    private static let refreshInterval: TimeInterval = 6 * 3600

    private let center = UNUserNotificationCenter.current()

    private init() {}

    var frequency: RecapNotificationFrequency {
        RecapNotificationFrequency(rawValue: UserDefaults.standard.string(forKey: Self.frequencyKey) ?? "") ?? .off
    }

    var deliveryHour: Int {
        get { UserDefaults.standard.object(forKey: Self.hourKey) as? Int ?? 19 }
        set { UserDefaults.standard.set(newValue, forKey: Self.hourKey) }
    }

    var deliveryMinute: Int {
        get { UserDefaults.standard.object(forKey: Self.minuteKey) as? Int ?? 0 }
        set { UserDefaults.standard.set(newValue, forKey: Self.minuteKey) }
    }

    /// 1 = Sunday … 7 = Saturday, matching `Calendar` weekday numbering.
    var weeklyWeekday: Int {
        get { UserDefaults.standard.object(forKey: Self.weekdayKey) as? Int ?? 1 }
        set { UserDefaults.standard.set(newValue, forKey: Self.weekdayKey) }
    }

    var monthlyDay: Int {
        get { UserDefaults.standard.object(forKey: Self.monthDayKey) as? Int ?? 1 }
        set { UserDefaults.standard.set(newValue, forKey: Self.monthDayKey) }
    }

    func nextDeliveryDate() -> Date? {
        nextPeriodicDate(frequency: frequency)
    }

    func nextYearlyDeliveryDate() -> Date? {
        let calendar = Calendar.current
        let now = Date()
        var components = DateComponents(month: 12, day: 1, hour: 17)
        components.year = calendar.component(.year, from: now)
        guard var fireDate = calendar.date(from: components) else { return nil }
        if fireDate <= now {
            components.year = (components.year ?? 0) + 1
            guard let next = calendar.date(from: components) else { return nil }
            fireDate = next
        }
        return fireDate
    }

    func authorizationStatus() async -> UNAuthorizationStatus {
        await center.notificationSettings().authorizationStatus
    }

    /// The exact title/body the next periodic notification would carry — used
    /// by the settings page to show a live preview.
    func previewContent() async -> (title: String, body: String) {
        await periodicPieces(frequency: frequency == .off ? .weekly : frequency)
    }

    /// Fires the real periodic notification a few seconds from now so the user
    /// can see exactly what they signed up for.
    func sendTestNotification() async -> Bool {
        let granted: Bool
        do {
            granted = try await center.requestAuthorization(options: [.alert, .sound, .badge])
        } catch {
            granted = false
        }
        guard granted else { return false }

        let content = UNMutableNotificationContent()
        let pieces = await previewContent()
        content.title = pieces.title
        content.body = pieces.body
        content.sound = .default
        content.userInfo = [Self.destinationUserInfoKey: Self.yearInMusicDestination]
        if let attachment = await makeStoryAttachment() {
            content.attachments = [attachment]
        }
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 3, repeats: false)
        let request = UNNotificationRequest(identifier: Self.testIdentifier, content: content, trigger: trigger)
        do {
            try await center.add(request)
            MidgarLog.info("Test recap notification scheduled", category: .general)
            return true
        } catch {
            MidgarLog.error("Test notification failed: \(error.localizedDescription)", category: .general)
            return false
        }
    }

    /// Persists the chosen cadence, requesting notification permission when
    /// turning on. Returns false when the user has permission denied.
    func setFrequency(_ frequency: RecapNotificationFrequency) async -> Bool {
        UserDefaults.standard.set(frequency.rawValue, forKey: Self.frequencyKey)
        guard frequency != .off else {
            await PendingNotifications.remove(withIdentifiers: [Self.periodicIdentifier, Self.yearlyIdentifier])
            MidgarLog.info("Recap notifications turned off", category: .general)
            return true
        }

        let granted: Bool
        do {
            granted = try await center.requestAuthorization(options: [.alert, .sound, .badge])
        } catch {
            MidgarLog.error("Notification authorization failed: \(error.localizedDescription)", category: .general)
            granted = false
        }
        guard granted else {
            MidgarLog.notice("Recap notifications enabled but permission denied", category: .general)
            return false
        }
        await refreshSchedule(force: true)
        return true
    }

    /// Rebuilds the pending notifications with up-to-date stats. Called on every
    /// app activation, but debounced: as long as fresh-enough requests are
    /// pending, foregrounding costs a single settings check and nothing else.
    func refreshSchedule(force: Bool = false) async {
        let frequency = frequency
        guard frequency != .off else {
            await PendingNotifications.remove(withIdentifiers: [Self.periodicIdentifier, Self.yearlyIdentifier])
            return
        }

        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else { return }

        if !force,
           let lastRefresh = UserDefaults.standard.object(forKey: Self.lastRefreshKey) as? Date,
           Date().timeIntervalSince(lastRefresh) < Self.refreshInterval,
           await hasPendingRequests() {
            return
        }

        let t0 = DispatchTime.now().uptimeNanoseconds
        await PendingNotifications.remove(withIdentifiers: [Self.periodicIdentifier, Self.yearlyIdentifier])
        let t1 = DispatchTime.now().uptimeNanoseconds
        MidgarLog.info("RecapPhases remove \(Self.ms(t0, t1)) ms", category: .performance)
        let yearData = await computeYearData()
        let tp0 = DispatchTime.now().uptimeNanoseconds
        let storyPNG = await makeStoryPNG(data: yearData)
        let tp1 = DispatchTime.now().uptimeNanoseconds
        MidgarLog.info("RecapPhases png \(Self.ms(tp0, tp1)) ms", category: .performance)
        await schedulePeriodic(frequency: frequency, storyPNG: storyPNG)
        await scheduleYearly(storyPNG: storyPNG)
        MidgarLog.info("RecapPhases schedule rest \(Self.ms(tp1, DispatchTime.now().uptimeNanoseconds)) ms", category: .performance)
        UserDefaults.standard.set(Date(), forKey: Self.lastRefreshKey)
    }

    /// The full-year scrobble fetch, the library-duration keys and the aggregation all run off the main actor; only
    /// the array of tracks is gathered here, which shares storage rather than copying it.
    private func computeYearData() async -> YearInMusicData {
        let year = Calendar.current.component(.year, from: Date())
        let tracks = Library.shared.allTracks
        let t0 = DispatchTime.now().uptimeNanoseconds
        let data = await Task.detached(priority: .utility) {
            var durations: [String: Int] = [:]
            for track in tracks where track.duration > 0 {
                durations[LastFMStatsService.trackKey(track.title, track.artist)] = Int(track.duration)
            }
            return YearInMusicService.shared.compute(year: year, libraryDurations: durations)
        }.value
        MidgarLog.info("RecapPhases compute \(Self.ms(t0, DispatchTime.now().uptimeNanoseconds)) ms", category: .performance)
        return data
    }

    nonisolated static func ms(_ from: UInt64, _ to: UInt64) -> Int { Int((to - from) / 1_000_000) }

    private func hasPendingRequests() async -> Bool {
        let pending = await center.pendingNotificationRequests()
        return pending.contains { $0.identifier == Self.periodicIdentifier || $0.identifier == Self.yearlyIdentifier }
    }

    private func periodicPieces(frequency: RecapNotificationFrequency) async -> (title: String, body: String) {
        switch frequency {
        case .monthly:
            return (String(localized: "Your Monthly Recap 🎧"), await teaserBody(period: .month, fallback: String(localized: "A whole month of listening, wrapped up and ready.")))
        case .weekly, .off:
            return (String(localized: "Your Weekly Recap 🎧"), await teaserBody(period: .week, fallback: String(localized: "Seven days of listening, wrapped up and ready.")))
        }
    }

    private func schedulePeriodic(frequency: RecapNotificationFrequency, storyPNG: Data?) async {
        guard frequency != .off, let fireDate = nextPeriodicDate(frequency: frequency) else { return }

        let content = UNMutableNotificationContent()
        let pieces = await periodicPieces(frequency: frequency)
        content.title = pieces.title
        content.body = pieces.body
        content.sound = .default
        content.userInfo = [Self.destinationUserInfoKey: Self.yearInMusicDestination]
        if let attachment = await makeStoryAttachment(pngData: storyPNG) {
            content.attachments = [attachment]
        }
        await schedule(content: content, identifier: Self.periodicIdentifier, at: fireDate)
    }

    private func scheduleYearly(storyPNG: Data?) async {
        guard let fireDate = nextYearlyDeliveryDate() else { return }
        let year = Calendar.current.component(.year, from: fireDate)

        let content = UNMutableNotificationContent()
        content.title = String(localized: "Your \(year) Year in Music is here ✨")
        content.body = String(localized: "Minutes, top artists, obsessions — your whole year, ready to share.")
        content.sound = .default
        content.userInfo = [Self.destinationUserInfoKey: Self.yearInMusicDestination]
        if let attachment = await makeStoryAttachment(pngData: storyPNG) {
            content.attachments = [attachment]
        }
        await schedule(content: content, identifier: Self.yearlyIdentifier, at: fireDate)
    }

    private func teaserBody(period: ChartPeriod, fallback: String) async -> String {
        let cutoff = period.cutoffDate
        let now = Date()
        let topArtist = await Task.detached(priority: .utility) {
            let rows = (try? DatabaseManager.shared.fetchScrobbleRows(from: cutoff, to: now)) ?? []
            var counts: [String: Int] = [:]
            for row in rows { counts[row.artist, default: 0] += 1 }
            return (counts.max(by: { $0.value < $1.value })?.key, rows.count)
        }.value
        guard let artist = topArtist.0 else { return fallback }
        return String(localized: "\(artist) has been on repeat — \(RecapFormat.count(topArtist.1)) plays and counting. See your recap.")
    }

    /// The story card a periodic or yearly request attaches: the year's whole history aggregated, its top covers
    /// decoded, and the card drawn and PNG-encoded, all off the main actor — on it, this was a quarter-second freeze
    /// at every activation that rebuilt the reminders.
    private func makeStoryPNG(data: YearInMusicData) async -> Data? {
        guard data.hasContent else { return nil }
        let albums = Library.shared.albums
        let tracks = Library.shared.allTracks
        return await Task.detached(priority: .utility) {
            let artwork = StoryArtwork.resolve(for: data, albums: albums, tracks: tracks)
            let theme = StoryTheme.all(for: data, artwork: artwork)[0]
            guard let image = StoryCardRenderer.makeImage(
                slide: .overview, data: data, artwork: artwork, theme: theme, scale: 2
            ) else { return nil }
            return image.pngData()
        }.value
    }

#if DEBUG
    /// The story attachment a refresh builds, for `--exercise-recap-notification`, which times the work without a
    /// notification permission or a pending request.
    func exerciseStoryAttachment() async -> UNNotificationAttachment? {
        await makeStoryAttachment()
    }
#endif

    private func makeStoryAttachment() async -> UNNotificationAttachment? {
        let data = await computeYearData()
        let pngData = await makeStoryPNG(data: data)
        return await makeStoryAttachment(pngData: pngData)
    }

    private func makeStoryAttachment(pngData: Data?) async -> UNNotificationAttachment? {
        guard let pngData else { return nil }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("recap-notification-\(UUID().uuidString)")
            .appendingPathExtension("png")
        let tw0 = DispatchTime.now().uptimeNanoseconds
        let failure = await Task.detached(priority: .utility) { () -> String? in
            do {
                try pngData.write(to: url)
                return nil
            } catch {
                return error.localizedDescription
            }
        }.value
        let tw1 = DispatchTime.now().uptimeNanoseconds
        MidgarLog.info("RecapPhases write \(Self.ms(tw0, tw1)) ms, \(pngData.count) bytes", category: .performance)
        guard let failure else {
            do {
                let attachment = try UNNotificationAttachment(identifier: "recap.story", url: url)
                MidgarLog.info("RecapPhases attachment init \(Self.ms(tw1, DispatchTime.now().uptimeNanoseconds)) ms", category: .performance)
                return attachment
            } catch {
                MidgarLog.error("Recap notification attachment failed: \(error.localizedDescription)", category: .general)
                return nil
            }
        }
        MidgarLog.error("Recap notification attachment failed: \(failure)", category: .general)
        return nil
    }

    private func nextPeriodicDate(frequency: RecapNotificationFrequency) -> Date? {
        let calendar = Calendar.current
        let now = Date()
        switch frequency {
        case .weekly:
            let components = DateComponents(hour: deliveryHour, minute: deliveryMinute, weekday: weeklyWeekday)
            return calendar.nextDate(after: now, matching: components, matchingPolicy: .nextTime)
        case .monthly:
            let components = DateComponents(day: monthlyDay, hour: deliveryHour, minute: deliveryMinute)
            return calendar.nextDate(after: now, matching: components, matchingPolicy: .nextTime)
        case .off:
            return nil
        }
    }

    private func schedule(content: UNNotificationContent, identifier: String, at date: Date) async {
        let components = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)
        do {
            try await center.add(request)
            MidgarLog.info("Scheduled \(identifier) notification for \(date)", category: .general)
        } catch {
            MidgarLog.error("Scheduling \(identifier) failed: \(error.localizedDescription)", category: .general)
        }
    }
}
