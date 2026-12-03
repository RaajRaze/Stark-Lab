import SwiftUI

/// Wordmark and clock.
struct StageHeader: View {
    @Environment(\.interfaceScale) private var scale

    var body: some View {
        VStack(spacing: 10 * scale) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 3 * scale) {
                    Text("STARK LAB")
                        .font(Theme.display(24 * scale, weight: .regular))
                        .tracking(7 * scale)
                        .foregroundStyle(Theme.textPrimary)
                        .shadow(color: Theme.electricBlue.opacity(0.9), radius: 9 * scale)
                    Text("PERSONAL ASSISTANT INTERFACE")
                        .font(Theme.readout(9.5 * scale))
                        .tracking(2.6 * scale)
                        .foregroundStyle(Theme.textSecondary)
                }
                Spacer()
                clock
            }
            LinearGradient(
                colors: [Theme.cyan.opacity(0.75), Theme.hairline, Theme.cyan.opacity(0.75)],
                startPoint: .leading, endPoint: .trailing)
                .frame(height: 1)
        }
    }

    private var clock: some View {
        TimelineView(.periodic(from: .now, by: 1)) { timeline in
            VStack(alignment: .trailing, spacing: 3 * scale) {
                Text(timeline.date, format: .dateTime.hour().minute().second())
                    .font(Theme.readout(22 * scale, weight: .light))
                    .monospacedDigit()
                    .foregroundStyle(Theme.textPrimary)
                Text(timeline.date.formatted(.dateTime.weekday(.wide).day().month(.wide).year()).uppercased())
                    .font(Theme.readout(9.5 * scale))
                    .tracking(2 * scale)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
    }
}

/// The bottom row: the credit in the bottom-left corner and, when there is room, the shortcuts centred.
struct StageFooterRow: View {
    let showsShortcuts: Bool
    @Environment(\.interfaceScale) private var scale

    var body: some View {
        HStack(spacing: 16 * scale) {
            CreditLine()
            if showsShortcuts {
                StageFooter()
                    .frame(maxWidth: .infinity)
                // An invisible twin on the right keeps the shortcuts in the true centre.
                CreditLine()
                    .hidden()
                    .accessibilityHidden(true)
            } else {
                Spacer(minLength: 0)
            }
        }
    }
}

/// Fixed text, so it costs nothing once laid out.
struct CreditLine: View {
    @Environment(\.interfaceScale) private var scale

    var body: some View {
        Text("Made by Raaj Penwala")
            .font(Theme.body(13 * scale))
            .foregroundStyle(Theme.textPrimary.opacity(0.85))
            .lineLimit(1)
            .fixedSize()
    }
}

struct StageFooter: View {
    @Environment(\.interfaceScale) private var scale

    var body: some View {
        Text("⌘L TALK   ·   ⌘. STOP   ·   ⌘1–4 PREVIEW STATES   ·   ⌃⌘F FULL SCREEN   ·   ⌘0 CONTROL PANEL")
            .font(Theme.readout(9.5 * scale))
            .tracking(1.4 * scale)
            .foregroundStyle(Theme.textSecondary.opacity(0.75))
            .lineLimit(1)
            .minimumScaleFactor(0.6)
    }
}
