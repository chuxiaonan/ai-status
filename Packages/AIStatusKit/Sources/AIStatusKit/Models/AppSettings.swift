import Foundation

public enum MenuBarDisplayMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case smartFocus
    case iconOnly
    case compactMulti

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .smartFocus: return "聚焦"
        case .iconOnly: return "图标"
        case .compactMulti: return "并排"
        }
    }
}

public enum AppConstants {
    public static let bundleIdentifier = "com.aistatus.app"
    public static let osLogSubsystem = "com.aistatus.app"
    public static let keychainService = "com.aistatus.credentials"
    public static let minimumRefreshIntervalSeconds = 30
    public static let snapshotCacheSchemaVersion = 1
}

public enum SettingsKeys {
    public static let menuBarMode = "aistatus.menuBarMode"
    public static let showShortCodeInFocus = "aistatus.showShortCodeInFocus"
    public static let refreshIntervalSeconds = "aistatus.refreshIntervalSeconds"
    public static let enabledProviders = "aistatus.enabledProviders"
    public static let notifyBelow20 = "aistatus.notifyBelow20"
    public static let notifyBelow5 = "aistatus.notifyBelow5"
    public static let notifyOnReset = "aistatus.notifyOnReset"
    public static let customBinaryPaths = "aistatus.customBinaryPaths"
    public static let language = "aistatus.language"
}

public struct AppSettingsSnapshot: Sendable, Equatable {
    public var menuBarMode: MenuBarDisplayMode
    public var showShortCodeInFocus: Bool
    public var refreshIntervalSeconds: Int
    public var enabledProviders: [ProviderID]
    public var notifyBelow20: Bool
    public var notifyBelow5: Bool
    public var notifyOnReset: Bool
    public var customBinaryPaths: [ProviderID: String]
    public var language: AppLanguage

    public init(
        menuBarMode: MenuBarDisplayMode = .smartFocus,
        showShortCodeInFocus: Bool = true,
        refreshIntervalSeconds: Int = 180,
        enabledProviders: [ProviderID] = ProviderID.allCases,
        notifyBelow20: Bool = true,
        notifyBelow5: Bool = true,
        notifyOnReset: Bool = false,
        customBinaryPaths: [ProviderID: String] = [:],
        language: AppLanguage = .system
    ) {
        self.menuBarMode = menuBarMode
        self.showShortCodeInFocus = showShortCodeInFocus
        self.refreshIntervalSeconds = max(AppConstants.minimumRefreshIntervalSeconds, refreshIntervalSeconds)
        self.enabledProviders = enabledProviders
        self.notifyBelow20 = notifyBelow20
        self.notifyBelow5 = notifyBelow5
        self.notifyOnReset = notifyOnReset
        self.customBinaryPaths = customBinaryPaths
        self.language = language
    }

    public static func load(from defaults: UserDefaults = .standard) -> AppSettingsSnapshot {
        let modeRaw = defaults.string(forKey: SettingsKeys.menuBarMode) ?? MenuBarDisplayMode.smartFocus.rawValue
        let mode = MenuBarDisplayMode(rawValue: modeRaw) ?? .smartFocus

        let showShort = defaults.object(forKey: SettingsKeys.showShortCodeInFocus) as? Bool ?? true
        let rawInterval = defaults.object(forKey: SettingsKeys.refreshIntervalSeconds) as? Int ?? 180
        let interval = max(AppConstants.minimumRefreshIntervalSeconds, rawInterval)

        let enabledRaw = defaults.stringArray(forKey: SettingsKeys.enabledProviders)
        let enabled: [ProviderID]
        if let enabledRaw {
            enabled = enabledRaw.compactMap(ProviderID.init(rawValue:))
        } else {
            enabled = ProviderID.allCases
        }

        let notify20 = defaults.object(forKey: SettingsKeys.notifyBelow20) as? Bool ?? true
        let notify5 = defaults.object(forKey: SettingsKeys.notifyBelow5) as? Bool ?? true
        let notifyReset = defaults.object(forKey: SettingsKeys.notifyOnReset) as? Bool ?? false

        var customPaths: [ProviderID: String] = [:]
        if let dict = defaults.dictionary(forKey: SettingsKeys.customBinaryPaths) as? [String: String] {
            for (k, v) in dict {
                if let pid = ProviderID(rawValue: k), !v.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    customPaths[pid] = v
                }
            }
        }

        let langRaw = defaults.string(forKey: SettingsKeys.language) ?? AppLanguage.system.rawValue
        let language = AppLanguage(rawValue: langRaw) ?? .system

        return AppSettingsSnapshot(
            menuBarMode: mode,
            showShortCodeInFocus: showShort,
            refreshIntervalSeconds: interval,
            enabledProviders: enabled,
            notifyBelow20: notify20,
            notifyBelow5: notify5,
            notifyOnReset: notifyReset,
            customBinaryPaths: customPaths,
            language: language
        )
    }

    public func save(to defaults: UserDefaults = .standard) {
        defaults.set(menuBarMode.rawValue, forKey: SettingsKeys.menuBarMode)
        defaults.set(showShortCodeInFocus, forKey: SettingsKeys.showShortCodeInFocus)
        defaults.set(max(AppConstants.minimumRefreshIntervalSeconds, refreshIntervalSeconds), forKey: SettingsKeys.refreshIntervalSeconds)
        defaults.set(enabledProviders.map(\.rawValue), forKey: SettingsKeys.enabledProviders)
        defaults.set(notifyBelow20, forKey: SettingsKeys.notifyBelow20)
        defaults.set(notifyBelow5, forKey: SettingsKeys.notifyBelow5)
        defaults.set(notifyOnReset, forKey: SettingsKeys.notifyOnReset)
        let rawPaths = Dictionary(uniqueKeysWithValues: customBinaryPaths.map { ($0.key.rawValue, $0.value) })
        defaults.set(rawPaths, forKey: SettingsKeys.customBinaryPaths)
        defaults.set(language.rawValue, forKey: SettingsKeys.language)
    }
}
