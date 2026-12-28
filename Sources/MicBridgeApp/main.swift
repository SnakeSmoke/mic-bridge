import AppKit
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    /// Lazy because the menu bar can't be used before the app has launched.
    private lazy var item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private lazy var bridge = Bridge { [weak self] in self?.showState() }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        showState()
        bridge.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        bridge.stop()
    }

    private var status: (symbol: String, text: String) {
        switch bridge.state {
        case .off: ("mic.slash", "Off")
        case .waiting: ("mic", "Waiting for Screen Sharing")
        case .connecting: ("mic", "Connecting...")
        case .ready: ("mic", "Ready. Turns on when the other Mac listens")
        case .live: ("mic.fill", "On. The other Mac hears you")
        case .problem(let message): ("exclamationmark.triangle", message)
        }
    }

    private func showState() {
        let (symbol, text) = status
        item.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Mic Bridge: \(text)")
        item.button?.toolTip = "Mic Bridge: \(text)"
        if let menu = item.menu { menuNeedsUpdate(menu) }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        menu.addItem(withTitle: status.text, action: nil, keyEquivalent: "")
        menu.addItem(.separator())
        add("Share This Mac's Microphone", #selector(toggleSharing), checked: bridge.isEnabled, to: menu)
        add("Open at Login", #selector(toggleLogin), checked: SMAppService.mainApp.status == .enabled, to: menu)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Mic Bridge", action: #selector(NSApplication.terminate), keyEquivalent: "q")
    }

    private func add(_ title: String, _ action: Selector, checked: Bool, to menu: NSMenu) {
        let entry = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
        entry.target = self
        entry.state = checked ? .on : .off
    }

    @objc private func toggleSharing() {
        bridge.isEnabled.toggle()
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            NSApp.activate(ignoringOtherApps: true)
            NSAlert(error: error).runModal()
        }
    }
}

let delegate = AppDelegate()
NSApplication.shared.delegate = delegate
NSApplication.shared.setActivationPolicy(.accessory)
NSApplication.shared.run()
