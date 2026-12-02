import Foundation

public actor QuotaCoordinator {
    private let providers: [ProviderID: any QuotaProvider]
    private let cache: any SnapshotCacheStoring
    private let secrets: any SecretStoring
    private let notificationEngine: NotificationRuleEngine
    private let subprocessRunner: SubprocessRunner?

    private var snapshots: [ProviderID: ProviderSnapshot] = [:]
    private var inFlightProviders: Set<ProviderID> = []
    private var failureCounts: [ProviderID: Int] = [:]
    private var backoffSkipRemaining: [ProviderID: Int] = [:]
    private var isSleeping = false
    private var isNetworkOnline = true
    private var pollingTask: Task<Void, Never>?
    private var currentSettings: AppSettingsSnapshot

    private var onUpdate: @Sendable ([ProviderID: ProviderSnapshot], Date?) -> Void
    private let onAlert: @Sendable (QuotaAlertEvent) -> Void

    public init(
        providers: [any QuotaProvider],
        cache: any SnapshotCacheStoring,
        secrets: any SecretStoring,
        settings: AppSettingsSnapshot,
        subprocessRunner: SubprocessRunner? = nil,
        onUpdate: @escaping @Sendable ([ProviderID: ProviderSnapshot], Date?) -> Void = { _, _ in },
        onAlert: @escaping @Sendable (QuotaAlertEvent) -> Void = { SystemNotificationDispatcher.deliver($0) }
    ) {
        self.providers = Dictionary(uniqueKeysWithValues: providers.map { ($0.id, $0) })
        self.cache = cache
        self.secrets = secrets
        self.notificationEngine = NotificationRuleEngine()
        self.subprocessRunner = subprocessRunner
        self.currentSettings = settings
        self.onUpdate = onUpdate
        self.onAlert = onAlert
    }

    public func setOnUpdate(_ handler: @escaping @Sendable ([ProviderID: ProviderSnapshot], Date?) -> Void) {
        self.onUpdate = handler
    }

    public func start() async {
        // Step 1: Instant disk cache hydration (< 10ms)
        let cached = await cache.load()
        if !cached.isEmpty {
            for (pid, snap) in cached {
                snapshots[pid] = ProviderSnapshot(
                    provider: snap.provider,
                    freshness: .cachedOffline(reason: "正在刷新"),
                    planLabel: snap.planLabel,
                    meters: snap.meters,
                    auxiliaryCredit: snap.auxiliaryCredit,
                    capturedAt: snap.capturedAt
                )
            }
            onUpdate(snapshots, nil)
        }

        // Step 2: Immediate concurrent refresh + start adaptive polling loop
        await refreshAll(force: true)
        restartPollingLoop()
    }

    public func updateSettings(_ settings: AppSettingsSnapshot) {
        let intervalChanged = currentSettings.refreshIntervalSeconds != settings.refreshIntervalSeconds
        currentSettings = settings
        if intervalChanged {
            restartPollingLoop()
        }
    }

    public func handleSleep() {
        isSleeping = true
        pollingTask?.cancel()
        pollingTask = nil
        AppLogger.coordinator.info("System sleeping: paused polling.")
    }

    public func handleWake() {
        isSleeping = false
        AppLogger.coordinator.info("System woke: scheduling debounced refresh.")
        restartPollingLoop()
        Task {
            try? await Task.sleep(for: .seconds(2))
            await self.refreshAll(force: true)
        }
    }

    public func handleNetworkChange(isOnline: Bool) {
        let wasOffline = !isNetworkOnline
        isNetworkOnline = isOnline
        if isOnline && wasOffline && !isSleeping {
            Task {
                try? await Task.sleep(for: .seconds(2))
                await self.refreshAll(force: true)
            }
        }
    }

    public func handleTerminate() async {
        pollingTask?.cancel()
        pollingTask = nil
        await subprocessRunner?.terminateAllActiveProcesses()
    }

    public func refreshAll(force: Bool = false) async {
        guard !isSleeping else { return }
        let targetIDs = currentSettings.enabledProviders.filter { providers[$0] != nil }
        if force {
            failureCounts.removeAll()
            backoffSkipRemaining.removeAll()
        }

        await withTaskGroup(of: Void.self) { group in
            for pid in targetIDs {
                group.addTask {
                    await self.refreshSingle(pid, force: force)
                }
            }
        }

        await cache.save(snapshots)
    }

    public func refreshSingle(_ providerID: ProviderID, force: Bool = true) async {
        guard let provider = providers[providerID] else { return }
        guard !inFlightProviders.contains(providerID) else { return }

        if !force {
            if provider.requiresNetwork && !isNetworkOnline {
                return
            }
            if let skip = backoffSkipRemaining[providerID], skip > 0 {
                backoffSkipRemaining[providerID] = skip - 1
                return
            }
        }

        inFlightProviders.insert(providerID)
        defer { inFlightProviders.remove(providerID) }

        let context = ProviderExecutionContext(
            customBinaryPath: currentSettings.customBinaryPaths[providerID],
            overrideSecret: secrets.readSecret(for: providerID),
            language: currentSettings.language.resolved(),
            now: Date()
        )

        let result = await provider.fetchSnapshot(context: context)
        let merged = merge(result: result, for: providerID, previous: snapshots[providerID])
        snapshots[providerID] = merged

        if case .snapshot = result {
            failureCounts[providerID] = 0
            backoffSkipRemaining[providerID] = 0
        } else if case .failure = result {
            let count = (failureCounts[providerID] ?? 0) + 1
            failureCounts[providerID] = count
            let skip = min(4, 1 << min(count - 1, 2))
            backoffSkipRemaining[providerID] = skip
        }

        let prefs = NotificationPreferences(
            notifyBelow20: currentSettings.notifyBelow20,
            notifyBelow5: currentSettings.notifyBelow5,
            notifyOnReset: currentSettings.notifyOnReset
        )
        let events = await notificationEngine.evaluate(snapshot: merged, preferences: prefs)
        for event in events {
            onAlert(event)
        }

        onUpdate(snapshots, Date())
    }

    public func runDoctorAll() async -> [ProviderDoctorReport] {
        var reports: [ProviderDoctorReport] = []
        for pid in ProviderID.allCases {
            guard let provider = providers[pid] else { continue }
            let context = ProviderExecutionContext(
                customBinaryPath: currentSettings.customBinaryPaths[pid],
                overrideSecret: secrets.readSecret(for: pid),
                language: currentSettings.language.resolved(),
                now: Date()
            )
            let report = await provider.diagnose(context: context)
            reports.append(report)
        }
        return reports
    }

    private func merge(
        result: ProviderFetchResult,
        for providerID: ProviderID,
        previous: ProviderSnapshot?
    ) -> ProviderSnapshot {
        switch result {
        case .snapshot(let snap):
            return snap
        case .hostOffline(let reason):
            if let previous, !previous.meters.isEmpty {
                return ProviderSnapshot(
                    provider: providerID,
                    freshness: .cachedOffline(reason: reason),
                    planLabel: previous.planLabel,
                    meters: previous.meters,
                    auxiliaryCredit: previous.auxiliaryCredit,
                    capturedAt: previous.capturedAt
                )
            }
            return ProviderSnapshot(
                provider: providerID,
                freshness: .cachedOffline(reason: reason),
                capturedAt: Date()
            )
        case .authRequired(let hint):
            return ProviderSnapshot(
                provider: providerID,
                freshness: .authRequired(hint: hint),
                planLabel: previous?.planLabel,
                meters: previous?.meters ?? [],
                auxiliaryCredit: previous?.auxiliaryCredit,
                capturedAt: previous?.capturedAt ?? Date()
            )
        case .failure(let message):
            if let previous, !previous.meters.isEmpty {
                return ProviderSnapshot(
                    provider: providerID,
                    freshness: .error(message: message),
                    planLabel: previous.planLabel,
                    meters: previous.meters,
                    auxiliaryCredit: previous.auxiliaryCredit,
                    capturedAt: previous.capturedAt
                )
            }
            return ProviderSnapshot(
                provider: providerID,
                freshness: .error(message: message),
                capturedAt: Date()
            )
        }
    }

    private func restartPollingLoop() {
        pollingTask?.cancel()
        guard !isSleeping else { return }
        let baseSeconds = max(AppConstants.minimumRefreshIntervalSeconds, currentSettings.refreshIntervalSeconds)
        pollingTask = Task { [weak self] in
            while !Task.isCancelled {
                let jitter = Double.random(in: -5.0...5.0)
                let delay = max(30.0, Double(baseSeconds) + jitter)
                try? await Task.sleep(for: .seconds(delay))
                if Task.isCancelled { break }
                await self?.refreshAll(force: false)
            }
        }
    }
}
