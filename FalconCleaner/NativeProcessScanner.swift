import Foundation
import Darwin

#if APPSTORE
/// Samples public BSD and Mach interfaces without launching command-line helpers.
actor NativeProcessScanner {
    static let shared = NativeProcessScanner()

    struct Entry: Sendable {
        let pid: Int32
        let name: String
        let path: String?
        let coreCPU: Double?
        let memory: Int64?
    }

    struct Snapshot: Sendable {
        let entries: [Entry]
        let cpu: Double?
        let memoryUsed: Int64?
        let memoryTotal: Int64
    }

    private struct Sample {
        let start: timeval
        let time: UInt64
        let cpu: UInt64
    }

    private var previous: [Int32: Sample] = [:]
    private var previousTicks: [UInt32]?
    private let host = mach_host_self()

    deinit {
        mach_port_deallocate(mach_task_self_, host)
    }

    func scan() throws -> Snapshot {
        let records = try processRecords()
        var current: [Int32: Sample] = [:]
        let entries = records.map { record in
            let pid = record.kp_proc.p_pid
            let name = withUnsafeBytes(of: record.kp_proc.p_comm) { bytes in
                String(decoding: bytes.prefix(while: { $0 != 0 }), as: UTF8.self)
            }
            var task = proc_taskinfo()
            let size = MemoryLayout<proc_taskinfo>.size
            let readable = proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &task, Int32(size)) == size
            var cpu: Double?
            var memory: Int64?
            if readable {
                let sample = Sample(start: record.kp_proc.p_starttime,
                                    time: mach_absolute_time(),
                                    cpu: task.pti_total_user &+ task.pti_total_system)
                if let old = previous[pid], old.start.tv_sec == sample.start.tv_sec,
                   old.start.tv_usec == sample.start.tv_usec, sample.time > old.time,
                   sample.cpu >= old.cpu {
                    // Both counters use Mach absolute time units, so the ratio needs no conversion.
                    cpu = Double(sample.cpu - old.cpu) / Double(sample.time - old.time) * 100
                }
                current[pid] = sample
                memory = Int64(clamping: task.pti_resident_size)
            }
            var pathBytes = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
            let pathLength = proc_pidpath(pid, &pathBytes, UInt32(pathBytes.count))
            let path = pathLength > 0 ? pathBytes.withUnsafeBytes { bytes in
                String(decoding: bytes.prefix(while: { $0 != 0 }), as: UTF8.self)
            } : nil
            return Entry(pid: pid, name: path.map { URL(fileURLWithPath: $0).lastPathComponent } ?? name,
                         path: path, coreCPU: cpu, memory: memory)
        }
        previous = current
        return Snapshot(entries: entries, cpu: systemCPU(), memoryUsed: systemMemory(),
                        memoryTotal: Int64(clamping: ProcessInfo.processInfo.physicalMemory))
    }

    private func processRecords() throws -> [kinfo_proc] {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0]
        // The process count can grow between the size query and the actual read.
        for _ in 0..<3 {
            var size = 0
            guard sysctl(&mib, 3, nil, &size, nil, 0) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            let stride = MemoryLayout<kinfo_proc>.stride
            var records = [kinfo_proc](repeating: kinfo_proc(), count: size / stride + 128)
            size = records.count * stride
            let result = records.withUnsafeMutableBytes { sysctl(&mib, 3, $0.baseAddress, &size, nil, 0) }
            if result == 0 { return Array(records.prefix(size / stride)) }
            if errno != ENOMEM { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        }
        throw POSIXError(.ENOMEM)
    }

    private func systemCPU() -> Double? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { previousTicks = nil; return nil }
        let ticks = [info.cpu_ticks.0, info.cpu_ticks.1, info.cpu_ticks.2, info.cpu_ticks.3]
        defer { previousTicks = ticks }
        guard let old = previousTicks else { return nil }
        let deltas = zip(ticks, old).map { UInt64($0 &- $1) }
        let total = deltas.reduce(0, +)
        guard total > 0 else { return nil }
        return Double(total - deltas[Int(CPU_STATE_IDLE)]) / Double(total) * 100
    }

    private func systemMemory() -> Int64? {
        var info = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        var pageSize: vm_size_t = 0
        guard result == KERN_SUCCESS, host_page_size(host, &pageSize) == KERN_SUCCESS else { return nil }
        let free = (UInt64(info.free_count) + UInt64(info.speculative_count)) * UInt64(pageSize)
        return Int64(clamping: ProcessInfo.processInfo.physicalMemory - min(free, ProcessInfo.processInfo.physicalMemory))
    }
}
#endif
