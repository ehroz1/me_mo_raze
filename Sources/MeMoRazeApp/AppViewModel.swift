#if os(macOS)
import AppKit
import Combine
import Foundation
import MeMoRazeCore
import ServiceManagement
import UserNotifications

@MainActor
public final class AppViewModel: ObservableObject {
    @Published public private(set) var system: SystemMemorySnapshot = .empty
    @Published public private(set) var allGroups: [AppGroup] = []
    @Published public private(set) var history: [MemoryHistoryPoint] = []
    @Published public private(set) var isBusySystemOp: Bool = false
    @Published public var activeBanner: ActionReport?

    // Filtering, Search & Sorting
    @Published public var searchQuery: String = ""
    @Published public var filterScope: AppFilterScope = .userApps
    @Published public var sortField: AppSortField = .ram
    @Published public var sortDescending: Bool = true

    // Tree expansion & Batch selection
    @Published public var expandedGroupIDs: Set<String> = []
    @Published public var selectedGroupIDs: Set<String> = []

    // Confirmation modals & Settings sheet
    @Published public var pendingForceKillGroup: AppGroup?
    @Published public var confirmBatchForceKill: Bool = false
    @Published public var showSettingsSheet: Bool = false

    // Settings backed by SettingsStore
    @Published public var menuBarStyle: MenuBarDisplayStyle {
        didSet {
            settings.menuBarStyle = menuBarStyle
            onSystemSnapshotUpdated?(system)
        }
    }

    @Published public var refreshIntervalSeconds: Double {
        didSet {
            settings.refreshIntervalSeconds = refreshIntervalSeconds
            restartPollingTimer()
        }
    }

    @Published public var notificationsEnabled: Bool {
        didSet {
            settings.notificationsEnabled = notificationsEnabled
            if notificationsEnabled {
                requestNotificationPermissionIfBundled()
            }
        }
    }

    @Published public var ramAlertPercent: Double {
        didSet { settings.ramAlertPercent = ramAlertPercent }
    }

    @Published public var swapAlertMB: Int {
        didSet { settings.swapAlertMB = swapAlertMB }
    }

    @Published public private(set) var whitelistedIDs: Set<String>
    @Published public private(set) var launchAtLoginEnabled: Bool = false

    public var onSystemSnapshotUpdated: ((SystemMemorySnapshot) -> Void)?
    public var onOpenExtendedDashboard: (() -> Void)?
    public var onSwitchToMinimalistPopover: (() -> Void)?

    private let collector = MemoryCollector()
    private let actionService = MemoryActionService()
    private let settings: SettingsStore
    private var allRawProcesses: [ProcessItem] = []
    private var timer: Timer?
    private var isRefreshing = false
    private var bannerDismissTask: Task<Void, Never>?
    private var lastAlertDate: Date = .distantPast
    private var bundleIDCache: [String: String] = [:]

    public init(settings: SettingsStore = SettingsStore()) {
        self.settings = settings
        self.menuBarStyle = settings.menuBarStyle
        self.refreshIntervalSeconds = settings.refreshIntervalSeconds
        self.notificationsEnabled = settings.notificationsEnabled
        self.ramAlertPercent = settings.ramAlertPercent
        self.swapAlertMB = settings.swapAlertMB
        self.whitelistedIDs = settings.whitelistedIDs
        self.launchAtLoginEnabled = Self.readLaunchAtLoginStatus()

        if settings.notificationsEnabled {
            requestNotificationPermissionIfBundled()
        }
        refreshNow()
        restartPollingTimer()
    }

