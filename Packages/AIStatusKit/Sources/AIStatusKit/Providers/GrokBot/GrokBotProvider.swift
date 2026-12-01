import Foundation

public struct GrokBotProvider: QuotaProvider {
    public let id: ProviderID = .grokBot

    private let pathResolver: any BinaryPathResolving
    private let runner: any SubprocessRunning
    private let desktopStatusURLOverride: URL?
    private let usageLedgerURLOverride: URL?

    public init(
        pathResolver: any BinaryPathResolving,
        runner: any SubprocessRunning,
        desktopStatusURLOverride: URL? = nil,
        usageLedgerURLOverride: URL? = nil
    ) {
        self.pathResolver = pathResolver
        self.runner = runner
        self.desktopStatusURLOverride = desktopStatusURLOverride
        self.usageLedgerURLOverride = usageLedgerURLOverride
    }

    private var desktopStatusURL: URL {
        desktopStatusURLOverride ?? URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/Application Support/Grok Bot/desktop-status.json")
    }

    private var usageLedgerURL: URL {
        usageLedgerURLOverride ?? URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent(".grokbot-usage/latest.json")
    }

    public func fetchSnapshot(context: ProviderExecutionContext) async -> ProviderFetchResult {
        // Tier 1: Read-only usage ledger (~/.grokbot-usage/latest.json) if available
        if let data = try? Data(contentsOf: usageLedgerURL),
           let dto = try? JSONDecoder().decode(GrokBotUsageLedgerDTO.self, from: data),
           let snapshot = Self.mapUsageLedger(dto, now: context.now) {
            return .snapshot(snapshot)
        }

        // Tier 2: Read-only grokbot CLI status probe if installed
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

        // Tier 3: Strictly read-only desktop-status.json check (NEVER crack encrypted sand-secrets.json)
        if let data = try? Data(contentsOf: desktopStatusURL),
           let status = try? JSONDecoder().decode(GrokBotDesktopStatusDTO.self, from: data) {
            let versionLabel = status.appVersion.map { "v\($0)" } ?? ""
            if status.signedIn == true {
                return .authRequired(
                    hint: "Grok Bot \(versionLabel) 已登录运行，但桌面端凭证已加密；请安装 grokbot CLI / grokbot-usage-cli 或在设置中配置只读凭证"
                )
            } else {
                return .authRequired(hint: "检测到 Grok Bot 桌面端，请先完成登录")
            }
        }

        return .hostOffline(reason: "未检测到 Grok Bot 客户端或 CLI")
    }

    public func diagnose(context: ProviderExecutionContext) async -> ProviderDoctorReport {
        var checks: [DoctorCheckItem] = []

        if FileManager.default.isReadableFile(atPath: desktopStatusURL.path),
           let data = try? Data(contentsOf: desktopStatusURL),
           let status = try? JSONDecoder().decode(GrokBotDesktopStatusDTO.self, from: data) {
            let stateText = status.signedIn == true ? "已登录" : "未登录"
            let ver = status.appVersion ?? "unknown"
            checks.append(DoctorCheckItem(
                title: "Grok Bot 桌面端状态",
                detail: "v\(ver) · \(stateText)（严格只读，不解密 sand-secrets.json）",
                status: status.signedIn == true ? .ok : .warning
            ))
        } else {
            checks.append(DoctorCheckItem(
                title: "Grok Bot 桌面端状态",
                detail: "未找到 \(desktopStatusURL.path)",
                status: .warning
            ))
        }

        if FileManager.default.isReadableFile(atPath: usageLedgerURL.path) {
            checks.append(DoctorCheckItem(
                title: "本地用量账本 (~/.grokbot-usage/latest.json)",
                detail: "已就绪",
                status: .ok
            ))
        } else {
            checks.append(DoctorCheckItem(
                title: "本地用量账本 (~/.grokbot-usage/latest.json)",
                detail: "未找到（可安装 grokbot-usage-cli 自动生成）",
                status: .warning
            ))
        }

        if let cliPath = await pathResolver.resolve(binaryName: "grokbot", customOverridePath: context.customBinaryPath) {
            checks.append(DoctorCheckItem(title: "grokbot CLI", detail: cliPath, status: .ok))
        } else {
            checks.append(DoctorCheckItem(title: "grokbot CLI", detail: "未在 PATH 中找到", status: .warning))
        }

        return ProviderDoctorReport(provider: .grokBot, checks: checks)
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
