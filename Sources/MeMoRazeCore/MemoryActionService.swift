import CMacMemory
import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

public struct ActionReport: Equatable, Sendable {
    public let success: Bool
    public let title: String
    public let details: String
    public let estimatedFreedRAMBytes: UInt64
    public let estimatedFreedSwapBytes: UInt64
    public let affectedGroupIDs: [String]

    public init(
        success: Bool,
        title: String,
        details: String,
        estimatedFreedRAMBytes: UInt64 = 0,
        estimatedFreedSwapBytes: UInt64 = 0,
        affectedGroupIDs: [String] = []
    ) {
        self.success = success
        self.title = title
        self.details = details
        self.estimatedFreedRAMBytes = estimatedFreedRAMBytes
        self.estimatedFreedSwapBytes = estimatedFreedSwapBytes
        self.affectedGroupIDs = affectedGroupIDs
    }
}

public enum BatchOperationKind: String, CaseIterable, Sendable {
    case unload = "unload"
    case freeze = "freeze"
    case resume = "resume"
    case gracefulQuit = "quit"
    case forceKillTree = "force_kill"
}

public final class MemoryActionService {
    private let lock = NSLock()
    private var throttledGroupIDsStorage: Set<String> = []

    public init() {}

    public var throttledGroupIDs: Set<String> {
        lock.lock()
        defer { lock.unlock() }
        return throttledGroupIDsStorage
    }

    /// Puts all processes of the application into Darwin Background QoS (`taskpolicy -b`),
    /// instructing XNU to lower VM page priority, compress/evict idle pages from RAM, and use E-cores.
    public func unloadAppMemory(
        group: AppGroup,
        allProcesses: [ProcessItem]
    ) -> ActionReport {
        if group.isSystemProtected {
            return ActionReport(
                success: false,
                title: "Защищённый системный процесс",
                details: "«\(group.displayName)» необходим для стабильной работы macOS."
            )
        }
        if group.isWhitelisted {
            return ActionReport(
                success: false,
                title: "В белом списке",
                details: "«\(group.displayName)» защищён в вашем списке «Не трогать»."
            )
        }

        let myPID = mmr_current_pid()
        let rootPIDs = group.processes.map(\.pid)
        let treePIDs = ProcessGrouper.collectProcessTreePIDs(
            rootPIDs: rootPIDs,
            allProcesses: allProcesses,
            excludePID: myPID
        )

        var appliedCount = 0
        for pid in treePIDs {
            if Self.setDarwinBackgroundPolicy(pid: pid, background: true) {
                appliedCount += 1
            }
        }

        if appliedCount > 0 {
            lock.lock()
            throttledGroupIDsStorage.insert(group.id)
            lock.unlock()

            let estRAM = group.ramBytes / 3
            return ActionReport(
                success: true,
                title: "Память «\(group.displayName)» разгружена",
                details: "Переведено процессов в фоновый режим экономии ОЗУ: \(appliedCount). Неактивные страницы отдаются ядру macOS.",
                estimatedFreedRAMBytes: estRAM,
                estimatedFreedSwapBytes: 0,
                affectedGroupIDs: [group.id]
            )
        } else {
            return ActionReport(
                success: false,
                title: "Не удалось разгрузить «\(group.displayName)»",
                details: "Недостаточно прав для изменения политики памяти этого процесса."
            )
        }
    }

    public func restoreForegroundPriority(
        group: AppGroup,
        allProcesses: [ProcessItem]
    ) -> ActionReport {
        let myPID = mmr_current_pid()
        let treePIDs = ProcessGrouper.collectProcessTreePIDs(
            rootPIDs: group.processes.map(\.pid),
            allProcesses: allProcesses,
            excludePID: myPID
        )
        for pid in treePIDs {
            _ = Self.setDarwinBackgroundPolicy(pid: pid, background: false)
        }
        lock.lock()
        throttledGroupIDsStorage.remove(group.id)
        lock.unlock()

        return ActionReport(
            success: true,
            title: "Обычный приоритет восстановлен",
            details: "«\(group.displayName)» возвращён в стандартный режим работы.",
            affectedGroupIDs: [group.id]
        )
    }

