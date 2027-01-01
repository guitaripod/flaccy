import MidgarCore
#if DEBUG
import AppKit
import FlaccyCore

extension DebugDrive {

    /// Drives the equalizer deck's pointer callbacks through the screen's real
    /// timing and logs PASS/FAIL per expectation: a pointer that rests plays a
    /// preset, a sweep switches at once, leaving ends it after the grace, and a
    /// click keeps one as a single undo step.
    static func exerciseDeck(_ screen: MacEqualizerViewController, engine: EqualizerEngine) async {
        func report(_ expectation: String, _ passed: Bool) {
            MidgarLog.info("DeckExercise \(passed ? "PASS" : "FAIL"): \(expectation)", category: .general)
        }
        let treble = EqualizerPresets.id(forKey: "trebleBoost")
        let vocal = EqualizerPresets.id(forKey: "vocal")
        let bass = EqualizerPresets.id(forKey: "bassBoost")
        let inForce = engine.profileInForce.id
        screen.exercisePointer(at: treble)
        try? await Task.sleep(for: .milliseconds(30))
        report("a pointer that has not rested 90 ms plays nothing yet", screen.auditionedPresetID == nil)
        try? await Task.sleep(for: .milliseconds(200))
        report("after resting it plays the preset, the engine auditions it and the curve previews", screen.auditionedPresetID == treble && engine.auditioned?.id == treble && screen.curveIsPreviewing)
        report("auditioning leaves the saved profile alone", engine.profileInForce.id == inForce)
        screen.exercisePointer(at: vocal)
        report("while one plays the next switches at once", screen.auditionedPresetID == vocal && engine.auditioned?.id == vocal)
        screen.exercisePointer(at: nil)
        try? await Task.sleep(for: .milliseconds(60))
        report("the preview survives inside the 160 ms leave grace", screen.auditionedPresetID == vocal)
        screen.exercisePointer(at: bass)
        try? await Task.sleep(for: .milliseconds(250))
        report("entering another preset inside the grace cancels the end", screen.auditionedPresetID == bass)
        screen.exercisePointer(at: nil)
        try? await Task.sleep(for: .milliseconds(300))
        report("leaving the deck puts back what was playing", screen.auditionedPresetID == nil && engine.auditioned == nil && !screen.curveIsPreviewing && engine.profileInForce.id == inForce)
        screen.exercisePointer(at: bass)
        try? await Task.sleep(for: .milliseconds(200))
        screen.exerciseKeep(bass)
        report("clicking keeps the preset and ends the audition", engine.profileInForce.id == bass && engine.auditioned == nil && screen.auditionedPresetID == nil)
        controllerUndo(screen)?.undo()
        report("one undo puts back the previous profile", engine.profileInForce.id == inForce)
    }

    static func controllerUndo(_ screen: MacEqualizerViewController) -> UndoManager? {
        screen.view.window?.undoManager
    }

    /// Scrolls the longest list of a Settings pane down by so many points.
    static func scrollSettings(_ window: NSWindow?, by distance: Double) {
        func lists(in view: NSView) -> [NSScrollView] {
            (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap(lists)
        }
        let list = window?.contentView.map(lists)?.max { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) }
        guard let list, let page = list.documentView else { return }
        let top = min(distance, max(page.frame.height - list.contentSize.height, 0))
        page.scroll(NSPoint(x: 0, y: page.isFlipped ? top : page.frame.height - list.contentSize.height - top))
    }

    static func capture(window: NSWindow?, name: String) {
        if let window {
            MidgarLog.info(
                "DebugDrive: capture \(name) — frame \(window.frame), screen \(window.screen?.frame ?? .zero), backingScale \(window.backingScaleFactor)",
                category: .general
            )
        }
        if let root = window?.contentViewController as? RootContainerViewController {
            let sidebar = root.splitViewController.sidebarViewController
            MidgarLog.info("DebugDrive: sidebar renders \(sidebar.visibleRowCount) rows", category: .general)
        }
        if let contentView = window?.contentView,
           let tree = contentView.perform(NSSelectorFromString("_subtreeDescription"))?.takeUnretainedValue() as? String {
            let treePath = NSTemporaryDirectory() + "flaccy-viewtree.txt"
            try? tree.write(to: URL(fileURLWithPath: treePath), atomically: true, encoding: .utf8)
            MidgarLog.info("DebugDrive: view tree dumped to \(treePath)", category: .general)
        }
        guard let data = windowServerPNG(window) ?? cachedDisplayPNG(window) else {
            MidgarLog.error("DebugDrive: no capture path produced an image", category: .general)
            return
        }
        let picture = pictureURL(name)
        do {
            try data.write(to: picture)
            MidgarLog.info("DebugDrive: captured window to \(picture.path)", category: .general)
        } catch {
            MidgarLog.error("DebugDrive: window capture failed: \(error.localizedDescription)", category: .general)
        }
    }

