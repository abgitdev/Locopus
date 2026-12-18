import Foundation
import Darwin
import IOKit
import SwiftUI

struct MacTelemetry {
    struct Volume {
        let name: String
        let free: Int64
        let total: Int64
    }

    var cpuLoad: Double?
    var memoryUsed: Int64?
    var volume: Volume?
    var cpuTemperature: Double?
    var gpuTemperature: Double?
    var thermalState: ProcessInfo.ThermalState?
    var watts: Double?
    var readsInputPower = false
}

actor MacTelemetrySampler {
    private var previousCPU: host_cpu_load_info_data_t?
    private let chip: String = {
        var buffer = [UInt8](repeating: 0, count: 128)
        var length = buffer.count
        guard sysctlbyname("machdep.cpu.brand_string", &buffer, &length, nil, 0) == 0 else { return "" }
        return String(decoding: buffer.prefix { $0 != 0 }, as: UTF8.self)
    }()

    func sample(modelPath: String) -> MacTelemetry {
        var result = MacTelemetry()
        result.cpuLoad = cpuLoad()
        result.memoryUsed = memoryUsed()
        result.thermalState = ProcessInfo.processInfo.thermalState
        let url = modelPath.isEmpty ? FileManager.default.homeDirectoryForCurrentUser : URL(fileURLWithPath: modelPath)
        if let values = try? url.resourceValues(forKeys: [.volumeNameKey, .volumeAvailableCapacityKey, .volumeTotalCapacityKey]),
           let free = values.volumeAvailableCapacity, let total = values.volumeTotalCapacity, total > 0 {
            result.volume = .init(name: values.volumeName ?? "", free: Int64(free), total: Int64(total))
        }
        if let sensors = SMCSensors() {
            let temperature = MacChipTemperature.read(chip: chip, sensor: sensors.read)
            result.cpuTemperature = temperature.cpu
            result.gpuTemperature = temperature.gpu
            if let watts = sensors.positiveReading("PSTR") {
                result.watts = watts
            } else {
                result.watts = sensors.positiveReading("PDTR") ?? sensors.positiveReading("PD0R")
                result.readsInputPower = result.watts != nil
            }
        }
        return result
    }

    private func cpuLoad() -> Double? {
        var info = host_cpu_load_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.size)
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let code = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard code == KERN_SUCCESS else { return nil }
        let previous = previousCPU?.cpu_ticks
        previousCPU = info
        guard let previous else { return nil }
        let current = info.cpu_ticks
        let busy = Double(current.0 &- previous.0) + Double(current.1 &- previous.1) + Double(current.3 &- previous.3)
        let total = busy + Double(current.2 &- previous.2)
        return total > 0 ? busy / total : nil
    }

    private func memoryUsed() -> Int64? {
        var info = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.size)
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let code = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        guard code == KERN_SUCCESS else { return nil }
        // App memory, wired memory and physical pages used by the compressor.
        let app = max(0, Int64(info.internal_page_count) - Int64(info.purgeable_count))
        let used = app + Int64(info.wire_count) + Int64(info.compressor_page_count)
        return min(used * Int64(vm_kernel_page_size), Int64(ProcessInfo.processInfo.physicalMemory))
    }
}

enum MacChipTemperature {
    // Core sensor groups for the M4 family.
    static func read(chip: String, sensor: (String) -> Double?) -> (cpu: Double?, gpu: Double?) {
        let gpuKeys: [String]
        let commonGPUKeys = ["Tg0K", "Tg0L", "Tg0d", "Tg0e", "Tg0j", "Tg0k"]
        switch chip {
        case "Apple M4": gpuKeys = ["Tg0G", "Tg0H"] + commonGPUKeys
        case "Apple M4 Pro", "Apple M4 Max": gpuKeys = ["Tg1U", "Tg1k"] + commonGPUKeys
        default: return (nil, nil)
        }
        let cpuKeys = ["Tp01", "Tp05", "Tp09", "Tp0D", "Tp0V", "Tp0Y", "Tp0b", "Tp0e", "Te05", "Te0S", "Te09", "Te0H"]
        return (average(cpuKeys.compactMap(sensor)), average(gpuKeys.compactMap(sensor)))
    }

    private static func average(_ values: [Double]) -> Double? {
        // Inactive slots on this sensor map can report exactly 40 °C.
        let valid = values.filter { (15...125).contains($0) && $0 != 40 }
        guard valid.count >= 2 else { return nil }
        return valid.reduce(0, +) / Double(valid.count)
    }
}

private final class SMCSensors {
    private let connection: io_connect_t

