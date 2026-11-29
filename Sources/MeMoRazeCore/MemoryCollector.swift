import CMacMemory
import Foundation

public final class MemoryCollector {
    private let lock = NSLock()

    private var lastSystemTimestamp: Date?
    private var lastSwapInsTotal: UInt64 = 0
    private var lastSwapOutsTotal: UInt64 = 0

    private var prevProcCPUTimeNs: [Int32: UInt64] = [:]
    private var lastProcSampleTime: Date?

    private var cachedTopCompressed: [Int32: UInt64] = [:]
    private var lastTopFetchDate: Date = .distantPast
    private var isFetchingTop: Bool = false

    private var cachedPsFallback: [Int32: PsEntry] = [:]
    private var lastPsFetchDate: Date = .distantPast

    private struct PsEntry {
        let rssBytes: UInt64
        let cpuPercent: Double
        let isStopped: Bool
    }

    public init() {}

    public func collectSnapshot(
        whitelistedIDs: Set<String>,
        throttledGroupIDs: Set<String>,
        bundleIdentifierLookup: ((String) -> String?)? = nil
    ) -> (system: SystemMemorySnapshot, groups: [AppGroup], allProcesses: [ProcessItem]) {
        let now = Date()
        let system = readSystemMemory(now: now)
        let rawProcs = readProcesses(now: now, system: system)
        let uid = mmr_current_uid()
        let myPID = mmr_current_pid()

        let groups = ProcessGrouper.groupProcesses(
            rawProcs,
            currentUID: uid,
            currentPID: myPID,
            whitelistedIDs: whitelistedIDs,
            throttledGroupIDs: throttledGroupIDs,
            bundleIdentifierLookup: bundleIdentifierLookup
        )

        triggerBackgroundTopRefreshIfNeeded(now: now)
        return (system, groups, rawProcs)
    }

    private func readSystemMemory(now: Date) -> SystemMemorySnapshot {
        var raw = mmr_system_memory_t()
        let rc = mmr_get_system_memory(&raw)
        guard rc == 0 else {
            return .empty
        }

        lock.lock()
        var swapInRate: Double = 0
        var swapOutRate: Double = 0
        if let prevTime = lastSystemTimestamp {
            let dt = now.timeIntervalSince(prevTime)
            if dt > 0.1 {
                if raw.swapins_bytes_total >= lastSwapInsTotal {
                    swapInRate = Double(raw.swapins_bytes_total - lastSwapInsTotal) / dt
                }
                if raw.swapouts_bytes_total >= lastSwapOutsTotal {
                    swapOutRate = Double(raw.swapouts_bytes_total - lastSwapOutsTotal) / dt
                }
            }
        }
        lastSystemTimestamp = now
        lastSwapInsTotal = raw.swapins_bytes_total
        lastSwapOutsTotal = raw.swapouts_bytes_total
        lock.unlock()

        return SystemMemorySnapshot(
            timestamp: now,
            totalRAMBytes: raw.total_ram_bytes,
            usedRAMBytes: raw.used_ram_bytes,
            availableRAMBytes: raw.available_ram_bytes,
            appRAMBytes: raw.app_ram_bytes,
            wiredRAMBytes: raw.wired_ram_bytes,
            compressedRAMBytes: raw.compressed_ram_bytes,
            cachedFilesBytes: raw.cached_files_bytes,
            freeRAMBytes: raw.free_ram_bytes,
            swapTotalBytes: raw.swap_total_bytes,
            swapUsedBytes: raw.swap_used_bytes,
            swapFreeBytes: raw.swap_free_bytes,
            swapInBytesPerSec: swapInRate,
            swapOutBytesPerSec: swapOutRate,
            swapEncrypted: raw.swap_encrypted != 0,
            pageSizeBytes: raw.page_size_bytes,
            pressureLevel: MemoryPressureLevel(rawKernelValue: raw.pressure_level)
        )
    }

