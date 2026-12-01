import Darwin
import Foundation
import Observation

/// Real readings from this Mac for the telemetry column.
@MainActor
@Observable
final class SystemMonitor {
    /// Whole-machine CPU load, 0...1. Nil until two samples exist.
    private(set) var cpuLoad: Double?
    private(set) var cpuHistory: [Double] = []
    /// Physical memory in use, 0...1.
    private(set) var memoryLoad: Double?
    private(set) var thermalState: ProcessInfo.ThermalState = .nominal
    private(set) var uptime: TimeInterval = 0
    private(set) var isLowPowerMode = false

    static let historyLength = 48

    @ObservationIgnored private var previousTicks: (busy: UInt64, total: UInt64)?
    @ObservationIgnored private var sampling: Task<Void, Never>?

    var totalMemoryGigabytes: Double {
        Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824
    }

    func start() {
        guard sampling == nil else { return }
        sampling = Task { [weak self] in
            while !Task.isCancelled {
                self?.sample()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    private func sample() {
        if let ticks = Self.cpuTicks() {
            if let previous = previousTicks, ticks.total > previous.total {
                let load = Double(ticks.busy &- previous.busy) / Double(ticks.total - previous.total)
                cpuLoad = min(max(load, 0), 1)
                cpuHistory.append(cpuLoad ?? 0)
                if cpuHistory.count > Self.historyLength { cpuHistory.removeFirst() }
            }
            previousTicks = ticks
        }
        memoryLoad = Self.memoryInUse()
        thermalState = ProcessInfo.processInfo.thermalState
        uptime = ProcessInfo.processInfo.systemUptime
        isLowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
    }

    private static func cpuTicks() -> (busy: UInt64, total: UInt64)? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(
            MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let user = UInt64(info.cpu_ticks.0)
        let system = UInt64(info.cpu_ticks.1)
        let idle = UInt64(info.cpu_ticks.2)
        let nice = UInt64(info.cpu_ticks.3)
        let busy = user + system + nice
        return (busy, busy + idle)
    }

    /// App, wired and compressed memory: the same parts Activity Monitor counts.
    private static func memoryInUse() -> Double? {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(
            MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &stats) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let appPages = Int64(stats.internal_page_count) - Int64(stats.purgeable_count)
        let pages = max(appPages, 0) + Int64(stats.wire_count) + Int64(stats.compressor_page_count)
        let used = Double(pages) * Double(getpagesize())
        return min(used / Double(ProcessInfo.processInfo.physicalMemory), 1)
    }
}