    init?() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != IO_OBJECT_NULL else { return nil }
        defer { IOObjectRelease(service) }
        var opened: io_connect_t = IO_OBJECT_NULL
        guard IOServiceOpen(service, mach_task_self_, 0, &opened) == KERN_SUCCESS else { return nil }
        connection = opened
    }

    deinit { IOServiceClose(connection) }

    func positiveReading(_ key: String) -> Double? {
        guard let value = read(key), value > 0 else { return nil }
        return value
    }

    // Read-only AppleSMC key protocol. Unsupported keys and wire formats have no value.
    func read(_ key: String) -> Double? {
        let field = key.utf8.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        // 80-byte SMCParamStruct: key at 0, key info at 28, result at 40,
        // command at 42, and up to 32 bytes of payload at 48.
        var request = [UInt8](repeating: 0, count: 80)
        request.withUnsafeMutableBytes { $0.storeBytes(of: field.littleEndian, as: UInt32.self) }
        request[42] = 9 // Get key info.
        guard let info = call(request) else { return nil }
        let length = Int(info[28])
        guard length == 2 || length == 4 else { return nil }
        let type = info.withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: 32, as: UInt32.self)) }
        request[28] = info[28]
        request[42] = 5 // Read key.
        guard let data = call(request) else { return nil }

        switch (length, type) {
        case (4, 0x666C7420): // flt
            let bits = data.withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: 48, as: UInt32.self)) }
            let value = Double(Float(bitPattern: bits))
            return value.isFinite ? value : nil
        case (2, 0x73703738): // sp78
            return Double(Int16(bitPattern: (UInt16(data[48]) << 8) | UInt16(data[49]))) / 256
        default:
            return nil
        }
    }

    private func call(_ request: [UInt8]) -> [UInt8]? {
        var output = [UInt8](repeating: 0, count: request.count)
        var length = output.count
        let code = request.withUnsafeBytes { input in
            output.withUnsafeMutableBytes { buffer in
                IOConnectCallStructMethod(connection, 2, input.baseAddress, input.count, buffer.baseAddress, &length)
            }
        }
        return code == KERN_SUCCESS && length == output.count && output[40] == 0 ? output : nil
    }
}

struct TelemetryTile: View {
    let modelPath: String
    #if RENDER_TEST
    private let totalMemory: Int64 = 32 * 1024 * 1024 * 1024
    private let data = MacTelemetry(cpuLoad: 0.38, memoryUsed: 19 * 1024 * 1024 * 1024,
                                   volume: .init(name: "", free: 118_000_000_000, total: 256_000_000_000),
                                   cpuTemperature: 54, gpuTemperature: 48, thermalState: .nominal, watts: 18.4)
    #else
    @State private var sampler = MacTelemetrySampler()
    @State private var data = MacTelemetry()
    private let totalMemory = Int64(ProcessInfo.processInfo.physicalMemory)
    #endif

    var body: some View {
        Tile(compact: true) {
            HStack {
                Label(tr("telemetry.title"), systemImage: "gauge.with.dots.needle.50percent").font(.headline)
                Spacer()
                Text(tr("telemetry.thermal", tr(thermalKey)))
                    .font(.callout)
                    .foregroundStyle(data.thermalState == .serious || data.thermalState == .critical ? Color.orange : .secondary)
            }
            let volume = data.volume
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 10) {
                GridRow {
                    reading("telemetry.cpu", percent(data.cpuLoad), tr("telemetry.cpu.note"))
                    reading("telemetry.ram", percent(data.memoryUsed.map { Double($0) / Double(totalMemory) }),
                            data.memoryUsed.map { tr("telemetry.ram.used", bytes($0, style: .memory), bytes(totalMemory, style: .memory)) }
                            ?? tr("telemetry.ram.note", bytes(totalMemory, style: .memory)))
                    reading("telemetry.ssd", volume.map { tr("telemetry.ssd.free", bytes($0.free)) } ?? "—",
                            volume.map { $0.name.isEmpty ? tr("telemetry.ssd.total", bytes($0.total)) :
                                tr("telemetry.ssd.note", $0.name, bytes($0.total)) } ?? tr("telemetry.ssd.missing"))
                }
                GridRow {
                    temperatureReading("telemetry.cpu.temp", data.cpuTemperature)
                    temperatureReading("telemetry.gpu.temp", data.gpuTemperature)
                    reading("telemetry.power", data.watts.map { tr("telemetry.watts", number($0, places: 1)) } ?? "—",
                            tr(data.watts == nil ? "telemetry.sensor.missing" :
                               data.readsInputPower ? "telemetry.power.input" : "telemetry.power.system"))
                }
            }
        }
        #if !RENDER_TEST
        .task(id: modelPath) {
            while !Task.isCancelled {
                let sample = await sampler.sample(modelPath: modelPath)
                guard !Task.isCancelled else { return }
                data = sample
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
            }
        }
        #endif
    }

    private func reading(_ key: String, _ value: String, _ note: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(tr(key)).font(.callout).foregroundStyle(.secondary)
            Text(value).font(.headline.monospacedDigit())
            Text(note).font(.caption).foregroundStyle(.secondary)
        }
        .lineLimit(1).truncationMode(.tail)
        .frame(maxWidth: .infinity, alignment: .leading)
        .help(note)
        .accessibilityElement(children: .combine)
    }

    private func number(_ value: Double, places: Int = 0) -> String {
        value.formatted(.number.locale(Language.locale).precision(.fractionLength(places)))
    }

    private func bytes(_ value: Int64, style: ByteCountFormatStyle.Style = .file) -> String {
        value.formatted(.byteCount(style: style).locale(Language.locale))
    }

    private func percent(_ value: Double?) -> String {
        value.map { $0.formatted(.percent.locale(Language.locale).precision(.fractionLength(0))) } ?? "—"
    }

    private func temperatureReading(_ key: String, _ value: Double?) -> some View {
        reading(key, value.map { tr("telemetry.celsius", number($0)) } ?? "—",
                tr(value == nil ? "telemetry.temp.unavailable" : "telemetry.temp.note"))
    }

    private var thermalKey: String {
        guard let state = data.thermalState else { return "thermal.unknown" }
        switch state {
        case .nominal: return "thermal.normal"
        case .fair: return "thermal.fair"
        case .serious: return "thermal.serious"
        case .critical: return "thermal.critical"
        @unknown default: return "thermal.unknown"
        }
    }
}