    private func readProcesses(now: Date, system: SystemMemorySnapshot) -> [ProcessItem] {
        let maxProcs = 4096
        var buffer = Array(repeating: mmr_raw_proc_t(), count: maxProcs)
        let count = buffer.withUnsafeMutableBufferPointer { ptr -> Int32 in
            guard let base = ptr.baseAddress else { return 0 }
            return mmr_list_processes(base, Int32(maxProcs))
        }
        guard count > 0 else { return [] }

        let psMap = getPsFallbackIfNeeded(now: now)

        lock.lock()
        let topCmprsMap = cachedTopCompressed
        let prevCPU = prevProcCPUTimeNs
        let prevTime = lastProcSampleTime
        lock.unlock()

        let dtNs: Double? = prevTime.flatMap {
            let dt = now.timeIntervalSince($0)
            return dt > 0.1 ? dt * 1_000_000_000.0 : nil
        }

        var nextCPUMap: [Int32: UInt64] = [:]
        nextCPUMap.reserveCapacity(Int(count))

        struct IntermediateProc {
            let pid: Int32
            let ppid: Int32
            let uid: UInt32
            let name: String
            let execPath: String
            let bundlePath: String?
            let footprint: UInt64
            let resident: UInt64
            let compressed: UInt64
            let cpuPercent: Double
            let isStopped: Bool
        }

        var intermediates: [IntermediateProc] = []
        intermediates.reserveCapacity(Int(count))
        var totalProcessCompressed: UInt64 = 0

        for i in 0..<Int(count) {
            let raw = buffer[i]
            let pid = raw.pid
            let name = withUnsafePointer(to: raw.name) {
                $0.withMemoryRebound(to: CChar.self, capacity: 256) {
                    String(cString: $0)
                }
            }
            let execPath = withUnsafePointer(to: raw.exec_path) {
                $0.withMemoryRebound(to: CChar.self, capacity: 1024) {
                    String(cString: $0)
                }
            }

            let psFallback = psMap[pid]
            var resident = raw.resident_bytes
            var footprint = raw.phys_footprint_bytes
            if footprint == 0 && resident == 0, let ps = psFallback {
                resident = ps.rssBytes
                footprint = ps.rssBytes
            } else if footprint == 0 {
                footprint = resident
            }

            var cpuPct: Double = 0.0
            if raw.cpu_time_ns > 0 {
                nextCPUMap[pid] = raw.cpu_time_ns
                if let dtNs, let prevNs = prevCPU[pid], raw.cpu_time_ns >= prevNs {
                    cpuPct = (Double(raw.cpu_time_ns - prevNs) / dtNs) * 100.0
                }
            } else if let ps = psFallback {
                cpuPct = ps.cpuPercent
            }

            let isStopped = (raw.is_stopped != 0) || (psFallback?.isStopped == true)
            let inferredEvicted: UInt64 = (footprint > resident) ? (footprint - resident) : 0
            let topCmprs = topCmprsMap[pid] ?? 0
            let compressed = max(topCmprs, inferredEvicted)

            // Ensure footprint is at least compressed if top reported higher CMPRS for a restricted daemon
            if compressed > footprint {
                footprint = compressed + resident
            }

            totalProcessCompressed &+= compressed
            let bundlePath = ProcessGrouper.extractOutermostAppBundle(from: execPath)

            intermediates.append(
                IntermediateProc(
                    pid: pid,
                    ppid: raw.ppid,
                    uid: raw.uid,
                    name: name,
                    execPath: execPath,
                    bundlePath: bundlePath,
                    footprint: footprint,
                    resident: resident,
                    compressed: compressed,
                    cpuPercent: min(1600.0, max(0.0, cpuPct)),
                    isStopped: isStopped
                )
            )
        }

        lock.lock()
        prevProcCPUTimeNs = nextCPUMap
        lastProcSampleTime = now
        lock.unlock()

        let systemSwapUsed = system.swapUsedBytes
        let canDistributeSwap = (systemSwapUsed > 0 && totalProcessCompressed > 0)

        var results: [ProcessItem] = []
        results.reserveCapacity(intermediates.count)

        for item in intermediates {
            var procSwap: UInt64 = 0
            if canDistributeSwap && item.compressed > 0 {
                let share = Double(item.compressed) / Double(totalProcessCompressed)
                let est = UInt64(Double(systemSwapUsed) * share)
                procSwap = min(item.footprint, est)
            }
            let procRAM: UInt64 = (item.footprint > procSwap) ? (item.footprint - procSwap) : 0

            results.append(
                ProcessItem(
                    pid: item.pid,
                    ppid: item.ppid,
                    uid: item.uid,
                    name: item.name,
                    execPath: item.execPath,
                    appBundlePath: item.bundlePath,
                    ramBytes: procRAM,
                    residentBytes: item.resident,
                    compressedBytes: item.compressed,
                    swapBytes: procSwap,
                    footprintBytes: item.footprint,
                    cpuPercent: item.cpuPercent,
                    isSuspended: item.isStopped,
                    isBackgroundThrottled: false
                )
            )
        }

        return results
    }

