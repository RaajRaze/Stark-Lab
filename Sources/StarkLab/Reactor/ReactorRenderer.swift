import StarkLabCore
import SwiftUI

/// Draws one reactor frame. All radii are fractions of the reactor's radius.
struct ReactorRenderer {
    let frame: ReactorFrame

    private var profile: ReactorProfile { frame.profile }

    func draw(in context: inout GraphicsContext, size: CGSize) {
        let radius = min(size.width, size.height) / 2
        guard radius > 8 else { return }
        let geometry = Geometry(
            center: CGPoint(x: size.width / 2, y: size.height / 2), radius: radius)
        let palette = ReactorPalette(profile: profile)

        context.blendMode = .plusLighter  // Overlapping light adds up.

        drawHalo(&context, geometry, palette)
        drawEnergyRings(&context, geometry, palette)
        drawTickRing(&context, geometry, palette)
        drawSegmentedRing(&context, geometry, palette)
        drawDashedRing(&context, geometry, palette)
        drawSignalBars(&context, geometry, palette)
        drawProcessingOrbits(&context, geometry, palette)
        drawCoils(&context, geometry, palette)
        drawCore(&context, geometry, palette)
        drawOrbitingParticles(&context, geometry, palette)
    }

    // MARK: - Layers

    private func drawHalo(_ context: inout GraphicsContext, _ g: Geometry, _ p: ReactorPalette) {
        let strength = profile.glow * (0.85 + 0.15 * frame.breath) + 0.10 * frame.level
        context.fill(
            g.circle(1),
            with: .radialGradient(
                Gradient(stops: [
                    .init(color: p.accent.color.opacity(0.28 * strength), location: 0),
                    .init(color: p.accent.color.opacity(0.10 * strength), location: 0.52),
                    .init(color: .clear, location: 1),
                ]),
                center: g.center, startRadius: 0, endRadius: g.radius))
    }

    private func drawEnergyRings(_ context: inout GraphicsContext, _ g: Geometry, _ p: ReactorPalette) {
        let count = 3
        for index in 0..<count {
            let progress = Self.wrap(frame.ripplePhase + Double(index) / Double(count))
            let fade = sin(progress * .pi) * profile.ripple
            let ring = g.circle(0.36 + 0.62 * progress)
            context.stroke(ring, with: .color(p.accent.color.opacity(0.13 * fade)),
                           lineWidth: g.radius * 0.030)
            context.stroke(ring, with: .color(p.highlight.color.opacity(0.55 * fade)),
                           lineWidth: 1.2)
        }
    }

    private func drawTickRing(_ context: inout GraphicsContext, _ g: Geometry, _ p: ReactorPalette) {
        let count = 144
        let offset = frame.rotation * 0.12
        var minor = Path()
        var major = Path()
        for index in 0..<count {
            let angle = Double(index) / Double(count) * 2 * .pi + offset
            if index.isMultiple(of: 12) {
                major.move(to: g.point(angle, 0.925))
                major.addLine(to: g.point(angle, 0.990))
            } else {
                minor.move(to: g.point(angle, 0.945))
                minor.addLine(to: g.point(angle, 0.972))
            }
        }
        context.stroke(minor, with: .color(p.accent.color.opacity(0.30 + 0.20 * profile.glow)),
                       lineWidth: 1)
        context.stroke(major, with: .color(p.highlight.color.opacity(0.80)), lineWidth: 2)
        context.stroke(g.circle(0.915), with: .color(p.accent.color.opacity(0.22)), lineWidth: 1)
    }

    private func drawSegmentedRing(_ context: inout GraphicsContext, _ g: Geometry, _ p: ReactorPalette) {
        let segments: [(start: Double, sweep: Double)] = [
            (0.00, 1.55), (1.80, 0.50), (2.55, 1.20), (4.10, 0.22), (4.52, 1.45),
        ]
        let offset = -frame.rotation * 0.55
        for segment in segments {
            let arc = g.arc(0.855, from: segment.start + offset, sweep: segment.sweep)
            context.stroke(arc, with: .color(p.accent.color.opacity(0.14 * profile.glow)),
                           lineWidth: g.radius * 0.050)
            context.stroke(arc, with: .color(p.accent.color.opacity(0.80)),
                           lineWidth: max(g.radius * 0.012, 1.5))
            // A bright cap at the leading end of each segment.
            let cap = g.arc(0.855, from: segment.start + offset, sweep: 0.055)
            context.stroke(cap, with: .color(p.highlight.color),
                           lineWidth: max(g.radius * 0.024, 2))
        }
    }

