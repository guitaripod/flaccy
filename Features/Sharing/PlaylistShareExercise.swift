#if DEBUG
import FlaccyCore
import FlaccyEngine
import Foundation
import ImageIO
import MidgarCore

#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// Draws the playlist share card with made-up covers, checks the list and the
/// M3U beside it, and writes the PNG where the drill can look at it. Launch
/// with `--exercise-playlist-share`; logs `PLAYLIST SHARE DRILL PASSED` or
/// `PLAYLIST SHARE DRILL FAILED: <step>`.
@MainActor
enum PlaylistShareExercise {

    static let launchArgument = "--exercise-playlist-share"

    static func runIfRequested() {
        guard CommandLine.arguments.contains(launchArgument) else { return }
        let entries = [
            PlaylistShare.Entry(title: "Parallax Hours", artist: "Meridian Wolde", seconds: 281, path: "Meridian Wolde/Field Lines/01 Parallax Hours.flac"),
            PlaylistShare.Entry(title: "Slow Machine", artist: "Ashgrove", seconds: 244, path: "Ashgrove/Statuary/02 Slow Machine.flac"),
            PlaylistShare.Entry(title: "Field Lines", artist: "Meridian Wolde", seconds: 318, path: "Meridian Wolde/Field Lines/03 Field Lines.flac"),
            PlaylistShare.Entry(title: "Night Bus", artist: "Hollow Coast", seconds: 202, path: "Hollow Coast/Terminal/01 Night Bus.flac"),
            PlaylistShare.Entry(title: "Statuary", artist: "Ashgrove", seconds: 265, path: "Ashgrove/Statuary/04 Statuary.flac"),
            PlaylistShare.Entry(title: "Warm Static", artist: "Hollow Coast", seconds: 233, path: "Hollow Coast/Terminal/05 Warm Static.flac"),
        ]
        let colors: [(CGFloat, CGFloat, CGFloat)] = [
            (0.22, 0.32, 0.48), (0.55, 0.28, 0.24), (0.24, 0.45, 0.36), (0.42, 0.36, 0.55),
        ]
        let covers = colors.map(solidCover)
        guard let png = PlaylistShareCard.pngData(name: "Night Drive", entries: entries, covers: covers) else {
            return fail("the card did not render")
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("flaccy-share-drill", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let card = folder.appendingPathComponent("playlist-card.png")
        do {
            try png.write(to: card, options: .atomic)
        } catch {
            return fail("the card was not written: \(error.localizedDescription)")
        }
        guard let source = CGImageSourceCreateWithData(png as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              image.width == 1080, image.height == 1_350 else {
            return fail("the card is not 1080 x 1350")
        }
        let text = PlaylistShare.text(name: "Night Drive", entries: entries)
        guard text.hasPrefix("Night Drive\n6 songs · "), text.contains("1. Parallax Hours — Meridian Wolde") else {
            return fail("the list does not read as it should")
        }
        let m3u = PlaylistShare.m3u(entries: entries)
        guard m3u.hasPrefix("#EXTM3U\n#EXTINF:281,Meridian Wolde - Parallax Hours\n"), m3u.hasSuffix("\n") else {
            return fail("the M3U does not read as it should")
        }
        MidgarLog.info("PLAYLIST SHARE DRILL PASSED, card at \(card.path)", category: .ui)
    }

    private static func fail(_ step: String) {
        MidgarLog.error("PLAYLIST SHARE DRILL FAILED: \(step)", category: .ui)
    }

    private static func solidCover(_ color: (CGFloat, CGFloat, CGFloat)) -> PlatformImage {
        let size = CGSize(width: 600, height: 600)
        #if canImport(UIKit)
        return UIGraphicsImageRenderer(size: size).image { context in
            UIColor(red: color.0, green: color.1, blue: color.2, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
        #else
        return NSImage(size: size, flipped: false) { rect in
            NSColor(red: color.0, green: color.1, blue: color.2, alpha: 1).setFill()
            rect.fill()
            return true
        }
        #endif
    }
}
#endif
