import Foundation

/// Understands "turn on dark mode", "set the brightness to 50", "lock the screen", "take a
/// screenshot", "what's my battery". As with every command, the sentence must begin with one of
/// these forms, so "how do I turn on dark mode" does nothing.
extension ActionParser {
    private static let darkOn = [
        "dark mode", "turn on dark mode", "turn dark mode on", "enable dark mode", "switch to dark mode",
        "switch on dark mode", "go to dark mode", "set dark mode", "use dark mode", "dark mode on",
        "go dark", "turn on the dark mode", "set it to dark mode",
    ]
    private static let darkOff = [
        "light mode", "turn off dark mode", "turn dark mode off", "disable dark mode",
        "switch to light mode", "switch off dark mode", "go to light mode", "use light mode",
        "dark mode off", "turn on light mode", "enable light mode", "go light", "turn off the dark mode",
        "set light mode", "set it to light mode",
    ]
    private static let darkToggle = ["toggle dark mode", "switch dark mode", "flip dark mode", "toggle the dark mode"]

    private static let brighter = [
        "brightness up", "turn the brightness up", "turn brightness up", "turn up the brightness",
        "increase the brightness", "increase brightness", "raise the brightness", "brighter",
        "make it brighter", "make the screen brighter", "brighten the screen", "brighten the display",
        "make the display brighter", "more brightness",
    ]
    private static let dimmer = [
        "brightness down", "turn the brightness down", "turn brightness down", "turn down the brightness",
        "decrease the brightness", "decrease brightness", "lower the brightness", "dimmer",
        "make it dimmer", "make the screen dimmer", "dim the screen", "dim the display",
        "make the display dimmer", "less brightness",
    ]
    private static let askBrightness = [
        "what's the brightness", "what is the brightness", "what's my brightness", "what is my brightness",
        "how bright is the screen", "how bright is my screen", "brightness level",
        "what's the brightness level", "what is the brightness level", "what is the screen brightness",
        "what's the screen brightness",
    ]

    private static let dndOn = [
        "turn on do not disturb", "turn do not disturb on", "enable do not disturb", "do not disturb on",
        "switch on do not disturb", "turn on dnd", "enable dnd", "dnd on", "set do not disturb on",
        "turn on don't disturb", "don't disturb on", "start do not disturb",
    ]
    private static let dndOff = [
        "turn off do not disturb", "turn do not disturb off", "disable do not disturb", "do not disturb off",
        "switch off do not disturb", "turn off dnd", "disable dnd", "dnd off", "stop do not disturb",
        "end do not disturb", "turn off don't disturb", "don't disturb off",
    ]

    private static let lock = [
        "lock the screen", "lock screen", "lock my mac", "lock the mac", "lock my computer",
        "lock the computer", "lock my screen", "lock it", "lock",
    ]
    private static let sleepDisplayPhrases = [
        "turn off the screen", "turn off the display", "turn the screen off", "turn the display off",
        "put the display to sleep", "put the screen to sleep", "sleep the display", "sleep the screen",
        "display sleep", "screen off", "display off",
    ]
    private static let screenshotPhrases = [
        "take a screenshot", "take a screen shot", "take screenshot", "screenshot", "take a screenshot of the screen",
        "capture the screen", "capture my screen", "screenshot the screen", "take a picture of the screen",
    ]
    private static let batteryPhrases = [
        "battery", "battery level", "battery status", "what's the battery", "what is the battery",
        "what's my battery", "what is my battery", "what's the battery level", "what's my battery level",
        "what is my battery level", "what is the battery level", "how much battery do i have",
        "how much battery is left", "how much battery is there", "how's my battery", "how is my battery",
        "how much charge do i have", "check the battery", "check my battery", "check battery",
    ]

    func system(_ words: Words) -> AssistantAction? {
        if words.isAny(of: Self.darkOn) { return .system(.appearance(.dark)) }
        if words.isAny(of: Self.darkOff) { return .system(.appearance(.light)) }
        if words.isAny(of: Self.darkToggle) { return .system(.appearance(.toggle)) }

        if words.isAny(of: Self.brighter) { return .system(.brightness(.up)) }
        if words.isAny(of: Self.dimmer) { return .system(.brightness(.down)) }
        if words.isAny(of: Self.askBrightness) { return .system(.brightness(.query)) }
        if let level = brightnessLevel(words) { return .system(.brightness(.set(level))) }

        if words.isAny(of: Self.dndOn) { return .system(.focus(on: true)) }
        if words.isAny(of: Self.dndOff) { return .system(.focus(on: false)) }

        if words.isAny(of: Self.lock) { return .system(.lockScreen) }
        if words.isAny(of: Self.sleepDisplayPhrases) { return .system(.sleepDisplay) }
        if words.isAny(of: Self.screenshotPhrases) { return .system(.screenshot) }
        if words.isAny(of: Self.batteryPhrases) { return .system(.battery) }
        return nil
    }

    /// "set the brightness to 50 percent", "brightness 80", "set brightness to maximum".
    private func brightnessLevel(_ words: Words) -> Int? {
        guard let rest = words.after([
            "set the screen brightness to", "set the brightness to", "set brightness to", "set the brightness at",
            "make the brightness", "brightness to", "brightness at", "brightness",
        ]) else { return nil }
        var tokens = rest.lower.filter { !["percent", "to", "at", "the"].contains($0) }
        tokens = tokens.map { $0.replacingOccurrences(of: "%", with: "") }
        guard tokens.count <= 2 else { return nil }

        switch tokens.joined(separator: " ") {
        case "maximum", "max", "full", "highest", "brightest", "full brightness": return 100
        case "minimum", "min", "lowest", "dimmest": return BrightnessLimits.lowestPercent
        case "half", "halfway": return 50
        default: break
        }
        guard let first = tokens.first, let (value, end) = DurationParser.number(in: tokens, at: 0),
              end == tokens.count, value >= 0, value <= 100, value == value.rounded() else { return nil }
        _ = first
        return Int(value)
    }
}
