import Foundation

public enum MemoryPressureLevel: Int, Codable, CaseIterable, Sendable {
    case normal = 1
    case warning = 2
    case critical = 4

    public init(rawKernelValue: Int32) {
        if rawKernelValue >= 4 {
            self = .critical
        } else if rawKernelValue >= 2 {
            self = .warning
        } else {
            self = .normal
        }
    }

    public var titleRu: String {
        switch self {
        case .normal: return "Норма"
        case .warning: return "Внимание"
        case .critical: return "Критично"
        }
    }

    public var subtitleRu: String {
        switch self {
        case .normal: return "Памяти достаточно, система работает плавно"
        case .warning: return "Высокая нагрузка, macOS активно сжимает память"
        case .critical: return "Нехватка ОЗУ и активная подкачка на SSD"
        }
    }

    public var symbolName: String {
        switch self {
        case .normal: return "checkmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .critical: return "flame.fill"
        }
    }
}

public enum AppCategory: String, Codable, CaseIterable, Sendable {
    case userApp
    case backgroundTool
    case systemService

    public var titleRu: String {
        switch self {
        case .userApp: return "Приложение"
        case .backgroundTool: return "Фоновый процесс"
        case .systemService: return "Системная служба"
        }
    }
}

public struct SystemMemorySnapshot: Equatable, Sendable {
    public let timestamp: Date
    public let totalRAMBytes: UInt64
    public let usedRAMBytes: UInt64
    public let availableRAMBytes: UInt64
    public let appRAMBytes: UInt64
    public let wiredRAMBytes: UInt64
    public let compressedRAMBytes: UInt64
    public let cachedFilesBytes: UInt64
    public let freeRAMBytes: UInt64

    public let swapTotalBytes: UInt64
    public let swapUsedBytes: UInt64
    public let swapFreeBytes: UInt64
    public let swapInBytesPerSec: Double
    public let swapOutBytesPerSec: Double
    public let swapEncrypted: Bool
    public let pageSizeBytes: UInt32
    public let pressureLevel: MemoryPressureLevel

    public init(
        timestamp: Date = Date(),
        totalRAMBytes: UInt64,
        usedRAMBytes: UInt64,
        availableRAMBytes: UInt64,
        appRAMBytes: UInt64,
        wiredRAMBytes: UInt64,
        compressedRAMBytes: UInt64,
        cachedFilesBytes: UInt64,
        freeRAMBytes: UInt64,
        swapTotalBytes: UInt64,
        swapUsedBytes: UInt64,
        swapFreeBytes: UInt64,
        swapInBytesPerSec: Double,
        swapOutBytesPerSec: Double,
        swapEncrypted: Bool,
        pageSizeBytes: UInt32,
        pressureLevel: MemoryPressureLevel
    ) {
        self.timestamp = timestamp
        self.totalRAMBytes = totalRAMBytes
        self.usedRAMBytes = usedRAMBytes
        self.availableRAMBytes = availableRAMBytes
        self.appRAMBytes = appRAMBytes
        self.wiredRAMBytes = wiredRAMBytes
        self.compressedRAMBytes = compressedRAMBytes
        self.cachedFilesBytes = cachedFilesBytes
        self.freeRAMBytes = freeRAMBytes
        self.swapTotalBytes = swapTotalBytes
        self.swapUsedBytes = swapUsedBytes
        self.swapFreeBytes = swapFreeBytes
        self.swapInBytesPerSec = swapInBytesPerSec
        self.swapOutBytesPerSec = swapOutBytesPerSec
        self.swapEncrypted = swapEncrypted
        self.pageSizeBytes = pageSizeBytes
        self.pressureLevel = pressureLevel
    }

    public static var empty: SystemMemorySnapshot {
        SystemMemorySnapshot(
            totalRAMBytes: 16 * 1024 * 1024 * 1024,
            usedRAMBytes: 0,
            availableRAMBytes: 16 * 1024 * 1024 * 1024,
            appRAMBytes: 0,
            wiredRAMBytes: 0,
            compressedRAMBytes: 0,
            cachedFilesBytes: 0,
            freeRAMBytes: 16 * 1024 * 1024 * 1024,
            swapTotalBytes: 0,
            swapUsedBytes: 0,
            swapFreeBytes: 0,
            swapInBytesPerSec: 0,
            swapOutBytesPerSec: 0,
            swapEncrypted: true,
            pageSizeBytes: 16384,
            pressureLevel: .normal
        )
    }

