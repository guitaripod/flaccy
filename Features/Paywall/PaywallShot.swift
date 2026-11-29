import MidgarCore
#if DEBUG && os(iOS)
import UIKit

/// Headless capture of the live paywall — real store prices, real device —
/// for the App Store subscription review screenshot. Launch with
/// `--shot-paywall`; the PNG lands in the app's Documents folder where
/// `devicectl device copy from` can fetch it. Pair it with `--trial-day N`
/// to capture any day of the runway — day 7 for the "less than a day left" status,
/// day 9 for the expired, welcome-back state — without touching the Keychain.
@MainActor
enum PaywallShot {

    static let launchArgument = "--shot-paywall"
    /// Beside `--shot-paywall`: four seconds after the capture, the paywall runs what a cancel of Lifetime at
    /// Apple's sheet runs, so the suggestion of Yearly can be seen on a device nobody is tapping.
    static let cancelDrillArgument = "--paywall-cancel-drill"
    /// Beside `--shot-paywall`: resumes the restored queue first, so the header can be seen while music plays.
    static let playArgument = "--paywall-play"

    static func runIfRequested(in window: UIWindow) {
        guard CommandLine.arguments.contains(launchArgument) else { return }
        Task {
            try? await Task.sleep(for: .seconds(6))
            guard var top = window.rootViewController else { return }
            while let presented = top.presentedViewController { top = presented }
            if CommandLine.arguments.contains(playArgument), !AudioPlayer.shared.isPlaying {
                AudioPlayer.shared.togglePlayPause()
            }
            PaywallViewController.presentSheet(from: top)
            try? await Task.sleep(for: .seconds(3))
            capture(window, as: "paywall.png")
            guard CommandLine.arguments.contains(cancelDrillArgument),
                  let paywall = top.presentedViewController as? PaywallViewController
            else { return }
            try? await Task.sleep(for: .seconds(4))
            paywall.drillCancelledLifetime()
        }
    }

    /// Draws the whole window into a PNG where `devicectl device copy from`
    /// can fetch it: Documents unless a caller would rather keep its pictures
    /// out of the person's music folder.
    static func capture(
        _ window: UIWindow, as fileName: String, in directory: FileManager.SearchPathDirectory = .documentDirectory
    ) {
        let renderer = UIGraphicsImageRenderer(bounds: window.bounds, format: .init(for: window.traitCollection))
        let image = renderer.image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
        guard let data = image.pngData(),
              let documents = FileManager.default.urls(for: directory, in: .userDomainMask).first
        else { return }
        let url = documents.appendingPathComponent(fileName)
        do {
            try data.write(to: url)
            MidgarLog.info("PaywallShot: wrote \(url.path) (\(Int(image.size.width))×\(Int(image.size.height)) @\(image.scale)x)", category: .ui)
        } catch {
            MidgarLog.error("PaywallShot: write failed: \(error.localizedDescription)", category: .ui)
        }
    }
}
#endif