    public func restartPollingTimer() {
        timer?.invalidate()
        let interval = max(1.0, refreshIntervalSeconds)
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshNow()
            }
        }
    }

    public func refreshNow() {
        guard !isRefreshing else { return }
        isRefreshing = true

        let whitelistCopy = whitelistedIDs
        let throttledCopy = actionService.throttledGroupIDs
        let cachedBundleIDs = bundleIDCache
        let collectorRef = collector

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var localBundleCache = cachedBundleIDs
            let snap = collectorRef.collectSnapshot(
                whitelistedIDs: whitelistCopy,
                throttledGroupIDs: throttledCopy,
                bundleIdentifierLookup: { path in
                    if let hit = localBundleCache[path] {
                        return hit
                    }
                    if let bid = Bundle(path: path)?.bundleIdentifier {
                        localBundleCache[path] = bid
                        return bid
                    }
                    return nil
                }
            )

            Task { @MainActor [weak self] in
                guard let self else { return }
                self.bundleIDCache = localBundleCache
                self.system = snap.system
                self.allGroups = snap.groups
                self.allRawProcesses = snap.allProcesses

                // Prune selection for vanished groups
                let validIDs = Set(snap.groups.map(\.id))
                self.selectedGroupIDs = self.selectedGroupIDs.intersection(validIDs)

                self.appendHistoryPoint(from: snap.system)
                self.onSystemSnapshotUpdated?(snap.system)
                self.evaluateMemoryAlertIfNeeded(system: snap.system, groups: snap.groups)
                self.isRefreshing = false
            }
        }
    }

    private func appendHistoryPoint(from snap: SystemMemorySnapshot) {
        let pt = MemoryHistoryPoint(
            timestamp: snap.timestamp,
            ramPercent: snap.ramUsagePercent,
            swapUsedBytes: snap.swapUsedBytes,
            compressedBytes: snap.compressedRAMBytes,
            pressure: snap.pressureLevel
        )
        history.append(pt)
        if history.count > 60 {
            history.removeFirst(history.count - 60)
        }
    }

    // MARK: - Filtered & Sorted View Lists

    public var topMinimalistGroups: [AppGroup] {
        let candidates = allGroups.filter { $0.category != .systemService }
        return Array(candidates.prefix(5))
    }

    public var filteredGroups: [AppGroup] {
        let trimmedQuery = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        let filtered = allGroups.filter { group in
            switch filterScope {
            case .userApps:
                if group.category == .systemService { return false }
            case .all:
                break
            case .swapLeaders:
                if group.swapBytes == 0 && group.compressedBytes == 0 { return false }
            case .backgroundIdle:
                if group.category == .systemService || group.cpuPercent >= 2.0 { return false }
            case .suspended:
                if !group.isSuspended && !group.isPartiallySuspended { return false }
            case .whitelisted:
                if !group.isWhitelisted { return false }
            }

            guard !trimmedQuery.isEmpty else { return true }
            if group.displayName.lowercased().contains(trimmedQuery) {
                return true
            }
            if let bid = group.bundleIdentifier?.lowercased(), bid.contains(trimmedQuery) {
                return true
            }
            return group.processes.contains { proc in
                "\(proc.pid)".contains(trimmedQuery) || proc.name.lowercased().contains(trimmedQuery)
            }
        }

        return filtered.sorted { a, b in
            let cmp: Bool
            switch sortField {
            case .ram:
                if a.ramBytes != b.ramBytes {
                    cmp = a.ramBytes > b.ramBytes
                } else {
                    cmp = a.footprintBytes > b.footprintBytes
                }
            case .swap:
                let aSwapOrCmprs = a.swapBytes > 0 ? a.swapBytes : a.compressedBytes
                let bSwapOrCmprs = b.swapBytes > 0 ? b.swapBytes : b.compressedBytes
                if aSwapOrCmprs != bSwapOrCmprs {
                    cmp = aSwapOrCmprs > bSwapOrCmprs
                } else {
                    cmp = a.footprintBytes > b.footprintBytes
                }
            case .total:
                if a.totalMemoryBytes != b.totalMemoryBytes {
                    cmp = a.totalMemoryBytes > b.totalMemoryBytes
                } else {
                    cmp = a.ramBytes > b.ramBytes
                }
            case .cpu:
                if abs(a.cpuPercent - b.cpuPercent) > 0.05 {
                    cmp = a.cpuPercent > b.cpuPercent
                } else {
                    cmp = a.footprintBytes > b.footprintBytes
                }
            case .name:
                cmp = a.displayName.localizedCaseInsensitiveCompare(b.displayName) == .orderedAscending
            }
            return sortDescending ? cmp : !cmp
        }
    }

    public func selectSort(_ field: AppSortField) {
        if sortField == field {
            sortDescending.toggle()
        } else {
            sortField = field
            sortDescending = (field != .name)
        }
    }

    public func toggleExpanded(_ groupID: String) {
        if expandedGroupIDs.contains(groupID) {
            expandedGroupIDs.remove(groupID)
        } else {
            expandedGroupIDs.insert(groupID)
        }
    }

    public func toggleSelection(_ group: AppGroup) {
        guard group.canModifySafety else { return }
        if selectedGroupIDs.contains(group.id) {
            selectedGroupIDs.remove(group.id)
        } else {
            selectedGroupIDs.insert(group.id)
        }
    }

    public func selectAllVisibleActionable() {
        let ids = filteredGroups.filter(\.canModifySafety).map(\.id)
        selectedGroupIDs.formUnion(ids)
    }

    public func clearSelection() {
        selectedGroupIDs.removeAll()
    }

    public var selectedGroups: [AppGroup] {
        allGroups.filter { selectedGroupIDs.contains($0.id) }
    }

    public var selectedEstimatedRAMBytes: UInt64 {
        selectedGroups.reduce(0) { $0 &+ $1.ramBytes }
    }

    public var selectedEstimatedSwapBytes: UInt64 {
        selectedGroups.reduce(0) { $0 &+ $1.swapBytes }
    }

    // MARK: - Actions

    public func toggleWhitelist(for group: AppGroup) {
        let nowWhitelisted = settings.toggleWhitelist(groupID: group.id)
        whitelistedIDs = settings.whitelistedIDs
        if nowWhitelisted {
            selectedGroupIDs.remove(group.id)
        }
        presentBanner(
            ActionReport(
                success: true,
                title: nowWhitelisted
                    ? "«\(group.displayName)» добавлен в белый список"
                    : "«\(group.displayName)» убран из белого списка",
                details: nowWhitelisted
                    ? "Приложение защищено от случайного закрытия, заморозки и пакетной очистки."
                    : "Защита «Не трогать» снята."
            )
        )
        refreshNow()
    }

    public func unloadOrRestore(group: AppGroup) {
        let report: ActionReport
        if group.isBackgroundThrottled {
            report = actionService.restoreForegroundPriority(group: group, allProcesses: allRawProcesses)
        } else {
            report = actionService.unloadAppMemory(group: group, allProcesses: allRawProcesses)
        }
        presentBanner(report)
        schedulePostActionRefresh()
    }

    public func toggleSuspend(group: AppGroup) {
        let shouldSuspend = !group.isSuspended
        let report = actionService.setSuspended(
            group: group,
            suspend: shouldSuspend,
            allProcesses: allRawProcesses
        )
        presentBanner(report)
        schedulePostActionRefresh()
    }

    public func quitGracefully(group: AppGroup) {
        let report = actionService.quitGracefully(
            group: group,
            allProcesses: allRawProcesses,
            nativeAppTerminator: { pid in
                NSRunningApplication(processIdentifier: pid)?.terminate() ?? false
            }
        )
        presentBanner(report)
        schedulePostActionRefresh()
    }

    public func requestForceKill(group: AppGroup) {
        guard group.canModifySafety else {
            presentBanner(
                ActionReport(
                    success: false,
                    title: "Операция заблокирована",
                    details: "«\(group.displayName)» защищён системой или белым списком."
                )
            )
            return
        }
        pendingForceKillGroup = group
    }

    public func confirmForceKillSingle() {
        guard let group = pendingForceKillGroup else { return }
        pendingForceKillGroup = nil
        let report = actionService.forceKillTree(
            group: group,
            allProcesses: allRawProcesses,
            nativeForceTerminator: { pid in
                NSRunningApplication(processIdentifier: pid)?.forceTerminate() ?? false
            }
        )
        selectedGroupIDs.remove(group.id)
        presentBanner(report)
        schedulePostActionRefresh()
    }

    public func smartQuickUnloadIdle() {
        let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let report = actionService.smartUnloadIdleApps(
            groups: allGroups,
            allProcesses: allRawProcesses,
            frontmostPID: frontPID
        )
        presentBanner(report)
        schedulePostActionRefresh()
    }

    public func runBatch(_ kind: BatchOperationKind) {
        let targets = selectedGroups
        guard !targets.isEmpty else { return }

        let report = actionService.performBatch(
            kind: kind,
            groups: targets,
            allProcesses: allRawProcesses,
            nativeAppTerminator: { pid in
                NSRunningApplication(processIdentifier: pid)?.terminate() ?? false
            },
            nativeForceTerminator: { pid in
                NSRunningApplication(processIdentifier: pid)?.forceTerminate() ?? false
            }
        )
        if kind == .gracefulQuit || kind == .forceKillTree {
            selectedGroupIDs.removeAll()
        }
        presentBanner(report)
        schedulePostActionRefresh()
    }

    public func purgeSystemCache() {
        guard !isBusySystemOp else { return }
        isBusySystemOp = true
        Task {
            let report = await actionService.purgeSystemCache()
            self.isBusySystemOp = false
            self.presentBanner(report)
            self.refreshNow()
        }
    }

    public func reclaimSwap() {
        guard !isBusySystemOp else { return }
        isBusySystemOp = true
        let snap = system
        let groups = allGroups
        Task {
            let report = await actionService.reclaimSwapSafely(currentSnapshot: snap, groups: groups)
            self.isBusySystemOp = false
            self.presentBanner(report)
            self.refreshNow()
        }
    }

    private func schedulePostActionRefresh() {
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 350_000_000)
            self?.refreshNow()
        }
    }

    public func presentBanner(_ report: ActionReport) {
        activeBanner = report
        bannerDismissTask?.cancel()
        bannerDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 4_800_000_000)
            if !Task.isCancelled {
                self?.activeBanner = nil
            }
        }
    }

    // MARK: - Launch at Login & Notifications

    private static var isRunningInsideAppBundle: Bool {
        Bundle.main.bundleIdentifier != nil && Bundle.main.bundlePath.hasSuffix(".app")
    }

    private static func readLaunchAtLoginStatus() -> Bool {
        guard isRunningInsideAppBundle else { return false }
        return SMAppService.mainApp.status == .enabled
    }

    public func toggleLaunchAtLogin() {
        guard Self.isRunningInsideAppBundle else {
            presentBanner(
                ActionReport(
                    success: false,
                    title: "Требуется сборка .app",
                    details: "Автозапуск при входе доступен после сборки me_mo_raze.app (./scripts/build_app.sh)."
                )
            )
            return
        }
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
            launchAtLoginEnabled = (SMAppService.mainApp.status == .enabled)
        } catch {
            presentBanner(
                ActionReport(
                    success: false,
                    title: "Не удалось изменить автозапуск",
                    details: error.localizedDescription
                )
            )
        }
    }

    private func requestNotificationPermissionIfBundled() {
        guard Self.isRunningInsideAppBundle else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    private func evaluateMemoryAlertIfNeeded(system: SystemMemorySnapshot, groups: [AppGroup]) {
        guard notificationsEnabled, Self.isRunningInsideAppBundle else { return }
        let now = Date()
        guard now.timeIntervalSince(lastAlertDate) >= 180.0 else { return }

        let swapUsedMB = Int(system.swapUsedBytes / (1024 * 1024))
        let ramHigh = system.ramUsagePercent >= ramAlertPercent
        let swapHigh = swapUsedMB >= swapAlertMB
        let criticalPressure = system.pressureLevel == .critical

        guard ramHigh || swapHigh || criticalPressure else { return }
        lastAlertDate = now

        let topThree = groups
            .filter { $0.category != .systemService }
            .prefix(3)
            .map { "\($0.displayName) (\(ByteFormatter.format($0.footprintBytes)))" }
            .joined(separator: ", ")

        let content = UNMutableNotificationContent()
        content.title = "me_mo_raze: высокая нагрузка на память (\(Int(system.ramUsagePercent))%)"
        content.body = "Доступно: \(ByteFormatter.format(system.availableRAMBytes)), Swap: \(ByteFormatter.format(system.swapUsedBytes)). Лидеры: \(topThree)"
        content.sound = .default

        let req = UNNotificationRequest(
            identifier: "mmr.pressure.\(Int(now.timeIntervalSince1970))",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(req, withCompletionHandler: nil)
    }

    public func formatMenuBarTitle(for snapshot: SystemMemorySnapshot) -> String {
        switch menuBarStyle {
        case .minimalPercent:
            return String(format: "%.0f%%", snapshot.ramUsagePercent)
        case .ramAndSwap:
            let ram = ByteFormatter.formatCompactMenuBar(snapshot.usedRAMBytes)
            let swp = ByteFormatter.formatCompactMenuBar(snapshot.swapUsedBytes)
            return snapshot.swapUsedBytes >= 16 * 1024 * 1024
                ? "\(ram) · S:\(swp)"
                : ram
        case .availableOnly:
            return "своб. \(ByteFormatter.formatCompactMenuBar(snapshot.availableRAMBytes))"
        case .iconOnly:
            return ""
        }
    }
}
#endif