    private func drawDashedRing(_ context: inout GraphicsContext, _ g: Geometry, _ p: ReactorPalette) {
        var dashes = Path()
        let count = 72
        let offset = frame.rotation * 0.35
        for index in 0..<count where index % 18 < 14 {
            let start = Double(index) / Double(count) * 2 * .pi + offset
            dashes.addPath(g.arc(0.795, from: start, sweep: 0.045))
        }
        context.stroke(dashes, with: .color(p.highlight.color.opacity(0.42)), lineWidth: 1.5)
    }

    private func drawSignalBars(_ context: inout GraphicsContext, _ g: Geometry, _ p: ReactorPalette) {
        let count = 128
        var bars = Path()
        for index in 0..<count {
            let angle = Double(index) / Double(count) * 2 * .pi - .pi / 2
            // Mirrored left and right so the pattern reads as a voice print.
            let mirrored = Double(min(index, count - index))
            let shape = abs(sin(mirrored * 0.43 + frame.time * 5.2)
                * sin(mirrored * 0.137 - frame.time * 3.4))
            let length = 0.008 + 0.012 * profile.signal + 0.135 * frame.level * shape
            bars.move(to: g.point(angle, 0.585))
            bars.addLine(to: g.point(angle, 0.585 + length))
        }
        context.stroke(
            bars, with: .color(p.highlight.color.opacity(0.35 + 0.55 * profile.signal)),
            style: StrokeStyle(lineWidth: max(g.radius * 0.008, 1), lineCap: .round))
        context.stroke(g.circle(0.565), with: .color(p.accent.color.opacity(0.40)), lineWidth: 1)
    }

    private func drawProcessingOrbits(_ context: inout GraphicsContext, _ g: Geometry, _ p: ReactorPalette) {
        guard profile.orbit > 0.01 else { return }
        let orbits: [(radius: Double, speed: Double, offset: Double)] = [
            (0.760, 2.4, 0.0), (0.690, -3.1, 2.1), (0.885, 1.7, 4.0),
        ]
        let trailSteps = 16
        let stepSweep = 0.085
        for orbit in orbits {
            let head = frame.rotation * orbit.speed + orbit.offset
            let direction: Double = orbit.speed > 0 ? 1 : -1
            for step in 0..<trailSteps {
                let fade = 1 - Double(step) / Double(trailSteps)
                let start = head - direction * Double(step + 1) * stepSweep
                context.stroke(
                    g.arc(orbit.radius, from: start, sweep: stepSweep),
                    with: .color(p.highlight.color.opacity(fade * fade * profile.orbit * 0.9)),
                    lineWidth: max(g.radius * 0.014 * fade, 0.8))
            }
            context.fill(g.dot(at: head, orbit.radius, size: 0.016),
                         with: .color(p.highlight.color.opacity(profile.orbit)))
        }
    }

    private func drawCoils(_ context: inout GraphicsContext, _ g: Geometry, _ p: ReactorPalette) {
        let count = 10
        let slot = 2 * Double.pi / Double(count)
        let offset = frame.rotation * 0.22
        for index in 0..<count {
            let start = Double(index) * slot + offset
            let coil = g.sector(inner: 0.395, outer: 0.520, from: start, sweep: slot * 0.78)
            // While thinking, a highlight sweeps around the coils.
            let sweep = pow(max(0, cos(start - frame.rotation * 2.6)), 6) * profile.orbit
            let fill = 0.08 + 0.18 * profile.glow * frame.breath + 0.14 * frame.level + 0.45 * sweep
            context.fill(coil, with: .color(p.accent.color.opacity(fill)))
            context.stroke(coil, with: .color(p.highlight.color.opacity(0.55)), lineWidth: 1.2)
        }
        context.stroke(g.circle(0.545), with: .color(p.accent.color.opacity(0.65)), lineWidth: 1.5)
        context.stroke(g.circle(0.370), with: .color(p.highlight.color.opacity(0.75)),
                       lineWidth: max(g.radius * 0.010, 1.5))

        var notches = Path()
        for index in 0..<3 {
            let start = Double(index) * 2 * .pi / 3 - frame.rotation * 0.8
            notches.addPath(g.arc(0.335, from: start, sweep: 1.35))
        }
        context.stroke(notches, with: .color(p.accent.color.opacity(0.75)), lineWidth: 2)
    }