    /// Freezes (`SIGSTOP`) or resumes (`SIGCONT`) all processes belonging to the application.
    public func setSuspended(
        group: AppGroup,
        suspend: Bool,
        allProcesses: [ProcessItem]
    ) -> ActionReport {
        if suspend {
            if group.isSystemProtected {
                return ActionReport(
                    success: false,
                    title: "Нельзя заморозить системную службу",
                    details: "Заморозка «\(group.displayName)» может привести к зависанию интерфейса macOS."
                )
            }
            if group.isWhitelisted {
                return ActionReport(
                    success: false,
                    title: "В белом списке",
                    details: "«\(group.displayName)» отмечен как «Не трогать»."
                )
            }
        }

        let myPID = mmr_current_pid()
        let treePIDs = ProcessGrouper.collectProcessTreePIDs(
            rootPIDs: group.processes.map(\.pid),
            allProcesses: allProcesses,
            excludePID: myPID
        )

        let sig: Int32 = suspend ? Int32(SIGSTOP) : Int32(SIGCONT)
        var okCount = 0
        for pid in treePIDs {
            if mmr_send_signal(pid, sig) == 0 {
                okCount += 1
            }
        }

        guard okCount > 0 else {
            return ActionReport(
                success: false,
                title: suspend ? "Не удалось заморозить" : "Не удалось разморозить",
                details: "Нет прав доступа к процессам «\(group.displayName)»."
            )
        }

        if suspend {
            return ActionReport(
                success: true,
                title: "«\(group.displayName)» заморожен",
                details: "Приостановлено процессов: \(okCount). Приложение не тратит CPU и не возвращает страницы из Swap в RAM.",
                affectedGroupIDs: [group.id]
            )
        } else {
            return ActionReport(
                success: true,
                title: "«\(group.displayName)» разморожен",
                details: "Возобновлена работа процессов: \(okCount).",
                affectedGroupIDs: [group.id]
            )
        }
    }

    /// Requests graceful quit via `NSRunningApplication.terminate()` callback or `SIGTERM`.
    public func quitGracefully(
        group: AppGroup,
        allProcesses: [ProcessItem],
        nativeAppTerminator: ((Int32) -> Bool)? = nil
    ) -> ActionReport {
        if group.isSystemProtected {
            return ActionReport(
                success: false,
                title: "Защищённый процесс macOS",
                details: "Завершение «\(group.displayName)» заблокировано для безопасности системы."
            )
        }
        if group.isWhitelisted {
            return ActionReport(
                success: false,
                title: "В белом списке",
                details: "Снимите защиту «Не трогать» с «\(group.displayName)», чтобы завершить его."
            )
        }

        // Resume first if frozen so the app can process quit events and save files
        if group.isSuspended || group.isPartiallySuspended {
            for p in group.processes {
                _ = mmr_send_signal(p.pid, Int32(SIGCONT))
            }
        }

        var terminatedNatively = false
        if group.bundlePath != nil, let nativeAppTerminator {
            terminatedNatively = nativeAppTerminator(group.leaderPID)
        }

        if !terminatedNatively {
            var sent = 0
            for p in group.processes {
                if mmr_send_signal(p.pid, Int32(SIGTERM)) == 0 {
                    sent += 1
                }
            }
            if sent == 0 {
                return ActionReport(
                    success: false,
                    title: "Не удалось завершить «\(group.displayName)»",
                    details: "Недостаточно прав для отправки сигнала завершения."
                )
            }
        }

        return ActionReport(
            success: true,
            title: "Запрос на закрытие «\(group.displayName)» отправлен",
            details: "Ожидается освобождение ~\(ByteFormatter.format(group.ramBytes)) RAM и ~\(ByteFormatter.format(group.swapBytes)) Swap.",
            estimatedFreedRAMBytes: group.ramBytes,
            estimatedFreedSwapBytes: group.swapBytes,
            affectedGroupIDs: [group.id]
        )
    }

