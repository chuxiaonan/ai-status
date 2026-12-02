import Foundation

public struct CodexProvider: QuotaProvider {
    public let id: ProviderID = .codex

    private let httpClient: any HTTPRequesting
    private let pathResolver: any BinaryPathResolving
    private let runner: any SubprocessRunning
    private let authFileURLOverride: URL?

    public init(
        httpClient: any HTTPRequesting,
        pathResolver: any BinaryPathResolving,
        runner: any SubprocessRunning,
        authFileURLOverride: URL? = nil
    ) {
        self.httpClient = httpClient
        self.pathResolver = pathResolver
        self.runner = runner
        self.authFileURLOverride = authFileURLOverride
    }

    private func resolveAuthFileURL(environment: [String: String]) -> URL {
        if let authFileURLOverride {
            return authFileURLOverride
        }
        if let codexHome = environment["CODEX_HOME"], !codexHome.isEmpty {
            return URL(fileURLWithPath: (codexHome as NSString).expandingTildeInPath)
                .appendingPathComponent("auth.json")
        }
        return URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent(".codex/auth.json")
    }

    public func fetchSnapshot(context: ProviderExecutionContext) async -> ProviderFetchResult {
        // Tier 1: Zero-subprocess read-only ~/.codex/auth.json or Keychain override -> wham/usage
        var accessToken = context.overrideSecret
        var accountId: String?

        let authURL = resolveAuthFileURL(environment: context.environment)
        if accessToken == nil, let data = try? Data(contentsOf: authURL),
           let auth = try? JSONDecoder().decode(CodexAuthFileDTO.self, from: data) {
            accessToken = auth.tokens?.accessToken
            accountId = auth.tokens?.accountId
        }

        if let token = accessToken, !token.isEmpty {
            let result = await fetchViaWhamUsage(token: token, accountId: accountId, now: context.now)
            if case .snapshot = result {
                return result
            }
            // If 401/expired and codex CLI exists, try CLI app-server fallback
            if let cliPath = await pathResolver.resolve(binaryName: "codex", customOverridePath: context.customBinaryPath) {
                let cliResult = await fetchViaAppServer(cliPath: cliPath, context: context)
                if case .snapshot = cliResult {
                    return cliResult
                }
            }
            return result
        }

        // Tier 2: Fallback to local codex app-server CLI if installed
        if let cliPath = await pathResolver.resolve(binaryName: "codex", customOverridePath: context.customBinaryPath) {
            return await fetchViaAppServer(cliPath: cliPath, context: context)
        }

        return .authRequired(hint: "未检测到 ~/.codex/auth.json 登录会话，请先登录 Codex 或在设置中配置凭证")
    }