    public var ramUsagePercent: Double {
        guard totalRAMBytes > 0 else { return 0 }
        return min(100.0, max(0.0, (Double(usedRAMBytes) / Double(totalRAMBytes)) * 100.0))
    }

    public var swapUsagePercent: Double {
        guard swapTotalBytes > 0 else { return 0 }
        return min(100.0, max(0.0, (Double(swapUsedBytes) / Double(swapTotalBytes)) * 100.0))
    }

    public var totalSwapThroughputPerSec: Double {
        swapInBytesPerSec + swapOutBytesPerSec
    }

    public var isSwapThrashing: Bool {
        totalSwapThroughputPerSec >= 4.0 * 1024.0 * 1024.0
    }

    public var swapActivityLabelRu: String {
        if isSwapThrashing {
            return "Интенсивный обмен (система может тормозить)"
        } else if totalSwapThroughputPerSec > 64.0 * 1024.0 {
            return "Умеренный обмен страниц"
        } else if swapUsedBytes > 0 {
            return "Спящие данные в подкачке (обмена нет)"
        } else {
            return "Подкачка не используется"
        }
    }
}

public struct ProcessItem: Identifiable, Equatable, Sendable {
    public let pid: Int32
    public let ppid: Int32
    public let uid: UInt32
    public let name: String
    public let execPath: String
    public let appBundlePath: String?
    public let ramBytes: UInt64
    public let residentBytes: UInt64
    public let compressedBytes: UInt64
    public let swapBytes: UInt64
    public let footprintBytes: UInt64
    public let cpuPercent: Double
    public let isSuspended: Bool
    public let isBackgroundThrottled: Bool

    public var id: Int32 { pid }

    public var totalMemoryBytes: UInt64 {
        ramBytes + swapBytes
    }

    public init(
        pid: Int32,
        ppid: Int32,
        uid: UInt32,
        name: String,
        execPath: String,
        appBundlePath: String?,
        ramBytes: UInt64,
        residentBytes: UInt64,
        compressedBytes: UInt64,
        swapBytes: UInt64,
        footprintBytes: UInt64,
        cpuPercent: Double,
        isSuspended: Bool,
        isBackgroundThrottled: Bool
    ) {
        self.pid = pid
        self.ppid = ppid
        self.uid = uid
        self.name = name
        self.execPath = execPath
        self.appBundlePath = appBundlePath
        self.ramBytes = ramBytes
        self.residentBytes = residentBytes
        self.compressedBytes = compressedBytes
        self.swapBytes = swapBytes
        self.footprintBytes = footprintBytes
        self.cpuPercent = cpuPercent
        self.isSuspended = isSuspended
        self.isBackgroundThrottled = isBackgroundThrottled
    }
}

public struct AppGroup: Identifiable, Equatable, Sendable {
    public let id: String
    public let displayName: String
    public let bundlePath: String?
    public let bundleIdentifier: String?
    public let leaderPID: Int32
    public let category: AppCategory
    public let processes: [ProcessItem]
    public let ramBytes: UInt64
    public let residentBytes: UInt64
    public let compressedBytes: UInt64
    public let swapBytes: UInt64
    public let footprintBytes: UInt64
    public let cpuPercent: Double
    public let isSystemProtected: Bool
    public let isWhitelisted: Bool
    public let isBackgroundThrottled: Bool

    public var processCount: Int { processes.count }

    public var totalMemoryBytes: UInt64 {
        ramBytes + swapBytes
    }

    public var isSuspended: Bool {
        !processes.isEmpty && processes.allSatisfy { $0.isSuspended }
    }

    public var isPartiallySuspended: Bool {
        processes.contains(where: { $0.isSuspended }) && !isSuspended
    }

    public var canModifySafety: Bool {
        !isSystemProtected && !isWhitelisted
    }

    public func sharePercent(of totalRAMBytes: UInt64) -> Double {
        guard totalRAMBytes > 0 else { return 0 }
        return (Double(footprintBytes) / Double(totalRAMBytes)) * 100.0
    }

