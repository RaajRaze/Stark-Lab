import SwiftUI

/// The stage background: a static navy field and grid, with drifting dust above.
struct BackdropView: View {
    var body: some View {
        ZStack {
            StaticBackdrop()
            ParticleField()
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Redrawn only when the window resizes.
private struct StaticBackdrop: View {
    var body: some View {
        Canvas { context, size in
            let bounds = Path(CGRect(origin: .zero, size: size))
            let center = CGPoint(x: size.width / 2, y: size.height * 0.48)
            context.fill(bounds, with: .color(Theme.background))
            context.fill(
                bounds,
                with: .radialGradient(
                    Gradient(colors: [Theme.navy, Theme.navy.opacity(0.35), .clear]),
                    center: center, startRadius: 0,
                    endRadius: max(size.width, size.height) * 0.62))

            let spacing: CGFloat = 48
            var grid = Path()
            for x in stride(from: center.x.truncatingRemainder(dividingBy: spacing), to: size.width, by: spacing) {
                grid.move(to: CGPoint(x: x, y: 0))
                grid.addLine(to: CGPoint(x: x, y: size.height))
            }
            for y in stride(from: center.y.truncatingRemainder(dividingBy: spacing), to: size.height, by: spacing) {
                grid.move(to: CGPoint(x: 0, y: y))
                grid.addLine(to: CGPoint(x: size.width, y: y))
            }
            // The grid is brightest behind the reactor and fades to the edges.
            context.stroke(
                grid,
                with: .radialGradient(
                    Gradient(colors: [Theme.electricBlue.opacity(0.13), Theme.electricBlue.opacity(0.015)]),
                    center: center, startRadius: 0, endRadius: max(size.width, size.height) * 0.55),
                lineWidth: 1)
        }
    }
}

/// Slow rising dust motes.
///
/// Core Animation moves these in the system's render server, so the app does no
/// per-frame work. Redrawing them in a full-screen `Canvas` cost far more CPU.
private struct ParticleField: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if !reduceMotion {
            DustEmitter()
        }
    }
}

private struct DustEmitter: NSViewRepresentable {
    func makeNSView(context: Context) -> DustEmitterView { DustEmitterView() }
    func updateNSView(_ view: DustEmitterView, context: Context) {}
}

private final class DustEmitterView: NSView {
    private static let lifetime: Float = 40

    private let emitter = CAEmitterLayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true

        let dot = Self.makeDot()
        emitter.emitterShape = .rectangle
        emitter.emitterMode = .surface
        emitter.renderMode = .additive
        // Two depths: many faint distant motes and a few brighter near ones.
        emitter.emitterCells = [
            Self.makeCell(dot: dot, count: 70, size: 2.0, speed: 6, alpha: 0.30),
            Self.makeCell(dot: dot, count: 30, size: 3.6, speed: 12, alpha: 0.55),
        ]
        // Start in the past so the field is already full on the first frame.
        emitter.beginTime = CACurrentMediaTime() - CFTimeInterval(Self.lifetime)
        layer?.addSublayer(emitter)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func layout() {
        super.layout()
        emitter.frame = bounds
        emitter.emitterPosition = CGPoint(x: bounds.midX, y: bounds.midY)
        emitter.emitterSize = bounds.size
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private static let dotPixels = 16

    private static func makeCell(
        dot: CGImage?, count: Float, size: CGFloat, speed: CGFloat, alpha: Float
    ) -> CAEmitterCell {
        let cell = CAEmitterCell()
        cell.contents = dot
        cell.birthRate = count / lifetime
        cell.lifetime = lifetime
        cell.scale = size / CGFloat(dotPixels)
        cell.scaleRange = cell.scale * 0.4
        cell.velocity = speed
        cell.velocityRange = speed * 0.5
        cell.emissionLongitude = .pi / 2  // Upward in layer coordinates.
        cell.emissionRange = .pi / 8
        cell.color = NSColor(Theme.cyan).withAlphaComponent(CGFloat(alpha)).cgColor
        cell.alphaRange = alpha * 0.4
        cell.alphaSpeed = -alpha / lifetime  // Fades out over its life.
        return cell
    }

    /// A small white disc, tinted by each cell's colour.
    private static func makeDot() -> CGImage? {
        guard let context = CGContext(
            data: nil, width: dotPixels, height: dotPixels, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fillEllipse(in: CGRect(x: 1, y: 1, width: dotPixels - 2, height: dotPixels - 2))
        return context.makeImage()
    }
}
