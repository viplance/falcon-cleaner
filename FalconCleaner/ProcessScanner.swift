import Foundation
import AppKit

/// Uses native sampling in App Sandbox and top in the Developer ID build.
final class ProcessScanner {
    static let shared = ProcessScanner()
    private init() {}

    private struct RawProcess {
        let pid: Int32
        let cpu: Double?
        let memory: Int64?
        let name: String
    }

    struct ScanResult {
        let processes: [SystemProcess]
        let load: SystemLoad
        var errorMessage: String? = nil
    }

    func scan() async -> ScanResult {
#if APPSTORE
        do {
            let snapshot = try await NativeProcessScanner.shared.scan()
            let cores = max(1, ProcessInfo.processInfo.activeProcessorCount)
            let items = snapshot.entries.map {
                RawProcess(pid: $0.pid, cpu: $0.coreCPU, memory: $0.memory, name: $0.name)
            }
            let paths = Dictionary(uniqueKeysWithValues: snapshot.entries.compactMap { entry in
                entry.path.map { (entry.pid, $0) }
            })
            let processes = attachAppInfo(items, paths: paths)
            return ScanResult(processes: processes,
                              load: SystemLoad(cpuUsedPercent: snapshot.cpu, memoryUsed: snapshot.memoryUsed,
                                               memoryTotal: snapshot.memoryTotal, coreCount: cores))
        } catch {
            return ScanResult(processes: [], load: .zero,
                              errorMessage: "Could not read processes. \(error.localizedDescription)")
        }
#else
        async let topOutput = runTop()
        async let pathMap = runPS()
        let (raw, load) = parse(await topOutput)
        let paths = await pathMap
        let processes = await MainActor.run { attachAppInfo(raw, paths: paths) }
        return ScanResult(processes: processes, load: load)
#endif
    }

#if !APPSTORE
    /// Maps pid -> full executable path via `ps` (works for root-owned processes too).
    private func runPS() async -> [Int32: String] {
        let output: String = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/bin/ps")
                process.arguments = ["-axo", "pid=,comm=", "-ww"]
                let pipe = Pipe()
                process.standardOutput = pipe
                process.standardError = Pipe()
                do {
                    try process.run()
                } catch {
                    continuation.resume(returning: "")
                    return
                }
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                continuation.resume(returning: String(data: data, encoding: .utf8) ?? "")
            }
        }

        var map: [Int32: String] = [:]
        for line in output.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard let spaceIndex = trimmed.firstIndex(of: " ") else { continue }
            guard let pid = Int32(trimmed[..<spaceIndex]) else { continue }
            let path = trimmed[trimmed.index(after: spaceIndex)...].trimmingCharacters(in: .whitespaces)
            if !path.isEmpty { map[pid] = path }
        }
        return map
    }

    // MARK: - Running top

    private func runTop() async -> String {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/top")
                // -l 2: two samples so the second one carries real interval CPU%.
                // -o cpu: pre-sort by CPU. -stats: exactly the columns we parse.
                process.arguments = ["-l", "2", "-o", "cpu", "-stats", "pid,cpu,mem,command"]
                let pipe = Pipe()
                process.standardOutput = pipe
                process.standardError = Pipe()
                do {
                    try process.run()
                } catch {
                    continuation.resume(returning: "")
                    return
                }
                // Read before waiting to avoid the child blocking on a full pipe buffer.
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                continuation.resume(returning: String(data: data, encoding: .utf8) ?? "")
            }
        }
    }

    // MARK: - Parsing

    private func parse(_ output: String) -> ([RawProcess], SystemLoad) {
        let lines = output.components(separatedBy: .newlines)

        // Keep only the second sample (top's first sample reports since-boot averages).
        let sampleStarts = lines.enumerated()
            .filter { $0.element.hasPrefix("Processes:") }
            .map { $0.offset }
        let sampleStart = sampleStarts.count >= 2 ? sampleStarts[1] : 0

        // The process table begins right after the "PID ... COMMAND" header.
        guard let headerIndex = (sampleStart..<lines.count).first(where: { lines[$0].hasPrefix("PID") }) else {
            return ([], .zero)
        }

        // Overall load comes from the summary lines between the sample start and the table.
        let load = parseLoad(Array(lines[sampleStart..<headerIndex]))

        var result: [RawProcess] = []
        for index in (headerIndex + 1)..<lines.count {
            let line = lines[index].trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            // Columns: pid cpu mem command(may contain spaces, always last).
            // cpu here is top's per-core %CPU (relative to a single core, can exceed 100%).
            let columns = line.split(separator: " ", omittingEmptySubsequences: true)
            guard columns.count >= 4, let pid = Int32(columns[0]) else { continue }
            let cpu = Double(columns[1]) ?? 0
            let memory = parseMemory(String(columns[2]))
            let name = columns[3...].joined(separator: " ")
            if name == "top" { continue } // hide the helper process we just spawned
            result.append(RawProcess(pid: pid, cpu: cpu, memory: memory, name: name))
        }
        return (result, load)
    }

    /// Parses top's "CPU usage:" and "PhysMem:" summary lines.
    private func parseLoad(_ headerLines: [String]) -> SystemLoad {
        var cpuUsed = 0.0
        var memUsed: Int64 = 0
        var memUnused: Int64 = 0

        for line in headerLines {
            if line.hasPrefix("CPU usage:") {
                // e.g. "CPU usage: 10.7% user, 7.30% sys, 82.61% idle"
                let parts = line.components(separatedBy: ",")
                for part in parts where part.contains("idle") {
                    let tokens = part.split(separator: " ")
                    if let idleToken = tokens.first(where: { $0.hasSuffix("%") }),
                       let idle = Double(idleToken.dropLast()) {
                        cpuUsed = max(0, 100 - idle)
                    }
                }
            } else if line.hasPrefix("PhysMem:") {
                // e.g. "PhysMem: 17G used (2324M wired, 2506M compressor), 114M unused."
                let afterLabel = line.dropFirst("PhysMem:".count).trimmingCharacters(in: .whitespaces)
                let tokens = afterLabel.split(separator: " ")
                if let usedToken = tokens.first {
                    memUsed = parseMemory(String(usedToken))
                }
                if let unusedIndex = tokens.firstIndex(where: { $0.contains("unused") }), unusedIndex > 0 {
                    memUnused = parseMemory(String(tokens[unusedIndex - 1]))
                }
            }
        }

        return SystemLoad(cpuUsedPercent: cpuUsed,
                          memoryUsed: memUsed,
                          memoryTotal: memUsed + memUnused,
                          coreCount: ProcessInfo.processInfo.activeProcessorCount)
    }

    /// Converts top's memory strings (e.g. "1334M", "4912K", "2G", "154M-") to bytes.
    private func parseMemory(_ raw: String) -> Int64 {
        var string = raw.trimmingCharacters(in: .whitespaces)
        while let last = string.last, last == "+" || last == "-" { string.removeLast() }
        guard let unit = string.last else { return 0 }

        let multiplier: Double
        switch unit {
        case "B": multiplier = 1
        case "K": multiplier = 1024
        case "M": multiplier = 1024 * 1024
        case "G": multiplier = 1024 * 1024 * 1024
        case "T": multiplier = 1024.0 * 1024 * 1024 * 1024
        default:  multiplier = 1 // no unit suffix → already bytes
        }

        let numberPart = unit.isLetter ? String(string.dropLast()) : string
        let value = Double(numberPart) ?? 0
        return Int64(value * multiplier)
    }