    private func fetchViaWhamUsage(token: String, accountId: String?, now: Date) async -> ProviderFetchResult {
        guard let url = URL(string: "https://chatgpt.com/backend-api/wham/usage") else {
            return .failure(message: "无效的 Codex 用量端点")
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 8
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("AIStatus/1.0", forHTTPHeaderField: "User-Agent")
        if let accountId, !accountId.isEmpty {
            request.setValue(accountId, forHTTPHeaderField: "ChatGPT-Account-Id")
        }

        do {
            let response = try await httpClient.send(request, allowLoopbackSelfSignedTLS: false)
            if response.statusCode == 401 || response.statusCode == 403 {
                return .authRequired(hint: "Codex 登录会话已过期，请在客户端重新登录或更新凭证")
            }
            guard (200...299).contains(response.statusCode) else {
                return .failure(message: "Codex 接口返回 HTTP \(response.statusCode)")
            }
            let dto = try JSONDecoder().decode(CodexWhamUsageDTO.self, from: response.body)
            return .snapshot(Self.mapWhamUsage(dto, now: now))
        } catch {
            AppLogger.codex.warning("Codex wham/usage probe failed: \(error.localizedDescription, privacy: .public)")
            return .failure(message: "Codex 请求超时或网络异常")
        }
    }

    private func fetchViaAppServer(cliPath: String, context: ProviderExecutionContext) async -> ProviderFetchResult {
        let env = await pathResolver.hydratedEnvironment(base: context.environment)
        let rpcPayload = """
        {"jsonrpc":"2.0","id":1,"method":"initialize","params":{"clientInfo":{"name":"AIStatus","version":"0.1.0"}}}
        {"jsonrpc":"2.0","id":2,"method":"account/rateLimits/read","params":{}}
        """
        do {
            let result = try await runner.run(
                executablePath: cliPath,
                arguments: ["app-server"],
                environment: env,
                stdinData: Data((rpcPayload + "\n").utf8),
                timeoutSeconds: 8.0
            )
            if result.timedOut {
                return .failure(message: "codex app-server 响应超时")
            }
            // Parse line-delimited JSON-RPC looking for id == 2
            for line in result.stdout.split(separator: "\n") {
                guard let lineData = String(line).data(using: .utf8),
                      let json = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any],
                      let reqId = json["id"] as? Int, reqId == 2,
                      let rpcResult = json["result"] as? [String: Any] else {
                    continue
                }
                if let rateLimits = rpcResult["rateLimits"] as? [String: Any] {
                    let meters = Self.parseAppServerRateLimits(rateLimits, now: context.now)
                    if !meters.isEmpty {
                        return .snapshot(
                            ProviderSnapshot(
                                provider: .codex,
                                freshness: .live,
                                planLabel: "ChatGPT",
                                meters: meters,
                                capturedAt: context.now
                            )
                        )
                    }
                }
            }
            return .failure(message: "未从 codex app-server 解析到限额数据")
        } catch {
            return .failure(message: "启动 codex app-server 失败")
        }
    }

    public func diagnose(context: ProviderExecutionContext) async -> ProviderDoctorReport {
        let lang = context.language
        var checks: [DoctorCheckItem] = []

        let authURL = resolveAuthFileURL(environment: context.environment)
        if FileManager.default.isReadableFile(atPath: authURL.path) {
            if let data = try? Data(contentsOf: authURL),
               let auth = try? JSONDecoder().decode(CodexAuthFileDTO.self, from: data),
               auth.tokens?.accessToken != nil {
                let mode = auth.authMode ?? "unknown"
                checks.append(DoctorCheckItem(
                    title: L10n.t("本地登录凭证", "Local Auth Session", lang: lang),
                    detail: L10n.t("\(authURL.path) 已就绪 (auth_mode: \(mode))", "\(authURL.path) ready (auth_mode: \(mode))", lang: lang),
                    status: .ok
                ))
            } else {
                checks.append(DoctorCheckItem(
                    title: L10n.t("本地登录凭证", "Local Auth Session", lang: lang),
                    detail: L10n.t("\(authURL.path) 存在但缺少有效 access_token", "\(authURL.path) exists but lacks access_token", lang: lang),
                    status: .warning
                ))
            }
        } else {
            checks.append(DoctorCheckItem(
                title: L10n.t("本地登录凭证", "Local Auth Session", lang: lang),
                detail: L10n.t("未找到 \(authURL.path)", "Not found: \(authURL.path)", lang: lang),
                status: .warning
            ))
        }

        if let cliPath = await pathResolver.resolve(binaryName: "codex", customOverridePath: context.customBinaryPath) {
            checks.append(DoctorCheckItem(title: L10n.t("Codex CLI（备选）", "Codex CLI (Optional)", lang: lang), detail: cliPath, status: .ok))
        } else {
            checks.append(DoctorCheckItem(
                title: L10n.t("Codex CLI（备选）", "Codex CLI (Optional)", lang: lang),
                detail: L10n.t("未安装（使用 auth.json 直连模式无需 CLI）", "Not installed (not needed when auth.json direct mode is active)", lang: lang),
                status: .warning
            ))
        }

        let probeResult = await fetchSnapshot(context: context)
        switch probeResult {
        case .snapshot(let snap):
            checks.append(DoctorCheckItem(
                title: L10n.t("实时配额连通性", "Live Quota Probe", lang: lang),
                detail: L10n.t("成功获取 \(snap.meters.count) 项配额窗口", "Fetched \(snap.meters.count) quota window(s)", lang: lang),
                status: .ok
            ))
        case .authRequired(let hint):
            checks.append(DoctorCheckItem(title: L10n.t("实时配额连通性", "Live Quota Probe", lang: lang), detail: hint, status: .failed))
        case .hostOffline(let reason), .failure(let reason):
            checks.append(DoctorCheckItem(title: L10n.t("实时配额连通性", "Live Quota Probe", lang: lang), detail: reason, status: .failed))
        }

        return ProviderDoctorReport(provider: .codex, checks: checks)
    }

