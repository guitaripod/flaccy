import FlaccyCore
import UIKit
@testable import flaccy

/// The themes Flaccy comes with, its own look left out.
@MainActor var themesToWear: [String] {
    AppTheme.shared.library.packs.map(\.id).filter { $0 != ThemeLibrary.defaultID }
}

/// Puts a theme on the app for as long as `body` runs, and what was worn before back on after it.
@MainActor func wearing(_ pack: String, _ body: () throws -> Void) rethrows {
    let worn = AppTheme.shared.wardrobe
    AppTheme.shared.edit(animated: false) { $0.wear(pack: pack) }
    defer { AppTheme.shared.edit(animated: false) { $0 = worn } }
    try body()
}
