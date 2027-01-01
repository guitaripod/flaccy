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
        let board = service.board
        if !board.places.isEmpty {
            menu.addItem(.sectionHeader(title: board.lead == .send ? PlayOnCopy.sendTitle : PlayOnCopy.startTitle))
        }
        for device in board.places {
            add(
                device.map(service.name(of:)) ?? PlayOnCopy.thisDevice, device: device,
                symbol: PlayOnCopy.symbol(for: device.map(service.kind(of:)) ?? .mac), action: #selector(send(_:)), to: menu
            )
        }
        guard service.target != nil || !board.elsewhere.isEmpty else { return }
        if !menu.items.isEmpty { menu.addItem(.separator()) }
        if service.target != nil {
            add(PlayOnCopy.stopControlling, device: nil, symbol: "xmark", action: #selector(control(_:)), to: menu)
        }
        guard !board.elsewhere.isEmpty else { return }
        menu.addItem(.sectionHeader(title: PlayOnCopy.elsewhereTitle))
        for device in devices where board.elsewhere.contains(device.id) {
            let item = menu.addItem(withTitle: service.name(of: device.id), action: nil, keyEquivalent: "")
            item.image = NSImage(systemSymbolName: PlayOnCopy.symbol(for: service.kind(of: device.id)), accessibilityDescription: nil)
            item.toolTip = service.summary(of: device)
            let choices = NSMenu()
            add(PlayOnCopy.control, device: device.id, symbol: PlayOnCopy.controlSymbol, action: #selector(control(_:)), to: choices)
            add(PlayOnCopy.playHere, device: device.id, symbol: PlayOnCopy.playHereSymbol, action: #selector(playHere(_:)), to: choices)
            item.submenu = choices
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

    @objc private func send(_ item: NSMenuItem) {
        service.send(to: item.representedObject as? String)
    }

    @objc private func control(_ item: NSMenuItem) {
        service.control(item.representedObject as? String)
    }

    @objc private func playHere(_ item: NSMenuItem) {
        guard let device = item.representedObject as? String else { return }
        service.bringHere(from: device)
    }
}