#endif

    // MARK: - App enrichment

    @MainActor
    private func attachAppInfo(_ items: [RawProcess], paths: [Int32: String]) -> [SystemProcess] {
        var appsByPid: [Int32: NSRunningApplication] = [:]
        for app in NSWorkspace.shared.runningApplications {
            appsByPid[app.processIdentifier] = app
        }

        // Normalize per-core %CPU to a share of the whole machine for the "CPU" column.
        let coreCount = Double(max(1, ProcessInfo.processInfo.activeProcessorCount))

        return items.map { item in
            let path = paths[item.pid]
            let machineCPU = item.cpu.map { $0 / coreCount }
            if let app = appsByPid[item.pid] {
                var category: String?
                var developer: String?
                if let bundleURL = app.bundleURL, let bundle = Bundle(url: bundleURL) {
                    category = humanCategory(bundle.object(forInfoDictionaryKey: "LSApplicationCategoryType") as? String)
                    developer = vendorFromCopyright(bundle.object(forInfoDictionaryKey: "NSHumanReadableCopyright") as? String)
                }
                return SystemProcess(
                    id: item.pid,
                    name: app.localizedName ?? item.name,
                    cpu: machineCPU,
                    coreCPU: item.cpu,
                    memory: item.memory,
                    icon: app.icon,
                    isApp: true,
                    category: category,
                    developer: developer,
                    executablePath: path
                )
            } else {
                return SystemProcess(
                    id: item.pid,
                    name: item.name,
                    cpu: machineCPU,
                    coreCPU: item.cpu,
                    memory: item.memory,
                    icon: nil,
                    isApp: false,
                    executablePath: path
                )
            }
        }
    }
}
