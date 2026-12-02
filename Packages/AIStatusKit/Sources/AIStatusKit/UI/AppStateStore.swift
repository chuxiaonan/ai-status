import AppKit
import Foundation
import Observation

@MainActor
@Observable
public final class AppStateStore {
    public var snapshots: [ProviderID: ProviderSnapshot] = [:]
    public var settings: AppSettingsSnapshot
    public var isRefreshing: Bool = false
    public var hasCompletedInitialLoad: Bool = false
    public var lastUpdatedAt: Date?
    public var doctorReports: [ProviderDoctorReport] = []
    public var isRunningDoctor: Bool = false
    public var isDarkAppearance: Bool = false

    // Lightweight UI interaction states (kept in @Observable so CommandLineTools builds without Xcode SwiftUIMacros)
    public var expandedProviders: Set<ProviderID> = []
    public var hoveredHeaderProvider: ProviderID?
    public var hoveredMeterID: String?
    public var launchAtLogin: Bool = LaunchAtLoginManager.isEnabled
    public var launchAtLoginError: String?
    public var tokenDrafts: [ProviderID: String] = [:]
    public var binaryPathDrafts: [ProviderID: String] = [:]
    public var settingsStatusBanner: String?

    private let coordinator: QuotaCoordinator
    private let secrets: any SecretStoring
    private var envObserver: SystemEnvironmentObserver?
    private var appearanceObservation: NSKeyValueObservation?
    private var lastManualRefreshAt: Date?

    public init(
        providers: [any QuotaProvider],
        cache: any SnapshotCacheStoring,
        secrets: any SecretStoring,
        settings: AppSettingsSnapshot,
        subprocessRunner: SubprocessRunner? = nil,
        observeSystemEvents: Bool = true
    ) {
        self.settings = settings
        self.secrets = secrets

        self.coordinator = QuotaCoordinator(
            providers: providers,
            cache: cache,
            secrets: secrets,
            settings: settings,
            subprocessRunner: subprocessRunner
        )

        self.isDarkAppearance = Self.detectDarkAppearance()
        if observeSystemEvents {
            setupObservers()
            SystemNotificationDispatcher.requestPermissionIfNeeded()
        }

        Task { [weak self] in
            guard let self else { return }
            await self.coordinator.setOnUpdate { [weak self] newSnapshots, updatedAt in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.snapshots = newSnapshots
                    if let updatedAt {
                        self.lastUpdatedAt = updatedAt
                        self.hasCompletedInitialLoad = true
                    }
                }
            }
            await self.coordinator.start()
            self.hasCompletedInitialLoad = true
        }
    }

    public static func makeLive() -> AppStateStore {
        let runner = SubprocessRunner()
        let pathResolver = BinaryPathResolver(runner: runner)
        let httpClient = URLSessionHTTPClient()
        let processInspector = LocalProcessInspector(runner: runner)
        let cache = SnapshotDiskCache()
        let secrets = KeychainVault()
        let settings = AppSettingsSnapshot.load()

        let providers: [any QuotaProvider] = [
            CodexProvider(httpClient: httpClient, pathResolver: pathResolver, runner: runner),
            AntigravityProvider(httpClient: httpClient, processInspector: processInspector),
            GrokBotProvider(pathResolver: pathResolver, runner: runner)
        ]

        return AppStateStore(
            providers: providers,
            cache: cache,
            secrets: secrets,
            settings: settings,
            subprocessRunner: runner,
            observeSystemEvents: true
        )
    }

    public static func makeMock() -> AppStateStore {
        AppStateStore(
            providers: MockQuotaProvider.sampleProviders(),
            cache: InMemorySnapshotCache(),
            secrets: InMemorySecretStore(),
            settings: AppSettingsSnapshot(),
            observeSystemEvents: false
        )
    }

    public var resolvedLanguage: ResolvedLanguage {
        settings.language.resolved()
    }

    public var bottleneck: BottleneckSelection? {
        QuotaEvaluators.selectBottleneck(
            snapshots: snapshots,
            enabledOrder: settings.enabledProviders
        )
    }

    public func updateSettings(_ mutate: (inout AppSettingsSnapshot) -> Void) {
        mutate(&settings)
        settings.save()
        let updated = settings
        Task {
            await coordinator.updateSettings(updated)
        }
    }

    public func manualRefresh() {
        let now = Date()
        if let last = lastManualRefreshAt, now.timeIntervalSince(last) < 5.0 {
            return
        }
        lastManualRefreshAt = now
        isRefreshing = true
        Task {
            await coordinator.refreshAll(force: true)
            self.isRefreshing = false
        }
    }

    public func refreshSingle(_ provider: ProviderID) {
        Task {
            await coordinator.refreshSingle(provider, force: true)
        }
    }

    public func handlePopoverOpened() {
        isDarkAppearance = Self.detectDarkAppearance()
        let now = Date()
        if lastUpdatedAt == nil || now.timeIntervalSince(lastUpdatedAt!) > 30.0 {
            Task {
                await coordinator.refreshAll(force: false)
            }
        }
    }

    public func runDoctor() {
        isRunningDoctor = true
        Task {
            let reports = await coordinator.runDoctorAll()
            self.doctorReports = reports
            self.isRunningDoctor = false
        }
    }

    public func hasOverrideSecret(for provider: ProviderID) -> Bool {
        secrets.readSecret(for: provider) != nil
    }

    public func saveOverrideSecret(_ token: String, for provider: ProviderID) throws {
        try secrets.saveSecret(token, for: provider)
        refreshSingle(provider)
    }

    public func clearOverrideSecret(for provider: ProviderID) throws {
        try secrets.deleteSecret(for: provider)
        refreshSingle(provider)
    }

    public func openQuickAction(for provider: ProviderID) {
        for appPath in provider.macAppBundlePaths {
            if FileManager.default.fileExists(atPath: appPath) {
                NSWorkspace.shared.openApplication(
                    at: URL(fileURLWithPath: appPath),
                    configuration: NSWorkspace.OpenConfiguration()
                )
                return
            }
        }
        if let url = provider.quickOpenURL {
            NSWorkspace.shared.open(url)
        }
    }

    private func setupObservers() {
        let coord = self.coordinator
        let observer = SystemEnvironmentObserver(
            onSleep: {
                Task { await coord.handleSleep() }
            },
            onWake: {
                Task { await coord.handleWake() }
            },
            onNetworkChange: { isOnline in
                Task { await coord.handleNetworkChange(isOnline: isOnline) }
            },
            onTerminate: {
                Task { await coord.handleTerminate() }
            }
        )
        observer.start()
        self.envObserver = observer

        appearanceObservation = NSApp?.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
            Task { @MainActor in
                self?.isDarkAppearance = Self.detectDarkAppearance()
            }
        }
    }

    private static func detectDarkAppearance() -> Bool {
        let appearance = NSApp?.effectiveAppearance ?? NSAppearance.currentDrawing()
        return appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }
}

private actor InMemorySnapshotCache: SnapshotCacheStoring {
    private var storage: [ProviderID: ProviderSnapshot] = [:]
    func load() -> [ProviderID: ProviderSnapshot] { storage }
    func save(_ snapshots: [ProviderID: ProviderSnapshot]) { storage = snapshots }
}

private final class InMemorySecretStore: SecretStoring, @unchecked Sendable {
    private var storage: [ProviderID: String] = [:]
    func readSecret(for provider: ProviderID) -> String? { storage[provider] }
    func saveSecret(_ value: String, for provider: ProviderID) throws { storage[provider] = value }
    func deleteSecret(for provider: ProviderID) throws { storage.removeValue(forKey: provider) }
}
