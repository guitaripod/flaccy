import MidgarCore
#if DEBUG
import AppKit
import FlaccyCore

extension DebugDrive {

    /// Opens Charts on the month and captures the chart share sheet once for
    /// `first` and then for every other kind, as
    /// `flaccy-shot-chart-share-<kind>.png` in the temporary folder.
    static func driveChartShare(window: NSWindow?, kind first: ChartShareKind) async {
        await seedRecentListeningIfRequested()
        NotificationCenter.default.post(
            name: .flaccyShowSection, object: nil,
            userInfo: [SectionNotificationKey.section: SidebarSection.charts.rawValue]
        )
        try? await Task.sleep(for: .seconds(3))
        guard let charts: ChartsViewController = findController(in: window?.contentViewController) else {
            MidgarLog.error("DebugDrive: no charts screen for the chart share shot", category: .general)
            return
        }
        charts.selectPeriodForCapture(.month)
        try? await Task.sleep(for: .seconds(2))
        let kinds = [first] + ChartShareKind.allCases.filter { $0 != first }
        for kind in kinds {
            charts.presentChartShareForCapture(kind: kind)
            try? await Task.sleep(for: .seconds(3))
            guard let sheet = charts.presentedViewControllers?.first(where: { $0 is ChartShareSheetController }) else {
                MidgarLog.error(
                    "DebugDrive: chart share sheet did not open; window sheets: \(window?.sheets.map { String(describing: $0.contentViewController) } ?? [])",
                    category: .general)
                return
            }
            captureSheetContent(of: sheet.view.window, name: "flaccy-shot-chart-share-\(kind.rawValue)")
            charts.dismiss(sheet)
            try? await Task.sleep(for: .seconds(1))
        }
    }

    /// Draws the sheet's own views into a PNG in the temporary folder, which
    /// works while the display sleeps or the screen is locked, when the window
    /// server hands back a black frame.
    private static func captureSheetContent(of sheet: NSWindow?, name: String) {
        guard let data = cachedDisplayPNG(sheet) else {
            MidgarLog.error("DebugDrive: no sheet to capture for \(name)", category: .general)
            return
        }
        let url = URL(fileURLWithPath: NSTemporaryDirectory() + name + ".png")
        do {
            try data.write(to: url)
            MidgarLog.info("DebugDrive: captured sheet to \(url.path)", category: .general)
        } catch {
            MidgarLog.error("DebugDrive: sheet capture write failed: \(error.localizedDescription)", category: .general)
        }
    }
}
#endif