    private func getPsFallbackIfNeeded(now: Date) -> [Int32: PsEntry] {
        lock.lock()
        if now.timeIntervalSince(lastPsFetchDate) < 3.5 && !cachedPsFallback.isEmpty {
            let copy = cachedPsFallback
            lock.unlock()
            return copy
        }
        lock.unlock()

        let parsed = Self.runPsSnapshot()
        lock.lock()
        cachedPsFallback = parsed
        lastPsFetchDate = now
        lock.unlock()
        return parsed
    }

    private func triggerBackgroundTopRefreshIfNeeded(now: Date) {
        #if os(macOS)
        lock.lock()
        if isFetchingTop || now.timeIntervalSince(lastTopFetchDate) < 6.0 {
            lock.unlock()
            return
        }
        isFetchingTop = true
        lock.unlock()

        DispatchQueue.global(qos: .utility).async { [weak self] in
            let parsed = Self.runTopCompressedSnapshot()
            guard let self else { return }
            self.lock.lock()
            if !parsed.isEmpty {
                self.cachedTopCompressed = parsed
            }
            self.lastTopFetchDate = Date()
            self.isFetchingTop = false
            self.lock.unlock()
        }
        #endif
    }

    private static func runPsSnapshot() -> [Int32: PsEntry] {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/ps")
        proc.arguments = ["-axo", "pid=,rss=,%cpu=,state="]
        var env = ProcessInfo.processInfo.environment
        env["LC_ALL"] = "C"
        proc.environment = env

        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice

        do {
            try proc.run()
        } catch {
            return [:]
        }

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        guard let output = String(data: data, encoding: .utf8) else { return [:] }

        var map: [Int32: PsEntry] = [:]
        for line in output.split(whereSeparator: \.isNewline) {
            let parts = line.split(whereSeparator: \.isWhitespace)
            guard parts.count >= 4,
                  let pid = Int32(parts[0]),
                  let rssKB = UInt64(parts[1]) else {
                continue
            }
            let cpu = Double(parts[2]) ?? 0.0
            let stateStr = parts[3]
            let isStopped = stateStr.first == "T"
            map[pid] = PsEntry(
                rssBytes: rssKB * 1024,
                cpuPercent: cpu,
                isStopped: isStopped
            )
        }
        return map
    }

    public static func parseTopOutput(_ output: String) -> [Int32: UInt64] {
        var result: [Int32: UInt64] = [:]
        var inTable = false
        for rawLine in output.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if !inTable {
                if line.hasPrefix("PID") && line.contains("CMPRS") {
                    inTable = true
                }
                continue
            }
            let cols = line.split(whereSeparator: \.isWhitespace)
            guard cols.count >= 2, let pid = Int32(cols[0]) else { continue }
            let cmprsBytes = ByteFormatter.parseTopMemoryToken(String(cols[1]))
            if cmprsBytes > 0 {
                result[pid] = cmprsBytes
            }
        }
        return result
    }

    #if os(macOS)
    private static func runTopCompressedSnapshot() -> [Int32: UInt64] {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/top")
        proc.arguments = ["-l", "1", "-s", "0", "-stats", "pid,cmprs"]
        var env = ProcessInfo.processInfo.environment
        env["LC_ALL"] = "C"
        proc.environment = env

        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice

        do {
            try proc.run()
        } catch {
            return [:]
        }

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        guard let text = String(data: data, encoding: .utf8) else { return [:] }
        return parseTopOutput(text)
    }
    #endif
}
