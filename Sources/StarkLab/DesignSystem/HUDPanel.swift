import SwiftUI

/// A rectangle with two opposite corners cut off.
struct ChamferedRectangle: Shape {
    var cut: CGFloat

    func path(in rect: CGRect) -> Path {
        let cut = min(cut, min(rect.width, rect.height) / 2)
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + cut, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - cut))
        path.addLine(to: CGPoint(x: rect.maxX - cut, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + cut))
        path.closeSubpath()
        return path
    }
}

/// The framed, titled container used throughout the interface.
struct HUDPanel<Content: View>: View {
    let title: String
    var trailing: String?
    @ViewBuilder var content: Content

    @Environment(\.interfaceScale) private var scale

    var body: some View {
        let shape = ChamferedRectangle(cut: 14 * scale)
        VStack(alignment: .leading, spacing: 12 * scale) {
            HStack(spacing: 8 * scale) {
                Rectangle()
                    .fill(Theme.cyan)
                    .frame(width: 3 * scale, height: 11 * scale)
                Text(title)
                    .font(Theme.readout(11 * scale, weight: .semibold))
                    .tracking(2.4 * scale)
                    .foregroundStyle(Theme.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                if let trailing {
                    Text(trailing)
                        .font(Theme.readout(10 * scale))
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            content
        }
        .padding(16 * scale)
        .background {
            shape.fill(
                LinearGradient(
                    colors: [Theme.navy.opacity(0.78), Theme.background.opacity(0.72)],
                    startPoint: .top, endPoint: .bottom))
        }
        .overlay {
            shape.stroke(
                LinearGradient(
                    colors: [Theme.cyan.opacity(0.55), Theme.hairline, Theme.electricBlue.opacity(0.12)],
                    startPoint: .topLeading, endPoint: .bottomTrailing),
                lineWidth: 1)
        }
    }
}

/// A small bordered button in the interface style.
struct HUDButtonStyle: ButtonStyle {
    var isSelected = false

    func makeBody(configuration: Configuration) -> some View {
        HUDButtonBody(configuration: configuration, isSelected: isSelected)
    }

    private struct HUDButtonBody: View {
        let configuration: Configuration
        let isSelected: Bool
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.interfaceScale) private var scale
        @State private var isHovering = false

        var body: some View {
            let shape = ChamferedRectangle(cut: 7 * scale)
            configuration.label
                .font(Theme.readout(11 * scale, weight: .medium))
                .foregroundStyle(isSelected ? Theme.background : Theme.textPrimary)
                .padding(.horizontal, 12 * scale)
                .padding(.vertical, 8 * scale)
                .background(shape.fill(fill))
                .overlay(shape.stroke(Theme.cyan.opacity(isSelected ? 1 : 0.35), lineWidth: 1))
                .contentShape(shape)
                .opacity(isEnabled ? 1 : 0.35)
                .onHover { isHovering = $0 }
                .animation(.easeOut(duration: 0.18), value: isHovering)
                .animation(.easeOut(duration: 0.18), value: isSelected)
        }

        private var fill: Color {
            if isSelected { return Theme.cyan }
            if configuration.isPressed { return Theme.electricBlue.opacity(0.45) }
            return Theme.electricBlue.opacity(isHovering && isEnabled ? 0.24 : 0.10)
        }
    }
}