    /// Immediately kills the entire process tree (children first, then root) with `SIGKILL`.
    public func forceKillTree(
        group: AppGroup,
        allProcesses: [ProcessItem],
        nativeForceTerminator: ((Int32) -> Bool)? = nil
    ) -> ActionReport {
        if group.isSystemProtected {
            return ActionReport(
                success: false,
                title: "Защищённый процесс macOS",
                details: "Принудительное завершение «\(group.displayName)» запрещено."
            )
        }
        if group.isWhitelisted {
            return ActionReport(
                success: false,
                title: "В белом списке",
                details: "«\(group.displayName)» находится в белом списке «Не трогать»."
            )
        }

        let myPID = mmr_current_pid()
        let treePIDs = ProcessGrouper.collectProcessTreePIDs(
            rootPIDs: group.processes.map(\.pid),
            allProcesses: allProcesses,
            excludePID: myPID
        )

        var killedCount = 0
        for pid in treePIDs {
            _ = mmr_send_signal(pid, Int32(SIGCONT))
            if mmr_send_signal(pid, Int32(SIGKILL)) == 0 {
                killedCount += 1
            }
        }

        if killedCount == 0, let nativeForceTerminator, nativeForceTerminator(group.leaderPID) {
            killedCount = 1
        }

        guard killedCount > 0 else {
            return ActionReport(
                success: false,
                title: "Не удалось принудительно завершить «\(group.displayName)»",
                details: "Процесс принадлежит системному пользователю или уже завершён."
            )
        }

        lock.lock()
        throttledGroupIDsStorage.remove(group.id)
        lock.unlock()

        return ActionReport(
            success: true,
            title: "Дерево «\(group.displayName)» принудительно завершено",
            details: "Уничтожено процессов: \(killedCount). Освобождается ~\(ByteFormatter.format(group.ramBytes)) RAM и ~\(ByteFormatter.format(group.swapBytes)) Swap.",
            estimatedFreedRAMBytes: group.ramBytes,
            estimatedFreedSwapBytes: group.swapBytes,
            affectedGroupIDs: [group.id]
        )
    }

    /// One-click smart background trim for idle memory-heavy user apps.
    public func smartUnloadIdleApps(
        groups: [AppGroup],
        allProcesses: [ProcessItem],
        frontmostPID: Int32?
    ) -> ActionReport {
        let minFootprint: UInt64 = 120 * 1024 * 1024 // 120 MB
        let candidates = groups.filter { group in
            guard group.canModifySafety else { return false }
            guard group.category != .systemService else { return false }
            guard group.footprintBytes >= minFootprint else { return false }
            guard group.cpuPercent < 3.0 else { return false }
            if let frontPID = frontmostPID, group.processes.contains(where: { $0.pid == frontPID }) {
                return false
            }
            return !group.isBackgroundThrottled
        }

        guard !candidates.isEmpty else {
            return ActionReport(
                success: true,
                title: "Неактивные приложения уже оптимизированы",
                details: "Тяжёлых фоновых приложений без экономии памяти сейчас не найдено."
            )
        }

        var totalEstRAM: UInt64 = 0
        var affected: [String] = []
        for group in candidates {
            let res = unloadAppMemory(group: group, allProcesses: allProcesses)
            if res.success {
                totalEstRAM &+= res.estimatedFreedRAMBytes
                affected.append(group.id)
            }
        }

        return ActionReport(
            success: !affected.isEmpty,
            title: "Разгружено фоновых приложений: \(affected.count)",
            details: "Переведены в режим экономии памяти macOS (оценка выгрузки ~\(ByteFormatter.format(totalEstRAM))).",
            estimatedFreedRAMBytes: totalEstRAM,
            affectedGroupIDs: affected
        )
    }