    private func drawCore(_ context: inout GraphicsContext, _ g: Geometry, _ p: ReactorPalette) {
        let swell = 1 + 0.10 * profile.pulseDepth * (frame.breath - 0.5) * 2 + 0.09 * frame.level
        let coreRadius = 0.300 * swell
        context.fill(
            g.circle(coreRadius),
            with: .radialGradient(
                Gradient(stops: [
                    .init(color: .white.opacity(0.95 * profile.glow), location: 0),
                    .init(color: p.highlight.color.opacity(0.90 * profile.glow), location: 0.20),
                    .init(color: p.accent.color.opacity(0.55 * profile.glow), location: 0.52),
                    .init(color: .clear, location: 1),
                ]),
                center: g.center, startRadius: 0, endRadius: g.radius * coreRadius))
        context.stroke(g.circle(0.145 * swell), with: .color(p.highlight.color.opacity(0.85)),
                       lineWidth: 1.5)

        var triangle = Path()
        for index in 0..<3 {
            let angle = Double(index) * 2 * .pi / 3 - .pi / 2 + frame.rotation * 0.4
            let point = g.point(angle, 0.235)
            if index == 0 { triangle.move(to: point) } else { triangle.addLine(to: point) }
        }
        triangle.closeSubpath()
        context.stroke(triangle, with: .color(p.highlight.color.opacity(0.40)), lineWidth: 1.2)
    }

    private func drawOrbitingParticles(_ context: inout GraphicsContext, _ g: Geometry, _ p: ReactorPalette) {
        for index in 0..<70 {
            let seed = Double(index)
            let orbit = 0.57 + 0.42 * Self.noise(seed, 1)
            let speed = (0.04 + 0.13 * Self.noise(seed, 2)) * (index.isMultiple(of: 2) ? 1 : -1)
            let angle = Self.noise(seed, 3) * 2 * .pi + frame.driftTime * speed
            let twinkle = 0.5 + 0.5 * sin(frame.time * (0.8 + 2 * Self.noise(seed, 4)) + seed)
            context.fill(
                g.dot(at: angle, orbit, size: 0.003 + 0.006 * Self.noise(seed, 5)),
                with: .color(p.highlight.color.opacity((0.15 + 0.65 * twinkle) * profile.glow)))
        }
    }

    // MARK: - Helpers

    /// The fractional part, also correct for negative values.
    static func wrap(_ value: Double) -> Double { value - value.rounded(.down) }

    /// A repeatable pseudo-random value in 0..<1, so particles need no storage.
    static func noise(_ seed: Double, _ channel: Double) -> Double {
        wrap(sin(seed * 12.9898 + channel * 78.233) * 43758.5453)
    }

    struct Geometry {
        let center: CGPoint
        let radius: CGFloat

        func point(_ angle: Double, _ fraction: Double) -> CGPoint {
            CGPoint(x: center.x + radius * fraction * cos(angle),
                    y: center.y + radius * fraction * sin(angle))
        }

        func circle(_ fraction: Double) -> Path {
            let r = radius * fraction
            return Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
        }

        func dot(at angle: Double, _ fraction: Double, size: Double) -> Path {
            let position = point(angle, fraction)
            let d = max(radius * size * 2, 1.5)
            return Path(ellipseIn: CGRect(x: position.x - d / 2, y: position.y - d / 2, width: d, height: d))
        }

        func arc(_ fraction: Double, from start: Double, sweep: Double) -> Path {
            var path = Path()
            // The explicit move keeps arcs separate when paths are combined.
            // Without it, `addPath` joins them with straight chords.
            path.move(to: point(start, fraction))
            path.addArc(center: center, radius: radius * fraction, startAngle: .radians(start),
                        endAngle: .radians(start + sweep), clockwise: false)
            return path
        }

        func sector(inner: Double, outer: Double, from start: Double, sweep: Double) -> Path {
            var path = arc(outer, from: start, sweep: sweep)
            path.addArc(center: center, radius: radius * inner, startAngle: .radians(start + sweep),
                        endAngle: .radians(start), clockwise: true)
            path.closeSubpath()
            return path
        }
    }
}
