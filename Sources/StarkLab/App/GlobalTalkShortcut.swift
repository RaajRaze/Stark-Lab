import AppKit
import Carbon.HIToolbox
import Observation

/// A talk shortcut that works from any app: ⌃⌥Space.
///
/// It uses a Carbon hot key, which asks macOS to deliver one key combination to
/// STARK. That needs no permission, and STARK never sees any other key you press.
/// It does the same as ⌘L: the first press starts talking, the next sends it.
@MainActor
@Observable
final class GlobalTalkShortcut {
    enum Status: Equatable {
        case off
        case active
        /// macOS refused the combination, usually because another app owns it.
        case unavailable(Int32)
    }

    static let label = "⌃⌥Space"
    private static let enabledKey = "talkFromAnyApp"

    var isEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: Self.enabledKey)
            apply()
        }
    }

    private(set) var status: Status = .off
    /// Called each time the shortcut is pressed.
    var onPress: (() -> Void)?

    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?

    init() {
        isEnabled = UserDefaults.standard.object(forKey: Self.enabledKey) as? Bool ?? true
    }

    func start() { apply() }

    private func apply() {
        if let hotKey {
            UnregisterEventHotKey(hotKey)
            self.hotKey = nil
        }
        guard isEnabled else {
            status = .off
            return
        }
        installHandlerIfNeeded()

        let id = EventHotKeyID(signature: 0x5354_4B4C, id: 1)  // "STKL"
        var reference: EventHotKeyRef?
        let result = RegisterEventHotKey(
            UInt32(kVK_Space), UInt32(controlKey | optionKey), id,
            GetApplicationEventTarget(), 0, &reference)
        if result == noErr, let reference {
            hotKey = reference
            status = .active
        } else {
            status = .unavailable(result)
        }
    }

    private func installHandlerIfNeeded() {
        guard handler == nil else { return }
        var spec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        // A C callback can't capture anything, so it gets this object through `userData`.
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, _, userData in
                guard let userData else { return OSStatus(eventNotHandledErr) }
                let shortcut = Unmanaged<GlobalTalkShortcut>.fromOpaque(userData).takeUnretainedValue()
                // Hot key events arrive on the main thread.
                MainActor.assumeIsolated { shortcut.onPress?() }
                return noErr
            },
            1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }
}