    static func mapWhamUsage(_ dto: CodexWhamUsageDTO, now: Date) -> ProviderSnapshot {
        var meters: [QuotaMeter] = []

        if let secondary = dto.rateLimit?.secondaryWindow, let used = secondary.usedPercent {
            let duration = secondary.limitWindowSeconds ?? (5 * 3600)
            let resetDate = secondary.resetAt.map { Date(timeIntervalSince1970: $0) }
                ?? secondary.resetAfterSeconds.map { now.addingTimeInterval($0) }
            meters.append(
                QuotaMeter(
                    id: "codex.5h",
                    title: Self.windowTitle(seconds: duration, fallback: "5 小时窗口 (5h)"),
                    remainingPercent: 100.0 - used,
                    resetsAt: resetDate,
                    windowDuration: duration,
                    isPrimary: true
                )
            )
        }

        if let primary = dto.rateLimit?.primaryWindow, let used = primary.usedPercent {
            let duration = primary.limitWindowSeconds ?? (7 * 86400)
            let resetDate = primary.resetAt.map { Date(timeIntervalSince1970: $0) }
                ?? primary.resetAfterSeconds.map { now.addingTimeInterval($0) }
            meters.append(
                QuotaMeter(
                    id: "codex.weekly",
                    title: Self.windowTitle(seconds: duration, fallback: "每周配额 (Weekly)"),
                    remainingPercent: 100.0 - used,
                    resetsAt: resetDate,
                    windowDuration: duration,
                    isPrimary: true
                )
            )
        }

        var auxCredit: AuxiliaryCreditInfo?
        if let credits = dto.credits, credits.hasCredits == true {
            if credits.unlimited == true {
                auxCredit = AuxiliaryCreditInfo(label: "附加额度", formattedBalance: "Unlimited")
            } else if let balanceStr = credits.balance, let val = Double(balanceStr), val > 0 {
                let formatted = String(format: "%.1f credits", val)
                auxCredit = AuxiliaryCreditInfo(label: "附加额度", formattedBalance: formatted)
            }
        }

        let planText: String? = dto.planType.map { "ChatGPT \($0.capitalized)" }

        return ProviderSnapshot(
            provider: .codex,
            freshness: .live,
            planLabel: planText,
            meters: meters,
            auxiliaryCredit: auxCredit,
            capturedAt: now
        )
    }

    private static func windowTitle(seconds: Double, fallback: String) -> String {
        if seconds <= 6 * 3600 {
            let hours = Int(round(seconds / 3600))
            return "\(hours) 小时窗口 (\(hours)h)"
        } else if seconds >= 6 * 86400 {
            return "每周配额 (Weekly)"
        }
        return fallback
    }

    private static func parseAppServerRateLimits(_ dict: [String: Any], now: Date) -> [QuotaMeter] {
        var meters: [QuotaMeter] = []
        for (key, title, defaultDuration) in [
            ("secondary", "5 小时窗口 (5h)", 5.0 * 3600.0),
            ("primary", "每周配额 (Weekly)", 7.0 * 86400.0)
        ] {
            if let bucket = dict[key] as? [String: Any],
               let used = bucket["usedPercent"] as? Double ?? (bucket["used_percent"] as? Double) {
                let resetTs = bucket["resetsAt"] as? Double ?? (bucket["resets_at"] as? Double)
                let resetDate = resetTs.map { Date(timeIntervalSince1970: $0) }
                meters.append(
                    QuotaMeter(
                        id: "codex.\(key)",
                        title: title,
                        remainingPercent: 100.0 - used,
                        resetsAt: resetDate,
                        windowDuration: defaultDuration,
                        isPrimary: true
                    )
                )
            }
        }
        return meters
    }
}