    public func performBatch(
        kind: BatchOperationKind,
        groups: [AppGroup],
        allProcesses: [ProcessItem],
        nativeAppTerminator: ((Int32) -> Bool)? = nil,
        nativeForceTerminator: ((Int32) -> Bool)? = nil
    ) -> ActionReport {
        let actionable = groups.filter { kind == .resume ? !$0.isSystemProtected : $0.canModifySafety }
        guard !actionable.isEmpty else {
            return ActionReport(
                success: false,
                title: "Нет доступных приложений для пакетной операции",
                details: "Выбранные приложения защищены системой или находятся в белом списке."
            )
        }

        var okGroups: [String] = []
        var totalRAM: UInt64 = 0
        var totalSwap: UInt64 = 0

        for group in actionable {
            let report: ActionReport
            switch kind {
            case .unload:
                report = unloadAppMemory(group: group, allProcesses: allProcesses)
            case .freeze:
                report = setSuspended(group: group, suspend: true, allProcesses: allProcesses)
            case .resume:
                report = setSuspended(group: group, suspend: false, allProcesses: allProcesses)
            case .gracefulQuit:
                report = quitGracefully(group: group, allProcesses: allProcesses, nativeAppTerminator: nativeAppTerminator)
            case .forceKillTree:
                report = forceKillTree(group: group, allProcesses: allProcesses, nativeForceTerminator: nativeForceTerminator)
            }
            if report.success {
                okGroups.append(group.id)
                totalRAM &+= report.estimatedFreedRAMBytes
                totalSwap &+= report.estimatedFreedSwapBytes
            }
        }

        let verb: String
        switch kind {
        case .unload: verb = "Разгружено"
        case .freeze: verb = "Заморожено"
        case .resume: verb = "Разморожено"
        case .gracefulQuit: verb = "Отправлено на закрытие"
        case .forceKillTree: verb = "Принудительно завершено"
        }

        let memNote = (totalRAM > 0 || totalSwap > 0)
            ? " Оценка освобождения: ~\(ByteFormatter.format(totalRAM)) RAM и ~\(ByteFormatter.format(totalSwap)) Swap."
            : ""

        return ActionReport(
            success: !okGroups.isEmpty,
            title: "\(verb) приложений: \(okGroups.count) из \(actionable.count)",
            details: "Пакетная операция выполнена.\(memNote)",
            estimatedFreedRAMBytes: totalRAM,
            estimatedFreedSwapBytes: totalSwap,
            affectedGroupIDs: okGroups
        )
    }

