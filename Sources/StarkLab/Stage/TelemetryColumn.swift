import StarkLabCore
import SwiftUI

/// Live readings from this Mac, and which assistant modules exist so far.
struct TelemetryColumn: View {
    @Environment(\.interfaceScale) private var scale

    var body: some View {
        VStack(spacing: 18 * scale) {
            SystemPanel()
            ModulesPanel()
            Spacer(minLength: 0)
        }
    }
}

private struct SystemPanel: View {
    @Environment(SystemMonitor.self) private var monitor
    @Environment(\.interfaceScale) private var scale

    var body: some View {
        HUDPanel(title: "SYSTEM", trailing: "LIVE") {
            Gauge(label: "CPU LOAD", value: monitor.cpuLoad)
            Sparkline(values: monitor.cpuHistory)
                .frame(height: 44 * scale)
            Gauge(
                label: "MEMORY  \(Int(monitor.totalMemoryGigabytes.rounded())) GB",
                value: monitor.memoryLoad)
            ReadoutRow(label: "THERMAL", value: thermalText,
                       isWarning: monitor.thermalState == .serious || monitor.thermalState == .critical)
            ReadoutRow(label: "UPTIME", value: uptimeText)
            ReadoutRow(label: "LOW POWER MODE", value: monitor.isLowPowerMode ? "ON" : "OFF")
        }
    }

    private var thermalText: String {
        switch monitor.thermalState {
        case .nominal: "NOMINAL"
        case .fair: "FAIR"
        case .serious: "SERIOUS"
        case .critical: "CRITICAL"
        @unknown default: "UNKNOWN"
        }
    }

    private var uptimeText: String {
        let minutes = Int(monitor.uptime) / 60
        return "\(minutes / 1440)D \(minutes / 60 % 24)H \(minutes % 60)M"
    }
}

private struct ModulesPanel: View {
    @Environment(SystemSpeechInput.self) private var speechInput
    @Environment(SystemSpeechOutput.self) private var speechOutput
    @Environment(IntelligenceMonitor.self) private var intelligence
    @Environment(ChatGPTAccount.self) private var chatGPT
    @Environment(ClapListener.self) private var clapListener
    @Environment(AssistantSession.self) private var session

    /// With ChatGPT on, either model may answer, so this names the one that gave the newest reply.
    private var chatGPTStatus: String {
        guard chatGPT.isSignedIn else { return "SIGN IN AGAIN" }
        return switch ConversationMessage.newestAnswerer(in: session.messages) {
        case .apple: "APPLE"
        case .chatGPT: "CHATGPT"
        case nil: "AUTO"
        }
    }

    private var inputStatus: String {
        switch speechInput.availability {
        case .willAsk: "NEEDS PERMISSION"
        case .ready: "PUSH TO TALK"
        case .notAllowed: "NOT ALLOWED"
        case .unavailable: "UNAVAILABLE"
        }
    }

    private var clapStatus: String {
        switch clapListener.status {
        case .off: "OFF"
        case .waitingForPermission: "NEEDS PERMISSION"
        case .listening: "MIC ON"
        case .paused: "PAUSED"
        case .notAllowed: "NOT ALLOWED"
        case .failed: "FAILED"
        }
    }

    var body: some View {
        HUDPanel(title: "MODULES") {
            ModuleRow(name: "INTERFACE", isOnline: true)
            ModuleRow(name: "VOICE INPUT", isOnline: speechInput.availability == .ready,
                      status: inputStatus)
            ModuleRow(name: "SPEECH OUTPUT", isOnline: speechOutput.isEnabled,
                      status: speechOutput.isEnabled ? "ONLINE" : "MUTED")
            ModuleRow(name: "INTELLIGENCE",
                      isOnline: chatGPT.answersWithChatGPT ? chatGPT.isSignedIn : intelligence.status == .ready,
                      status: chatGPT.answersWithChatGPT ? chatGPTStatus : intelligence.status.label)
            ModuleRow(name: "AUTOMATION", isOnline: true, status: "APPS AND SKILLS")
            ModuleRow(name: "CLAP TO RETURN", isOnline: clapListener.status == .listening,
                      status: clapStatus)
        }
    }
}

struct ModuleRow: View {
    let name: String
    let isOnline: Bool
    /// Replaces the default wording, e.g. when a module is only partly built.
    var status: String?
    @Environment(\.interfaceScale) private var scale

    var body: some View {
        HStack(spacing: 8 * scale) {
            Circle()
                .fill(isOnline ? Theme.cyan : Theme.textSecondary.opacity(0.30))
                .frame(width: 6 * scale, height: 6 * scale)
                .shadow(color: isOnline ? Theme.cyan : .clear, radius: 4)
            ReadoutRow(label: name, value: status ?? (isOnline ? "ONLINE" : "NOT CONNECTED"))
        }
        .accessibilityElement(children: .combine)
    }
}

private struct ReadoutRow: View {
    let label: String
    let value: String
    var isWarning = false
    @Environment(\.interfaceScale) private var scale

    var body: some View {
        HStack {
            Text(label).foregroundStyle(Theme.textSecondary)
            Spacer(minLength: 6)
            Text(value).foregroundStyle(isWarning ? Theme.warning : Theme.textPrimary)
        }
        .font(Theme.readout(10.5 * scale))
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }
}

private struct Gauge: View {
    let label: String
    let value: Double?
    @Environment(\.interfaceScale) private var scale

    var body: some View {
        VStack(spacing: 6 * scale) {
            ReadoutRow(label: label, value: value.map { "\(Int(($0 * 100).rounded()))%" } ?? "—")
            HStack(spacing: 2) {
                ForEach(0..<28, id: \.self) { index in
                    Rectangle().fill(
                        Double(index) / 28 < (value ?? 0) ? Theme.cyan : Theme.electricBlue.opacity(0.16))
                }
            }
            .frame(height: 5 * scale)
            .animation(.easeOut(duration: 0.5), value: value)
            .accessibilityHidden(true)
        }
    }
}

private struct Sparkline: View {
    let values: [Double]

    var body: some View {
        Canvas { context, size in
            guard values.count > 1 else { return }
            let step = size.width / CGFloat(SystemMonitor.historyLength - 1)
            let startX = size.width - step * CGFloat(values.count - 1)
            var line = Path()
            for (index, value) in values.enumerated() {
                let point = CGPoint(
                    x: startX + CGFloat(index) * step,
                    y: size.height - 1 - CGFloat(value) * (size.height - 2))
                if index == 0 { line.move(to: point) } else { line.addLine(to: point) }
            }
            var area = line
            area.addLine(to: CGPoint(x: size.width, y: size.height))
            area.addLine(to: CGPoint(x: startX, y: size.height))
            area.closeSubpath()
            context.fill(area, with: .linearGradient(
                Gradient(colors: [Theme.electricBlue.opacity(0.35), .clear]),
                startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            context.stroke(line, with: .color(Theme.cyan), lineWidth: 1.2)
        }
        .accessibilityHidden(true)
    }
}
