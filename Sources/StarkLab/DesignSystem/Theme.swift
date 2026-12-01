import SwiftUI

/// A colour that can be mixed numerically, for smooth state transitions.
struct RGB: Sendable {
    let r, g, b: Double

    init(_ r: Double, _ g: Double, _ b: Double) {
        self.r = r
        self.g = g
        self.b = b
    }

    func mixed(with other: RGB, _ t: Double) -> RGB {
        let t = min(max(t, 0), 1)
        return RGB(r + (other.r - r) * t, g + (other.g - g) * t, b + (other.b - b) * t)
    }

    var color: Color { Color(.sRGB, red: r, green: g, blue: b) }
}

/// Colours and type. Views take their styling from here.
enum Theme {
    static let electricBlueRGB = RGB(0.12, 0.52, 1.00)
    static let cyanRGB = RGB(0.24, 0.90, 1.00)
    static let indigoRGB = RGB(0.40, 0.46, 1.00)

    static let background = Color(.sRGB, red: 0.008, green: 0.016, blue: 0.038)
    static let navy = Color(.sRGB, red: 0.026, green: 0.062, blue: 0.130)
    static let electricBlue = electricBlueRGB.color
    static let cyan = cyanRGB.color
    static let textPrimary = Color(.sRGB, red: 0.86, green: 0.95, blue: 1.00)
    static let textSecondary = Color(.sRGB, red: 0.50, green: 0.66, blue: 0.80)
    static let hairline = electricBlue.opacity(0.28)
    static let warning = Color(.sRGB, red: 1.00, green: 0.72, blue: 0.30)

    /// Wide, light lettering for titles.
    static func display(_ size: CGFloat, weight: Font.Weight = .light) -> Font {
        .system(size: size, weight: weight).width(.expanded)
    }

    /// Monospaced lettering for labels and readouts.
    static func readout(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }

    static func body(_ size: CGFloat) -> Font {
        .system(size: size, weight: .regular)
    }
}

private struct InterfaceScaleKey: EnvironmentKey {
    static let defaultValue: CGFloat = 1
}

extension EnvironmentValues {
    /// Type and spacing multiplier, set by the stage from its size.
    var interfaceScale: CGFloat {
        get { self[InterfaceScaleKey.self] }
        set { self[InterfaceScaleKey.self] = newValue }
    }
}
