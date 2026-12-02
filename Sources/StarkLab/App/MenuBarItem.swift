import AppKit
import StarkLabCore

/// STARK LAB's icon in the menu bar. It is how to reach STARK when no window is open,
/// for example after it starts quietly at login.
@MainActor
final class MenuBarItem: NSObject, NSMenuDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let session: AssistantSession
    private let loginItem: LoginItem
    private let showStage: () -> Void
    private let showControl: () -> Void
    private let loginToggle = NSMenuItem()
    private let stateLine = NSMenuItem()

    init(
        session: AssistantSession, loginItem: LoginItem,
        showStage: @escaping () -> Void, showControl: @escaping () -> Void
    ) {
        self.session = session
        self.loginItem = loginItem
        self.showStage = showStage
        self.showControl = showControl
        super.init()

        if let button = statusItem.button {
            button.image = Self.icon()
            button.toolTip = "STARK LAB"
        }
        statusItem.menu = makeMenu()
    }

    private func makeMenu() -> NSMenu {
        let menu = NSMenu()
        menu.delegate = self

        stateLine.isEnabled = false
        menu.addItem(stateLine)
        menu.addItem(.separator())
        menu.addItem(item("Show STARK", #selector(show)))
        menu.addItem(item("Show Control Panel", #selector(control)))
        menu.addItem(.separator())
        menu.addItem(item("Talk or Send   (\(GlobalTalkShortcut.label))", #selector(talk)))
        menu.addItem(item("Stop", #selector(stop)))
        menu.addItem(.separator())
        loginToggle.title = "Open at Login"
        loginToggle.action = #selector(toggleLogin)
        loginToggle.target = self
        menu.addItem(loginToggle)
        menu.addItem(.separator())
        menu.addItem(item("Quit STARK LAB", #selector(quit), key: "q"))
        return menu
    }

    private func item(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let menuItem = NSMenuItem(title: title, action: action, keyEquivalent: key)
        menuItem.target = self
        return menuItem
    }

    // MARK: - Menu

    /// Refreshed each time it opens, so it is never out of date.
    func menuNeedsUpdate(_ menu: NSMenu) {
        loginItem.refresh()
        loginToggle.state = loginItem.isOn ? .on : .off
        stateLine.title = "STARK LAB   ·   \(session.state.rawValue.capitalized)"
    }

    @objc private func show() { showStage() }
    @objc private func control() { showControl() }
    @objc private func talk() { session.toggleListening() }
    @objc private func stop() { session.stop() }
    @objc private func toggleLogin() { loginItem.set(!loginItem.isOn) }
    @objc private func quit() { NSApp.terminate(nil) }

    // MARK: - Icon

    /// A small reactor: a ring, a ring of ticks and a core. A template image, so macOS
    /// colours it to suit the menu bar.
    private static func icon() -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
            let center = NSPoint(x: rect.midX, y: rect.midY)
            NSColor.black.setStroke()
            NSColor.black.setFill()

            let ring = NSBezierPath(ovalIn: rect.insetBy(dx: 1.5, dy: 1.5))
            ring.lineWidth = 1.3
            ring.stroke()

            for index in 0..<8 {
                let angle = CGFloat(index) * .pi / 4
                let tick = NSBezierPath()
                tick.lineWidth = 1.2
                tick.move(to: NSPoint(x: center.x + cos(angle) * 4.2, y: center.y + sin(angle) * 4.2))
                tick.line(to: NSPoint(x: center.x + cos(angle) * 6.2, y: center.y + sin(angle) * 6.2))
                tick.stroke()
            }
            NSBezierPath(ovalIn: NSRect(x: center.x - 2, y: center.y - 2, width: 4, height: 4)).fill()
            return true
        }
        image.isTemplate = true
        return image
    }
}
