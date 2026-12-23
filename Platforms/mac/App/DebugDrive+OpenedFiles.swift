import MidgarCore
#if DEBUG
import AppKit

extension DebugDrive {

    /// Hands files over three seconds after launch the way the Finder would (`--open-files <a.m3u8|an album folder>`) and
    /// photographs where that leads: the window, then every sheet it puts up, each closed for the next to come.
    static func openFiles(_ paths: String, window: NSWindow?) async {
        try? await Task.sleep(for: .seconds(3))
        NSApp.delegate?.application?(NSApp, open: paths.split(separator: "|").map { URL(filePath: String($0)) })
        try? await Task.sleep(for: .seconds(2))
        capture(window: window, name: "flaccy-shot-opened")
        var sheets = 0
        while let window, let sheet = window.attachedSheet, sheets < 9 {
            sheets += 1
            captureSheetContent(of: sheet, name: "flaccy-shot-opened-sheet-\(sheets)")
            window.endSheet(sheet, returnCode: .cancel)
            try? await Task.sleep(for: .seconds(1))
        }
        MidgarLog.info("DebugDrive: opened files led to \(sheets) sheets", category: .general)
    }
}
#endif
