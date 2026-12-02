import Foundation

public struct AntigravityProvider: QuotaProvider {
    public let id: ProviderID = .antigravity
    public let requiresNetwork: Bool = false

    private let httpClient: any HTTPRequesting
    private let processInspector: any LocalProcessInspecting

    public init(
        httpClient: any HTTPRequesting,
        processInspector: any LocalProcessInspecting
    ) {
        self.httpClient = httpClient
        self.processInspector = processInspector
    }

    public func fetchSnapshot(context: ProviderExecutionContext) async -> ProviderFetchResult {
        var candidates = await processInspector.findAntigravityServers()

        // Also support ANTIGRAVITY_LS_ADDRESS env var if present
        if let envAddr = context.environment["ANTIGRAVITY_LS_ADDRESS"],
           let portStr = envAddr.split(separator: ":").last,
           let port = Int(portStr) {
            let envCsrf = context.environment["ANTIGRAVITY_CSRF_TOKEN"]
            let envCandidate = LocalServerCandidate(
                pid: 0,
                ports: [port],
                csrfToken: envCsrf,
                commandPath: "ANTIGRAVITY_LS_ADDRESS"
            )
            candidates.insert(envCandidate, at: 0)
        }

        guard !candidates.isEmpty else {
            return .hostOffline(reason: "Antigravity 未运行")
        }

        var sawUnauthorized = false

        for candidate in candidates {
            let csrf = context.overrideSecret
                ?? candidate.csrfToken
                ?? context.environment["ANTIGRAVITY_CSRF_TOKEN"]

            for port in candidate.ports {
                for scheme in ["http", "https"] {
                    let probe = await queryQuotaSummary(
                        scheme: scheme,
                        port: port,
                        csrfToken: csrf,
                        now: context.now
                    )
                    switch probe {
                    case .success(let snapshot):
                        return .snapshot(snapshot)
                    case .unauthorized:
                        sawUnauthorized = true
                    case .tryNext:
                        continue
                    }
                }
            }
        }

        if sawUnauthorized {
            return .authRequired(hint: "已检测到 Antigravity 本地服务，但需要 CSRF Token（请在设置中填入或通过支持参数启动）")
        }
        return .hostOffline(reason: "Antigravity 本地服务暂未就绪")
    }

    private enum LocalProbeOutcome {
        case success(ProviderSnapshot)
        case unauthorized
        case tryNext
    }