    /// Where a picture goes: into the folder `FLACCY_SHOTS` names, so that two runs on one Mac do not take each other's
    /// pictures, otherwise into the temporary folder every app of this person shares.
    static func pictureURL(_ name: String) -> URL {
        let folder = ProcessInfo.processInfo.environment["FLACCY_SHOTS"] ?? NSTemporaryDirectory()
        return URL(fileURLWithPath: folder, isDirectory: true).appendingPathComponent(name + ".png")
    }

    typealias SLSMainConnectionIDFunc = @convention(c) () -> Int32
    typealias SLSHWCaptureWindowListFunc = @convention(c) (
        Int32, UnsafeMutablePointer<UInt32>, Int32, UInt32
    ) -> Unmanaged<CFArray>?

    /// Captures the window as composited by WindowServer (glass, vibrancy and
    /// shadows render for real), which works without Screen Recording TCC for
    /// windows the process itself owns. Uses SkyLight SPI, which is fine here:
    /// this is a DEBUG-only screenshot rig that never ships in Release.
    static func windowServerPNG(_ window: NSWindow?) -> Data? {
        guard let image = windowServerImage(window) else { return nil }
        return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }

    /// The window as WindowServer composites it, nil when the SPI is not there or gives nothing.
    static func windowServerImage(_ window: NSWindow?) -> CGImage? {
        guard let window, window.windowNumber > 0,
              let skyLight = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
              let connectionSymbol = dlsym(skyLight, "SLSMainConnectionID"),
              let captureSymbol = dlsym(skyLight, "SLSHWCaptureWindowList")
        else { return nil }
        let mainConnection = unsafeBitCast(connectionSymbol, to: SLSMainConnectionIDFunc.self)
        let captureWindows = unsafeBitCast(captureSymbol, to: SLSHWCaptureWindowListFunc.self)
        var windowID = UInt32(window.windowNumber)
        let ignoreClipShapeAndBestResolution: UInt32 = (1 << 11) | (1 << 8)
        guard let images = captureWindows(
                  mainConnection(), &windowID, 1, ignoreClipShapeAndBestResolution
              )?.takeRetainedValue() as? [CGImage],
              let image = images.first, image.width > 1
        else {
            MidgarLog.error("DebugDrive: WindowServer capture unavailable, falling back to cacheDisplay", category: .general)
            return nil
        }
        return image
    }

    /// Captures the window with `popover` shown over it: WindowServer keeps a popover in a window of its own, so both are
    /// captured and the popover is drawn onto the window where it stands on screen.
    static func capture(window: NSWindow?, popover: NSWindow?, name: String) {
        guard let window, let popover, let base = windowServerImage(window), let top = windowServerImage(popover),
              let space = base.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil, width: base.width, height: base.height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              )
        else {
            capture(window: window, name: name)
            return
        }
        let scale = CGFloat(base.width) / window.frame.width
        MidgarLog.info(
            "DebugDrive: popover capture — window \(window.frame) as \(base.width)x\(base.height), popover \(popover.frame) as \(top.width)x\(top.height)",
            category: .general
        )
        context.draw(base, in: CGRect(x: 0, y: 0, width: base.width, height: base.height))
        context.draw(top, in: CGRect(
            x: (popover.frame.minX - window.frame.minX) * scale, y: (popover.frame.minY - window.frame.minY) * scale,
            width: popover.frame.width * scale, height: popover.frame.height * scale
        ))
        guard let image = context.makeImage(),
              let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { return }
        let picture = pictureURL(name)
        do {
            try data.write(to: picture)
            MidgarLog.info("DebugDrive: captured window to \(picture.path)", category: .general)
        } catch {
            MidgarLog.error("DebugDrive: window capture failed: \(error.localizedDescription)", category: .general)
        }
    }

    static func cachedDisplayPNG(_ window: NSWindow?) -> Data? {
        guard let view = window?.contentView,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep.representation(using: .png, properties: [:])
    }
}
#endif
