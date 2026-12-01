import AppKit

// An AppKit entry point rather than a SwiftUI `App`: window placement across
// displays needs direct control over each NSWindow.
let application = NSApplication.shared
let delegate = AppDelegate()
application.delegate = delegate
application.setActivationPolicy(.regular)
application.run()
