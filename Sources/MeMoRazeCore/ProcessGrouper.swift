import Foundation

public enum ProcessGrouper {
    public static let protectedProcessNames: Set<String> = [
        "kernel_task",
        "launchd",
        "WindowServer",
        "loginwindow",
        "Finder",
        "Dock",
        "SystemUIServer",
        "ControlCenter",
        "NotificationCenter",
        "UserEventAgent",
        "coreaudiod",
        "bluetoothd",
        "mds",
        "mds_stores",
        "opendirectoryd",
        "syslogd",
        "configd",
        "diskarbitrationd",
        "securityd",
        "trustd",
        "runningboardd",
        "cfprefsd",
        "distnoted",
        "me_mo_raze"
    ]

    public static let protectedBundlePaths: Set<String> = [
        "/System/Library/CoreServices/Finder.app",
        "/System/Library/CoreServices/Dock.app",
        "/System/Library/CoreServices/SystemUIServer.app",
        "/System/Library/CoreServices/ControlCenter.app",
        "/System/Library/CoreServices/NotificationCenter.app",
        "/System/Library/CoreServices/loginwindow.app"
    ]

    private static let interactiveShellNames: Set<String> = [
        "zsh", "-zsh", "bash", "-bash", "fish", "-fish", "sh", "-sh", "login", "tmux", "sshd"
    ]

    /// Extracts the outermost `.app` bundle path from an executable path.
    /// Example: `/Applications/Google Chrome.app/Contents/Frameworks/.../Helper.app/Contents/MacOS/Helper`
    /// -> `/Applications/Google Chrome.app`
    public static func extractOutermostAppBundle(from execPath: String) -> String? {
        guard !execPath.isEmpty else { return nil }
        guard let range = execPath.range(of: ".app/") else {
            if execPath.hasSuffix(".app") {
                return execPath
            }
            return nil
        }
        let bundlePath = String(execPath[..<range.upperBound].dropLast()) // drop trailing "/"
        return bundlePath.isEmpty ? nil : bundlePath
    }

    public static func appDisplayName(fromBundlePath bundlePath: String) -> String {
        let url = URL(fileURLWithPath: bundlePath)
        let last = url.deletingPathExtension().lastPathComponent
        return last.isEmpty ? bundlePath : last
    }

    public static func isSystemProtectedProcess(
        pid: Int32,
        uid: UInt32,
        name: String,
        bundlePath: String?,
        currentPID: Int32
    ) -> Bool {
        if pid <= 1 || pid == currentPID {
            return true
        }
        if protectedProcessNames.contains(name) {
            return true
        }
        if let bundlePath, protectedBundlePaths.contains(bundlePath) {
            return true
        }
        return false
    }

