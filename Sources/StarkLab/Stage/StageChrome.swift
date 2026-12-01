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
