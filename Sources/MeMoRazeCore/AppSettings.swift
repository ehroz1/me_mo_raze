import Foundation

public enum MenuBarDisplayStyle: String, CaseIterable, Codable, Sendable {
    case minimalPercent = "minimal_percent"
    case ramAndSwap = "ram_and_swap"
    case availableOnly = "available_only"
    case iconOnly = "icon_only"

    public var titleRu: String {
        switch self {
        case .minimalPercent: return "Минималистичный (● 68%)"
        case .ramAndSwap: return "RAM + Подкачка (● 10.8G · 1.2G)"
        case .availableOnly: return "Свободно ОЗУ (● своб. 5.2G)"
        case .iconOnly: return "Только индикатор (●)"
        }
    }
}

public enum AppSortField: String, CaseIterable, Codable, Sendable {
    case ram = "ram"
    case swap = "swap"
    case total = "total"
    case cpu = "cpu"
    case name = "name"

    public var titleRu: String {
        switch self {
        case .ram: return "По RAM"
        case .swap: return "По подкачке (Swap)"
        case .total: return "По сумме (RAM+Swap)"
        case .cpu: return "По CPU"
        case .name: return "По имени"
        }
    }
}

public enum AppFilterScope: String, CaseIterable, Codable, Sendable {
    case userApps = "user_apps"
    case all = "all"
    case swapLeaders = "swap_leaders"
    case backgroundIdle = "background_idle"
    case suspended = "suspended"
    case whitelisted = "whitelisted"

    public var titleRu: String {
        switch self {
        case .userApps: return "Мои приложения"
        case .all: return "Все процессы"
        case .swapLeaders: return "Лидеры по Swap"
        case .backgroundIdle: return "Фоновые / неактивные"
        case .suspended: return "Замороженные"
        case .whitelisted: return "Белый список"
        }
    }
}

public final class SettingsStore {
    private let defaults: UserDefaults

    private enum Keys {
        static let menuBarStyle = "mmr.menuBarStyle"
        static let refreshInterval = "mmr.refreshInterval"
        static let notificationsEnabled = "mmr.notificationsEnabled"
        static let ramAlertThreshold = "mmr.ramAlertThreshold"
        static let swapAlertMB = "mmr.swapAlertMB"
        static let whitelist = "mmr.whitelist"
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public var menuBarStyle: MenuBarDisplayStyle {
        get {
            guard let raw = defaults.string(forKey: Keys.menuBarStyle),
                  let style = MenuBarDisplayStyle(rawValue: raw) else {
                return .ramAndSwap
            }
            return style
        }
        set {
            defaults.set(newValue.rawValue, forKey: Keys.menuBarStyle)
        }
    }

    public var refreshIntervalSeconds: Double {
        get {
            let v = defaults.double(forKey: Keys.refreshInterval)
            return v >= 1.0 ? v : 2.0
        }
        set {
            defaults.set(max(1.0, min(15.0, newValue)), forKey: Keys.refreshInterval)
        }
    }

    public var notificationsEnabled: Bool {
        get {
            if defaults.object(forKey: Keys.notificationsEnabled) == nil {
                return true
            }
            return defaults.bool(forKey: Keys.notificationsEnabled)
        }
        set {
            defaults.set(newValue, forKey: Keys.notificationsEnabled)
        }
    }

    public var ramAlertPercent: Double {
        get {
            let v = defaults.double(forKey: Keys.ramAlertThreshold)
            return (v >= 50.0 && v <= 99.0) ? v : 85.0
        }
        set {
            defaults.set(max(50.0, min(99.0, newValue)), forKey: Keys.ramAlertThreshold)
        }
    }

    public var swapAlertMB: Int {
        get {
            if defaults.object(forKey: Keys.swapAlertMB) == nil {
                return 2048
            }
            return max(256, defaults.integer(forKey: Keys.swapAlertMB))
        }
        set {
            defaults.set(max(256, newValue), forKey: Keys.swapAlertMB)
        }
    }

    public var whitelistedIDs: Set<String> {
        get {
            let arr = defaults.stringArray(forKey: Keys.whitelist) ?? []
            return Set(arr)
        }
        set {
            defaults.set(Array(newValue).sorted(), forKey: Keys.whitelist)
        }
    }

    @discardableResult
    public func toggleWhitelist(groupID: String) -> Bool {
        var current = whitelistedIDs
        let isNowWhitelisted: Bool
        if current.contains(groupID) {
            current.remove(groupID)
            isNowWhitelisted = false
        } else {
            current.insert(groupID)
            isNowWhitelisted = true
        }
        whitelistedIDs = current
        return isNowWhitelisted
    }
}