    public static func groupProcesses(
        _ rawProcesses: [ProcessItem],
        currentUID: UInt32,
        currentPID: Int32,
        whitelistedIDs: Set<String>,
        throttledGroupIDs: Set<String>,
        bundleIdentifierLookup: ((String) -> String?)? = nil
    ) -> [AppGroup] {
        guard !rawProcesses.isEmpty else { return [] }

        var byPID: [Int32: ProcessItem] = [:]
        byPID.reserveCapacity(rawProcesses.count)
        for p in rawProcesses {
            byPID[p.pid] = p
        }

        // Resolve inherited outermost .app bundle across parent chains (stopping at interactive shells)
        func resolveBundlePath(for item: ProcessItem) -> String? {
            if let direct = item.appBundlePath {
                return direct
            }
            var visited: Set<Int32> = [item.pid]
            var cursorPPID = item.ppid
            var depth = 0
            while cursorPPID > 1 && depth < 8 {
                if visited.contains(cursorPPID) { break }
                visited.insert(cursorPPID)
                guard let parent = byPID[cursorPPID] else { break }
                if interactiveShellNames.contains(parent.name) {
                    return nil
                }
                if let parentBundle = parent.appBundlePath {
                    // Don't swallow standalone CLI processes launched inside Terminal/iTerm
                    let bundleName = appDisplayName(fromBundlePath: parentBundle).lowercased()
                    if bundleName == "terminal" || bundleName == "iterm" || bundleName == "iterm2" || bundleName == "warp" {
                        return nil
                    }
                    return parentBundle
                }
                cursorPPID = parent.ppid
                depth += 1
            }
            return nil
        }

        var buckets: [String: [ProcessItem]] = [:]
        var bucketBundlePath: [String: String] = [:]
        var bucketName: [String: String] = [:]

        for proc in rawProcesses where proc.pid != currentPID {
            if let bundlePath = resolveBundlePath(for: proc) {
                let key = "bundle:\(bundlePath)"
                buckets[key, default: []].append(proc)
                bucketBundlePath[key] = bundlePath
                bucketName[key] = appDisplayName(fromBundlePath: bundlePath)
            } else {
                let normalizedName = proc.name.isEmpty ? "PID \(proc.pid)" : proc.name
                let roleTag = (proc.uid == currentUID) ? "user" : "sys"
                let key = "proc:\(roleTag):\(normalizedName)"
                buckets[key, default: []].append(proc)
                bucketName[key] = normalizedName
            }
        }

        var groups: [AppGroup] = []
        groups.reserveCapacity(buckets.count)

        for (groupID, procs) in buckets {
            let sortedProcs = procs.sorted { a, b in
                if a.footprintBytes != b.footprintBytes {
                    return a.footprintBytes > b.footprintBytes
                }
                return a.pid < b.pid
            }

            let bundlePath = bucketBundlePath[groupID]
            let bundleID = bundlePath.flatMap { bundleIdentifierLookup?($0) }
            let displayName = bucketName[groupID] ?? sortedProcs.first?.name ?? groupID

            // Leader PID: prefer the process whose parent is outside this group, else highest memory PID
            let memberPIDs = Set(sortedProcs.map(\.pid))
            let rootCandidates = sortedProcs.filter { !memberPIDs.contains($0.ppid) }
            let leaderPID = rootCandidates.first?.pid ?? sortedProcs.first?.pid ?? 0

            var totalRAM: UInt64 = 0
            var totalResident: UInt64 = 0
            var totalCompressed: UInt64 = 0
            var totalSwap: UInt64 = 0
            var totalFootprint: UInt64 = 0
            var totalCPU: Double = 0.0
            var anyProtected = false
            var anyUserOwned = false

            for p in sortedProcs {
                totalRAM &+= p.ramBytes
                totalResident &+= p.residentBytes
                totalCompressed &+= p.compressedBytes
                totalSwap &+= p.swapBytes
                totalFootprint &+= p.footprintBytes
                totalCPU += p.cpuPercent
                if p.uid == currentUID {
                    anyUserOwned = true
                }
                if isSystemProtectedProcess(
                    pid: p.pid,
                    uid: p.uid,
                    name: p.name,
                    bundlePath: bundlePath,
                    currentPID: currentPID
                ) {
                    anyProtected = true
                }
            }

            let category: AppCategory
            if let bp = bundlePath {
                if bp.hasPrefix("/System/Library/CoreServices/") && !bp.hasSuffix("Finder.app") {
                    category = anyUserOwned ? .backgroundTool : .systemService
                } else if bp.hasPrefix("/Applications/") || bp.contains("/Applications/") || bp.hasPrefix("/System/Applications/") {
                    category = .userApp
                } else {
                    category = anyUserOwned ? .userApp : .systemService
                }
            } else {
                category = anyUserOwned ? .backgroundTool : .systemService
            }

            let isWhitelisted = whitelistedIDs.contains(groupID)
                || (bundleID != nil && whitelistedIDs.contains(bundleID!))
                || whitelistedIDs.contains(displayName)

            let isThrottled = throttledGroupIDs.contains(groupID) || sortedProcs.allSatisfy(\.isBackgroundThrottled)

            groups.append(
                AppGroup(
                    id: groupID,
                    displayName: displayName,
                    bundlePath: bundlePath,
                    bundleIdentifier: bundleID,
                    leaderPID: leaderPID,
                    category: category,
                    processes: sortedProcs,
                    ramBytes: totalRAM,
                    residentBytes: totalResident,
                    compressedBytes: totalCompressed,
                    swapBytes: totalSwap,
                    footprintBytes: totalFootprint,
                    cpuPercent: totalCPU,
                    isSystemProtected: anyProtected,
                    isWhitelisted: isWhitelisted,
                    isBackgroundThrottled: isThrottled
                )
            )
        }

        return groups.sorted { a, b in
            if a.totalMemoryBytes != b.totalMemoryBytes {
                return a.totalMemoryBytes > b.totalMemoryBytes
            }
            return a.footprintBytes > b.footprintBytes
        }
    }

    /// Returns all descendant PIDs of `rootPIDs` (including `rootPIDs`), ordered children-first (post-order)
    /// so child helpers cannot respawn when terminating a process tree.
    public static func collectProcessTreePIDs(
        rootPIDs: [Int32],
        allProcesses: [ProcessItem],
        excludePID: Int32
    ) -> [Int32] {
        var childrenMap: [Int32: [Int32]] = [:]
        for p in allProcesses {
            childrenMap[p.ppid, default: []].append(p.pid)
        }

        var visited: Set<Int32> = []
        var ordered: [Int32] = []

        func dfs(_ pid: Int32) {
            guard pid > 1, pid != excludePID, !visited.contains(pid) else { return }
            visited.insert(pid)
            if let kids = childrenMap[pid] {
                for k in kids {
                    dfs(k)
                }
            }
            ordered.append(pid)
        }

        for root in rootPIDs {
            dfs(root)
        }
        return ordered
    }
}