    private func queryQuotaSummary(
        scheme: String,
        port: Int,
        csrfToken: String?,
        now: Date
    ) async -> LocalProbeOutcome {
        guard let url = URL(string: "\(scheme)://127.0.0.1:\(port)/exa.language_server_pb.LanguageServerService/RetrieveUserQuotaSummary") else {
            return .tryNext
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 3
        request.httpBody = Data("{}".utf8)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("1", forHTTPHeaderField: "Connect-Protocol-Version")
        if let csrfToken, !csrfToken.isEmpty {
            request.setValue(csrfToken, forHTTPHeaderField: "x-antigravity-csrf-token")
            request.setValue(csrfToken, forHTTPHeaderField: "X-Codeium-Csrf-Token")
        }

        do {
            let response = try await httpClient.send(request, allowLoopbackSelfSignedTLS: scheme == "https")
            if response.statusCode == 401 || response.statusCode == 403 {
                return .unauthorized
            }
            guard (200...299).contains(response.statusCode) else {
                return .tryNext
            }
            let dto = try JSONDecoder().decode(AntigravityQuotaSummaryEnvelopeDTO.self, from: response.body)
            let snapshot = Self.mapQuotaSummary(dto, now: now)
            return snapshot.meters.isEmpty ? .tryNext : .success(snapshot)
        } catch {
            return .tryNext
        }
    }

    public func diagnose(context: ProviderExecutionContext) async -> ProviderDoctorReport {
        let lang = context.language
        var checks: [DoctorCheckItem] = []
        let servers = await processInspector.findAntigravityServers()

        if let first = servers.first {
            let portList = first.ports.map(String.init).joined(separator: ", ")
            checks.append(DoctorCheckItem(
                title: L10n.t("本地 Language Server 进程", "Local Language Server", lang: lang),
                detail: L10n.t("检测到 PID \(first.pid)（监听端口: \(portList)）", "Detected PID \(first.pid) (ports: \(portList))", lang: lang),
                status: .ok
            ))
            let hasCsrf = (context.overrideSecret != nil)
                || (first.csrfToken != nil)
                || (context.environment["ANTIGRAVITY_CSRF_TOKEN"] != nil)
            checks.append(DoctorCheckItem(
                title: L10n.t("CSRF 鉴权令牌", "CSRF Token", lang: lang),
                detail: hasCsrf
                    ? L10n.t("已获取 CSRF Token", "CSRF token available", lang: lang)
                    : L10n.t("未在启动参数或环境中找到 CSRF Token，可在下方手动覆盖", "No CSRF token found; configure override below", lang: lang),
                status: hasCsrf ? .ok : .warning
            ))
        } else {
            checks.append(DoctorCheckItem(
                title: L10n.t("本地 Language Server 进程", "Local Language Server", lang: lang),
                detail: L10n.t("当前未检测到运行中的 Antigravity 服务（打开 IDE / App 后自动恢复）", "Antigravity is not running (auto-connects when launched)", lang: lang),
                status: .warning
            ))
        }

        let probe = await fetchSnapshot(context: context)
        switch probe {
        case .snapshot(let snap):
            checks.append(DoctorCheckItem(
                title: L10n.t("Connect-RPC 配额接口", "Connect-RPC Quota Endpoint", lang: lang),
                detail: L10n.t("成功拉取 \(snap.meters.count) 个模型配额池", "Fetched \(snap.meters.count) model quota pool(s)", lang: lang),
                status: .ok
            ))
        case .hostOffline(let reason):
            checks.append(DoctorCheckItem(title: L10n.t("Connect-RPC 配额接口", "Connect-RPC Quota Endpoint", lang: lang), detail: reason, status: .warning))
        case .authRequired(let hint):
            checks.append(DoctorCheckItem(title: L10n.t("Connect-RPC 配额接口", "Connect-RPC Quota Endpoint", lang: lang), detail: hint, status: .failed))
        case .failure(let msg):
            checks.append(DoctorCheckItem(title: L10n.t("Connect-RPC 配额接口", "Connect-RPC Quota Endpoint", lang: lang), detail: msg, status: .failed))
        }

        return ProviderDoctorReport(provider: .antigravity, checks: checks)
    }

    static func mapQuotaSummary(_ dto: AntigravityQuotaSummaryEnvelopeDTO, now: Date) -> ProviderSnapshot {
        let isoFormatter = ISO8601DateFormatter()
        isoFormatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let fallbackFormatter = ISO8601DateFormatter()

        var rawMeters: [QuotaMeter] = []

        for group in dto.resolvedGroups {
            let groupTitle = Self.friendlyGroupName(group)
            for bucket in group.buckets ?? [] {
                guard let fraction = bucket.remainingFraction else { continue }
                let bucketId = bucket.bucketId ?? UUID().uuidString
                let windowLabel: String
                let duration: TimeInterval?
                switch bucket.window?.lowercased() {
                case "5h":
                    windowLabel = "5h"
                    duration = 5 * 3600
                case "weekly":
                    windowLabel = "每周"
                    duration = 7 * 86400
                default:
                    windowLabel = bucket.window ?? ""
                    duration = nil
                }

                let title = windowLabel.isEmpty ? groupTitle : "\(groupTitle) (\(windowLabel))"
                let resetDate: Date? = bucket.resetTime.flatMap {
                    isoFormatter.date(from: $0) ?? fallbackFormatter.date(from: $0)
                }

                rawMeters.append(
                    QuotaMeter(
                        id: "agy.\(bucketId)",
                        title: title,
                        remainingPercent: fraction * 100.0,
                        resetsAt: resetDate,
                        windowDuration: duration,
                        isPrimary: true
                    )
                )
            }
        }

        // Sort ascending by remainingPercent so tightest pools appear first; top 2 marked primary
        let sorted = rawMeters.sorted { lhs, rhs in
            if abs(lhs.remainingPercent - rhs.remainingPercent) >= 0.5 {
                return lhs.remainingPercent < rhs.remainingPercent
            }
            return lhs.id < rhs.id
        }

        let finalized = sorted.enumerated().map { index, meter in
            QuotaMeter(
                id: meter.id,
                title: meter.title,
                remainingPercent: meter.remainingPercent,
                resetsAt: meter.resetsAt,
                windowDuration: meter.windowDuration,
                isPrimary: index < 2
            )
        }

        return ProviderSnapshot(
            provider: .antigravity,
            freshness: .live,
            planLabel: "本地实时",
            meters: finalized,
            capturedAt: now
        )
    }

    private static func friendlyGroupName(_ group: AntigravityQuotaSummaryEnvelopeDTO.GroupDTO) -> String {
        let desc = (group.description ?? "").lowercased()
        if let name = group.displayName, !name.isEmpty, name != "<REDACTED>" {
            return name
        }
        if desc.contains("claude") {
            return "Claude 模型池"
        }
        if desc.contains("gemini") {
            return "Gemini 模型池"
        }
        return "模型配额池"
    }
}
