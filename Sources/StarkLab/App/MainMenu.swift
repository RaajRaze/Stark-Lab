import AppKit
import StarkLabCore

/// Builds the menu bar. The Edit menu matters: without it, copy and paste
/// shortcuts don't work in text fields of an AppKit-launched app.
@MainActor
enum MainMenu {
    static func make(target: AppDelegate) -> NSMenu {
        let main = NSMenu()

        main.addSubmenu("STARK LAB", [
            item("About STARK LAB", #selector(NSApplication.orderFrontStandardAboutPanel(_:))),
            .separator(),
            item("Hide STARK LAB", #selector(NSApplication.hide(_:)), "h"),
            .separator(),
            item("Quit STARK LAB", #selector(NSApplication.terminate(_:)), "q"),
        ])

        main.addSubmenu("Edit", [
            item("Undo", Selector(("undo:")), "z"),
            item("Redo", Selector(("redo:")), "z", [.command, .shift]),
            .separator(),
            item("Cut", #selector(NSText.cut(_:)), "x"),
            item("Copy", #selector(NSText.copy(_:)), "c"),
            item("Paste", #selector(NSText.paste(_:)), "v"),
            item("Select All", #selector(NSText.selectAll(_:)), "a"),
        ])

        let previews = AssistantState.allCases.enumerated().map { index, state in
            let menuItem = item(
                "Preview \(state.rawValue.capitalized)", #selector(AppDelegate.previewState(_:)),
                "\(index + 1)", target: target)
            menuItem.representedObject = state.rawValue
            return menuItem
        }
        let talk = item("Talk or Send", #selector(AppDelegate.talk(_:)), "l", target: target)
        main.addSubmenu("Assistant", [talk, .separator()] + previews + [
            .separator(),
            item("Stop", #selector(AppDelegate.stopAssistant(_:)), ".", target: target),
            item("Clear Conversation", #selector(AppDelegate.clearConversation(_:)), "k", target: target),
        ])

        main.addSubmenu("Display", [
            item("Use 3D Reactor", #selector(AppDelegate.toggle3DReactor(_:)), "3", [.command, .control], target: target),
            .separator(),
            item("Toggle Stage Full Screen", #selector(AppDelegate.toggleStageFullScreen(_:)),
                 "f", [.command, .control], target: target),
            item("Move Stage to Next Display", #selector(AppDelegate.moveStageToNextDisplay(_:)),
                 "m", [.command, .control], target: target),
            item("Arrange Windows", #selector(AppDelegate.arrangeWindows(_:)),
                 "a", [.command, .control], target: target),
        ])

        let windowMenu = main.addSubmenu("Window", [
            item("Show Stage", #selector(AppDelegate.showStage(_:)),
                 "s", [.command, .control], target: target),
            item("Show Control Panel", #selector(AppDelegate.showControlPanel(_:)), "0", target: target),
            .separator(),
            item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"),
            item("Close", #selector(NSWindow.performClose(_:)), "w"),
        ])
        NSApp.windowsMenu = windowMenu

        return main
    }

    /// A nil target sends the action along the responder chain.
    private static func item(
        _ title: String, _ action: Selector, _ key: String = "",
        _ modifiers: NSEvent.ModifierFlags = .command, target: AnyObject? = nil
    ) -> NSMenuItem {
        let menuItem = NSMenuItem(title: title, action: action, keyEquivalent: key)
        menuItem.keyEquivalentModifierMask = modifiers
        menuItem.target = target
        return menuItem
    }
}

private extension NSMenu {
    @discardableResult
    func addSubmenu(_ title: String, _ items: [NSMenuItem]) -> NSMenu {
        let submenu = NSMenu(title: title)
        items.forEach { submenu.addItem($0) }
        let holder = NSMenuItem()
        holder.submenu = submenu
        addItem(holder)
        return submenu
    }
}
