import Foundation

public struct GrokBotProvider: QuotaProvider {
    public let id: ProviderID = .grokBot
    public let requiresNetwork: Bool = false

    private let pathResolver: any BinaryPathResolving
    private let runner: any SubprocessRunning
    private let desktopStatusURLOverride: URL?
    private let persistenceDirURLOverride: URL?
    private let usageLedgerURLOverride: URL?

    public init(
        pathResolver: any BinaryPathResolving,
        runner: any SubprocessRunning,
        desktopStatusURLOverride: URL? = nil,
        persistenceDirURLOverride: URL? = nil,
        usageLedgerURLOverride: URL? = nil
    ) {
        self.pathResolver = pathResolver
        self.runner = runner
        self.desktopStatusURLOverride = desktopStatusURLOverride
        self.persistenceDirURLOverride = persistenceDirURLOverride
        self.usageLedgerURLOverride = usageLedgerURLOverride
    }

    private var appSupportDir: URL {
        URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/Application Support/Grok Bot", isDirectory: true)
    }

    private var desktopStatusURL: URL {
        desktopStatusURLOverride ?? appSupportDir.appendingPathComponent("desktop-status.json")
    }

    private var persistenceDirURL: URL {
        persistenceDirURLOverride ?? appSupportDir.appendingPathComponent("sand-client-persistence", isDirectory: true)
    }

    private var usageLedgerURL: URL {
        usageLedgerURLOverride ?? URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent(".grokbot-usage/latest.json")
    }

    public func fetchSnapshot(context: ProviderExecutionContext) async -> ProviderFetchResult {
        // Tier 1: Strictly read-only Grok Bot Desktop persistence cache (*.weekly-usage.cache)
        if let cacheSnapshot = readDesktopWeeklyUsageCache(now: context.now) {
            return .snapshot(cacheSnapshot)
        }

        // Tier 2: Read-only usage ledger (~/.grokbot-usage/latest.json) if available
        if let data = try? Data(contentsOf: usageLedgerURL),
           let dto = try? JSONDecoder().decode(GrokBotUsageLedgerDTO.self, from: data),
           let snapshot = Self.mapUsageLedger(dto, now: context.now) {
            return .snapshot(snapshot)
        }

        // Tier 3: Read-only grokbot CLI status probe if installed
        if let cliPath = await pathResolver.resolve(binaryName: "grokbot", customOverridePath: context.customBinaryPath) {
            let env = await pathResolver.hydratedEnvironment(base: context.environment)
            if let result = try? await runner.run(
                executablePath: cliPath,
                arguments: ["status", "--json"],
                environment: env,
                stdinData: nil,
                timeoutSeconds: 8.0
            ), !result.timedOut, result.exitCode == 0,
               let data = result.stdout.data(using: .utf8),
               let dto = try? JSONDecoder().decode(GrokBotUsageLedgerDTO.self, from: data),
               let snapshot = Self.mapUsageLedger(dto, now: context.now) {
                return .snapshot(snapshot)
            }
        }

        // Tier 4: Strictly read-only desktop-status.json check (NEVER crack encrypted sand-secrets.json)
        if let data = try? Data(contentsOf: desktopStatusURL),
           let status = try? JSONDecoder().decode(GrokBotDesktopStatusDTO.self, from: data) {
            let versionLabel = status.appVersion.map { "v\($0)" } ?? ""
            if status.signedIn == true {
                return .authRequired(
                    hint: "Grok Bot \(versionLabel) 已登录，但尚未生成 weekly-usage.cache（在 Grok Bot 内打开用量页或发起一次对话即可刷新）"
                )
            } else {
                return .authRequired(hint: "检测到 Grok Bot 桌面端，请先完成登录")
            }
        }

        return .hostOffline(reason: "未检测到 Grok Bot 客户端或 CLI")
    }

    public func diagnose(context: ProviderExecutionContext) async -> ProviderDoctorReport {
        let lang = context.language
        var checks: [DoctorCheckItem] = []

        if FileManager.default.isReadableFile(atPath: desktopStatusURL.path),
           let data = try? Data(contentsOf: desktopStatusURL),
           let status = try? JSONDecoder().decode(GrokBotDesktopStatusDTO.self, from: data) {
            let stateText = status.signedIn == true
                ? L10n.t("已登录", "Signed in", lang: lang)
                : L10n.t("未登录", "Signed out", lang: lang)
            let ver = status.appVersion ?? "unknown"
            checks.append(DoctorCheckItem(
                title: L10n.t("Grok Bot 桌面端状态", "Grok Bot Desktop Status", lang: lang),
                detail: L10n.t("v\(ver) · \(stateText)（严格只读，不解密 sand-secrets.json）", "v\(ver) · \(stateText) (read-only; sand-secrets.json untouched)", lang: lang),
                status: status.signedIn == true ? .ok : .warning
            ))
        } else {
            checks.append(DoctorCheckItem(
                title: L10n.t("Grok Bot 桌面端状态", "Grok Bot Desktop Status", lang: lang),
                detail: L10n.t("未找到 \(desktopStatusURL.path)", "Not found: \(desktopStatusURL.path)", lang: lang),
                status: .warning
            ))
        }

        if let snap = readDesktopWeeklyUsageCache(now: context.now), let meter = snap.meters.first {
            let pct = QuotaEvaluators.formatRemainingPercent(meter.remainingPercent)
            checks.append(DoctorCheckItem(
                title: L10n.t("桌面端每周配额缓存 (weekly-usage.cache)", "Desktop Weekly Usage Cache", lang: lang),
                detail: L10n.t("已就绪 · \(snap.planLabel ?? "Grok Bot")（剩余 \(pct)）", "Ready · \(snap.planLabel ?? "Grok Bot") (\(pct) left)", lang: lang),
                status: .ok
            ))
        } else {
            checks.append(DoctorCheckItem(
                title: L10n.t("桌面端每周配额缓存 (weekly-usage.cache)", "Desktop Weekly Usage Cache", lang: lang),
                detail: L10n.t("暂未找到缓存文件", "Cache file not found yet", lang: lang),
                status: .warning
            ))
        }

        if let cliPath = await pathResolver.resolve(binaryName: "grokbot", customOverridePath: context.customBinaryPath) {
            checks.append(DoctorCheckItem(title: L10n.t("grokbot CLI（备选）", "grokbot CLI (Optional)", lang: lang), detail: cliPath, status: .ok))
        } else {
            checks.append(DoctorCheckItem(
                title: L10n.t("grokbot CLI（备选）", "grokbot CLI (Optional)", lang: lang),
                detail: L10n.t("未安装（使用桌面端只读缓存无需 CLI）", "Not installed (not needed when desktop cache is active)", lang: lang),
                status: .warning
            ))
        }

        return ProviderDoctorReport(provider: .grokBot, checks: checks)
    }

