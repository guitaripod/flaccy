import AppKit
import FlaccyCore

/// Play On as a menu, in the Playback menu, the Dock menu and the menu bar extra: this Mac and the other devices with a check at
/// the one the music is on, and under them a line for each device whose music can be brought here.
@MainActor
final class MacPlayOnMenu: NSObject, NSMenuDelegate {

    private static let shared = MacPlayOnMenu()

    private var service: PlayOnService { .shared }

    /// The item that opens the menu, nil while Play On has no other device to offer.
    static func item() -> NSMenuItem? {
        guard PlayOnService.shared.isAvailable, !PlayOnService.shared.otherDevices.isEmpty else { return nil }
        let menu = NSMenu(title: PlayOnCopy.title)
        shared.fill(menu)
        return item(opening: menu)
    }

    /// The item that stands in the menu bar for as long as Flaccy runs, and fills itself each time it opens.
    static func standingItem() -> NSMenuItem {
        let menu = NSMenu(title: PlayOnCopy.title)
        menu.delegate = shared
        return item(opening: menu)
    }

    private static func item(opening menu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: PlayOnCopy.title, action: nil, keyEquivalent: "")
        item.submenu = menu
        return item
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        fill(menu)
    }

    private func fill(_ menu: NSMenu) {
        menu.removeAllItems()
        let devices = service.isAvailable ? service.otherDevices : []
        guard !devices.isEmpty else {
            menu.addItem(withTitle: PlayOnCopy.emptyTitle, action: nil, keyEquivalent: "").isEnabled = false
            return
        }
        add(PlayOnCopy.thisDevice, device: nil, symbol: PlayOnCopy.symbol(for: .mac), action: #selector(choose(_:)), to: menu)
            .state = service.target == nil ? .on : .off
        for device in devices {
            let item = add(
                service.name(of: device.id), device: device.id, symbol: PlayOnCopy.symbol(for: service.kind(of: device.id)),
                action: #selector(choose(_:)), to: menu
            )
            item.state = service.target == device.id ? .on : .off
            item.toolTip = service.summary(of: device)
        }
        let withMusic = devices.filter { service.canPlayHere(from: $0.id) }
        guard !withMusic.isEmpty else { return }
        menu.addItem(.separator())
        for device in withMusic {
            add(
                PlayOnCopy.playHere(from: service.name(of: device.id)), device: device.id, symbol: PlayOnCopy.playHereSymbol,
                action: #selector(playHere(_:)), to: menu
            )
        }
    }

    @discardableResult
    private func add(_ title: String, device: String?, symbol: String, action: Selector, to menu: NSMenu) -> NSMenuItem {
        let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
        item.target = self
        item.representedObject = device
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        return item
    }

    @objc private func choose(_ item: NSMenuItem) {
        service.choose(item.representedObject as? String)
    }

    @objc private func playHere(_ item: NSMenuItem) {
        guard let device = item.representedObject as? String else { return }
        service.bringHere(from: device)
    }
}
