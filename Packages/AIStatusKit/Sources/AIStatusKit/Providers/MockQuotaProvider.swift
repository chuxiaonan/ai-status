import Foundation

public struct MockQuotaProvider: QuotaProvider {
    public let id: ProviderID
    public let result: ProviderFetchResult
    public let report: ProviderDoctorReport

    public init(
        id: ProviderID,
        result: ProviderFetchResult,
        report: ProviderDoctorReport? = nil
    ) {
        self.id = id
        self.result = result
        self.report = report ?? ProviderDoctorReport(
            provider: id,
            checks: [
                DoctorCheckItem(title: "Mock 模式", detail: "已启用示例快照", status: .ok)
            ]
        )
    }

    public func fetchSnapshot(context: ProviderExecutionContext) async -> ProviderFetchResult {
        result
    }

    public func diagnose(context: ProviderExecutionContext) async -> ProviderDoctorReport {
        report
    }

    public static func sampleProviders(now: Date = Date()) -> [any QuotaProvider] {
        [
            MockQuotaProvider(
                id: .codex,
                result: .snapshot(
                    ProviderSnapshot(
                        provider: .codex,
                        freshness: .live,
                        planLabel: "ChatGPT Pro",
                        meters: [
                            QuotaMeter(
                                id: "codex.5h",
                                title: "5 小时窗口 (5h)",
                                remainingPercent: 68,
                                resetsAt: now.addingTimeInterval(2 * 3600 + 14 * 60),
                                windowDuration: 5 * 3600,
                                isPrimary: true
                            ),
                            QuotaMeter(
                                id: "codex.weekly",
                                title: "每周配额 (Weekly)",
                                remainingPercent: 24,
                                resetsAt: now.addingTimeInterval(3 * 86400 + 6 * 3600),
                                windowDuration: 7 * 86400,
                                isPrimary: true
                            )
                        ],
                        capturedAt: now
                    )
                )
            ),
            MockQuotaProvider(
                id: .antigravity,
                result: .snapshot(
                    ProviderSnapshot(
                        provider: .antigravity,
                        freshness: .live,
                        planLabel: "本地连接正常",
                        meters: [
                            QuotaMeter(
                                id: "agy.3p-5h",
                                title: "Claude 模型池 (5h)",
                                remainingPercent: 18,
                                resetsAt: now.addingTimeInterval(1 * 3600 + 42 * 60),
                                windowDuration: 5 * 3600,
                                isPrimary: true
                            ),
                            QuotaMeter(
                                id: "agy.gemini-5h",
                                title: "Gemini 4 模型池 (5h)",
                                remainingPercent: 86,
                                resetsAt: now.addingTimeInterval(4 * 3600 + 5 * 60),
                                windowDuration: 5 * 3600,
                                isPrimary: true
                            ),
                            QuotaMeter(
                                id: "agy.gemini-weekly",
                                title: "Gemini 4 每周池",
                                remainingPercent: 94,
                                resetsAt: now.addingTimeInterval(6 * 86400),
                                windowDuration: 7 * 86400,
                                isPrimary: false
                            )
                        ],
                        capturedAt: now
                    )
                )
            ),
            MockQuotaProvider(
                id: .grokBot,
                result: .snapshot(
                    ProviderSnapshot(
                        provider: .grokBot,
                        freshness: .live,
                        planLabel: "Pro / Team",
                        meters: [
                            QuotaMeter(
                                id: "grokbot.weekly",
                                title: "每周共享额度池",
                                remainingPercent: 82,
                                resetsAt: now.addingTimeInterval(5 * 86400 + 6 * 3600),
                                windowDuration: 7 * 86400,
                                isPrimary: true
                            )
                        ],
                        auxiliaryCredit: AuxiliaryCreditInfo(
                            label: "附加额度 (Credits)",
                            formattedBalance: "$18.50 可用",
                            isOnDemandEnabled: true
                        ),
                        capturedAt: now
                    )
                )
            )
        ]
    }
}