    public init(
        id: String,
        displayName: String,
        bundlePath: String?,
        bundleIdentifier: String?,
        leaderPID: Int32,
        category: AppCategory,
        processes: [ProcessItem],
        ramBytes: UInt64,
        residentBytes: UInt64,
        compressedBytes: UInt64,
        swapBytes: UInt64,
        footprintBytes: UInt64,
        cpuPercent: Double,
        isSystemProtected: Bool,
        isWhitelisted: Bool,
        isBackgroundThrottled: Bool
    ) {
        self.id = id
        self.displayName = displayName
        self.bundlePath = bundlePath
        self.bundleIdentifier = bundleIdentifier
        self.leaderPID = leaderPID
        self.category = category
        self.processes = processes
        self.ramBytes = ramBytes
        self.residentBytes = residentBytes
        self.compressedBytes = compressedBytes
        self.swapBytes = swapBytes
        self.footprintBytes = footprintBytes
        self.cpuPercent = cpuPercent
        self.isSystemProtected = isSystemProtected
        self.isWhitelisted = isWhitelisted
        self.isBackgroundThrottled = isBackgroundThrottled
    }
}

public struct MemoryHistoryPoint: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let timestamp: Date
    public let ramPercent: Double
    public let swapUsedBytes: UInt64
    public let compressedBytes: UInt64
    public let pressure: MemoryPressureLevel

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        ramPercent: Double,
        swapUsedBytes: UInt64,
        compressedBytes: UInt64,
        pressure: MemoryPressureLevel
    ) {
        self.id = id
        self.timestamp = timestamp
        self.ramPercent = ramPercent
        self.swapUsedBytes = swapUsedBytes
        self.compressedBytes = compressedBytes
        self.pressure = pressure
    }
}

public enum ByteFormatter {
    private static let kb: Double = 1024.0
    private static let mb: Double = 1024.0 * 1024.0
    private static let gb: Double = 1024.0 * 1024.0 * 1024.0

    public static func format(_ bytes: UInt64) -> String {
        if bytes == 0 {
            return "0 МБ"
        }
        let d = Double(bytes)
        if d >= gb {
            return String(format: "%.2f ГБ", d / gb)
        } else if d >= 100.0 * mb {
            return String(format: "%.0f МБ", d / mb)
        } else if d >= mb {
            return String(format: "%.1f МБ", d / mb)
        } else {
            return String(format: "%.0f КБ", max(1.0, d / kb))
        }
    }

    public static func formatSignedDelta(_ deltaBytes: Int64) -> String {
        let absVal = UInt64(abs(deltaBytes))
        let formatted = format(absVal)
        return deltaBytes >= 0 ? "+\(formatted)" : "-\(formatted)"
    }

    public static func formatCompactMenuBar(_ bytes: UInt64) -> String {
        let d = Double(bytes)
        if d >= gb {
            return String(format: "%.1fG", d / gb)
        } else if d >= mb {
            return String(format: "%.0fM", d / mb)
        } else {
            return "0M"
        }
    }

    public static func formatRate(_ bytesPerSec: Double) -> String {
        if bytesPerSec < 1024.0 {
            return "0 КБ/с"
        } else if bytesPerSec >= gb {
            return String(format: "%.2f ГБ/с", bytesPerSec / gb)
        } else if bytesPerSec >= mb {
            return String(format: "%.1f МБ/с", bytesPerSec / mb)
        } else {
            return String(format: "%.0f КБ/с", bytesPerSec / kb)
        }
    }

    /// Parses macOS `top` memory strings such as "142M+", "12G", "512K-", "0B".
    public static func parseTopMemoryToken(_ token: String) -> UInt64 {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "+-"))
        guard !trimmed.isEmpty else { return 0 }

        let upper = trimmed.uppercased()
        let multiplier: Double
        let numberPart: String

        if upper.hasSuffix("G") {
            multiplier = gb
            numberPart = String(upper.dropLast())
        } else if upper.hasSuffix("M") {
            multiplier = mb
            numberPart = String(upper.dropLast())
        } else if upper.hasSuffix("K") {
            multiplier = kb
            numberPart = String(upper.dropLast())
        } else if upper.hasSuffix("B") {
            multiplier = 1.0
            numberPart = String(upper.dropLast())
        } else {
            multiplier = 1.0
            numberPart = upper
        }

        guard let value = Double(numberPart), value > 0 else { return 0 }
        return UInt64(value * multiplier)
    }
}