    /// Runs `/usr/sbin/purge` via native macOS admin authentication dialog (`osascript`) to flush disk/page cache.
    public func purgeSystemCache() async -> ActionReport {
        var beforeRaw = mmr_system_memory_t()
        _ = mmr_get_system_memory(&beforeRaw)
        let beforeAvail = beforeRaw.available_ram_bytes

        let result = await Task.detached(priority: .userInitiated) { () -> (ok: Bool, stderr: String) in
            #if os(macOS)
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            proc.arguments = ["-e", "do shell script \"/usr/sbin/purge\" with administrator privileges"]
            let errPipe = Pipe()
            proc.standardOutput = FileHandle.nullDevice
            proc.standardError = errPipe
            do {
                try proc.run()
            } catch {
                return (false, error.localizedDescription)
            }
            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            let errText = String(data: errData, encoding: .utf8) ?? ""
            return (proc.terminationStatus == 0, errText)
            #else
            return (false, "Команда /usr/sbin/purge доступна только на macOS.")
            #endif
        }.value

        guard result.ok else {
            if result.stderr.contains("-128") || result.stderr.lowercased().contains("canceled") {
                return ActionReport(
                    success: false,
                    title: "Очистка кэша отменена",
                    details: "Ввод пароля администратора был отменён пользователем."
                )
            }
            return ActionReport(
                success: false,
                title: "Не удалось очистить системный кэш",
                details: result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        }

        try? await Task.sleep(nanoseconds: 350_000_000)
        var afterRaw = mmr_system_memory_t()
        _ = mmr_get_system_memory(&afterRaw)
        let afterAvail = afterRaw.available_ram_bytes
        let freed: UInt64 = afterAvail > beforeAvail ? (afterAvail - beforeAvail) : 0

        return ActionReport(
            success: true,
            title: "Системный кэш macOS очищен",
            details: freed > 0
                ? "Доступная память увеличилась на \(ByteFormatter.format(freed)) (сейчас свободно \(ByteFormatter.format(afterAvail)))."
                : "Неактивные файловые буферы сброшены. Доступно ОЗУ: \(ByteFormatter.format(afterAvail)).",
            estimatedFreedRAMBytes: freed
        )
    }

    /// Safely checks whether enough free RAM exists and optimizes Swap + PageCache without risking OOM.
    public func reclaimSwapSafely(
        currentSnapshot: SystemMemorySnapshot,
        groups: [AppGroup]
    ) async -> ActionReport {
        if currentSnapshot.swapUsedBytes < 16 * 1024 * 1024 {
            return ActionReport(
                success: true,
                title: "Подкачка уже чиста",
                details: "В файле подкачки сейчас почти нет данных (\(ByteFormatter.format(currentSnapshot.swapUsedBytes)))."
            )
        }

        let requiredAvailable = UInt64(Double(currentSnapshot.swapUsedBytes) * 1.2)
        let topSwapApps = groups
            .filter { $0.swapBytes > 0 && $0.canModifySafety }
            .sorted { $0.swapBytes > $1.swapBytes }
            .prefix(3)
            .map { "\($0.displayName) (\(ByteFormatter.format($0.swapBytes)))" }
            .joined(separator: ", ")

        if currentSnapshot.availableRAMBytes < requiredAvailable {
            let deficit = requiredAvailable - currentSnapshot.availableRAMBytes
            let hint = topSwapApps.isEmpty ? "" : " Лидеры по Swap: \(topSwapApps)."
            return ActionReport(
                success: false,
                title: "Недостаточно свободной RAM для безопасной разгрузки Swap",
                details: "В Swap лежит \(ByteFormatter.format(currentSnapshot.swapUsedBytes)), а доступно только \(ByteFormatter.format(currentSnapshot.availableRAMBytes)). Сначала закройте тяжёлые приложения ещё минимум на ~\(ByteFormatter.format(deficit)).\(hint)"
            )
        }

        // Flush file cache so XNU has maximum clean free pages to fault compressed/swap segments back smoothly
        let purgeReport = await purgeSystemCache()
        guard purgeReport.success else {
            return purgeReport
        }

        var afterSys = mmr_system_memory_t()
        _ = mmr_get_system_memory(&afterSys)
        let swapBefore = currentSnapshot.swapUsedBytes
        let swapAfter = afterSys.swap_used_bytes
        let reclaimedSwap = swapBefore > swapAfter ? (swapBefore - swapAfter) : 0

        let extraNote = topSwapApps.isEmpty
            ? "Ядро XNU автоматически вернёт оставшиеся страницы при обращении к ним."
            : "Больше всего страниц в подкачке удерживают: \(topSwapApps)."

        return ActionReport(
            success: true,
            title: "Оптимизация RAM и подкачки выполнена",
            details: "Освобождено буферов RAM: \(ByteFormatter.format(purgeReport.estimatedFreedRAMBytes)), подкачка уменьшилась на \(ByteFormatter.format(reclaimedSwap)). \(extraNote)",
            estimatedFreedRAMBytes: purgeReport.estimatedFreedRAMBytes,
            estimatedFreedSwapBytes: reclaimedSwap
        )
    }

    private static func setDarwinBackgroundPolicy(pid: Int32, background: Bool) -> Bool {
        #if os(macOS)
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/sbin/taskpolicy")
        proc.arguments = [background ? "-b" : "-B", "-p", "\(pid)"]
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            proc.waitUntilExit()
            return proc.terminationStatus == 0
        } catch {
            return false
        }
        #else
        return false
        #endif
    }
}