    private func readDesktopWeeklyUsageCache(now: Date) -> ProviderSnapshot? {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(
            at: persistenceDirURL,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }

        let weeklyFiles = files
            .filter { url in
                guard url.pathExtension.lowercased() == "blob" else { return false }
                let stem = url.deletingPathExtension().lastPathComponent
                guard let decoded = Base32FilenameDecoder.decodeUTF8(stem) else { return false }
                return decoded.hasSuffix(".weekly-usage.cache")
            }
            .sorted { lhs, rhs in
                let lDate = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let rDate = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return lDate > rDate
            }

        for file in weeklyFiles {
            guard let data = try? Data(contentsOf: file),
                  let dto = try? JSONDecoder().decode(GrokBotWeeklyUsageCacheDTO.self, from: data),
                  let snapshot = Self.mapWeeklyUsageCache(dto, now: now) else {
                continue
            }
            return snapshot
        }
        return nil
    }

    static func mapWeeklyUsageCache(_ dto: GrokBotWeeklyUsageCacheDTO, now: Date) -> ProviderSnapshot? {
        guard dto.value?.kind == "present",
              let reading = dto.value?.reading,
              let usage = reading.usage,
              let percentUsed = usage.percentUsed else {
            return nil
        }

        let remaining = min(100.0, max(0.0, 100.0 - percentUsed))
        let resetDate = usage.nextResetMs.map { Date(timeIntervalSince1970: $0 / 1000.0) }
        let capturedAt = reading.readAtMs.map { Date(timeIntervalSince1970: $0 / 1000.0) } ?? now

        let meter = QuotaMeter(
            id: "grokbot.weekly",
            title: "每周共享额度池",
            remainingPercent: remaining,
            resetsAt: resetDate,
            windowDuration: 7 * 86400,
            isPrimary: true
        )

        var auxCredit: AuxiliaryCreditInfo?
        if let cents = usage.prepaidBalanceCents, cents > 0 {
            let dollars = Double(cents) / 100.0
            auxCredit = AuxiliaryCreditInfo(
                label: "附加额度 (Credits)",
                formattedBalance: String(format: "$%.2f 可用", dollars),
                isOnDemandEnabled: usage.onDemand?.enabled
            )
        } else if let onDemandEnabled = usage.onDemand?.enabled {
            auxCredit = AuxiliaryCreditInfo(
                label: "附加额度 (Credits)",
                formattedBalance: "$0.00",
                isOnDemandEnabled: onDemandEnabled
            )
        }

        let plan = usage.unifiedPlanName ?? usage.grokPlanLabel ?? "Grok Bot"

        return ProviderSnapshot(
            provider: .grokBot,
            freshness: .live,
            planLabel: plan,
            meters: [meter],
            auxiliaryCredit: auxCredit,
            capturedAt: capturedAt
        )
    }

    static func mapUsageLedger(_ dto: GrokBotUsageLedgerDTO, now: Date) -> ProviderSnapshot? {
        guard let weekly = dto.weekly else { return nil }
        let remaining: Double
        if let rem = weekly.remainingPercent {
            remaining = rem
        } else if let used = weekly.usedPercent {
            remaining = 100.0 - used
        } else {
            return nil
        }

        let isoFormatter = ISO8601DateFormatter()
        let resetDate = weekly.resetsAt.flatMap { isoFormatter.date(from: $0) }

        let meter = QuotaMeter(
            id: "grokbot.weekly",
            title: "每周共享额度池",
            remainingPercent: remaining,
            resetsAt: resetDate,
            windowDuration: 7 * 86400,
            isPrimary: true
        )

        var auxCredit: AuxiliaryCreditInfo?
        if let credits = dto.credits, let balance = credits.balanceUSD {
            auxCredit = AuxiliaryCreditInfo(
                label: "附加额度 (Credits)",
                formattedBalance: String(format: "$%.2f 可用", balance),
                isOnDemandEnabled: credits.onDemandEnabled
            )
        }

        return ProviderSnapshot(
            provider: .grokBot,
            freshness: .live,
            planLabel: dto.plan ?? "Grok Bot",
            meters: [meter],
            auxiliaryCredit: auxCredit,
            capturedAt: now
        )
    }
}
