import Foundation
import Testing
@testable import AIStatusKit

@Suite("Evaluators & Rounding")
struct EvaluatorsTests {
    @Test("Urgency continuous intervals have no float gaps")
    func urgencyIntervals() {
        #expect(UrgencyLevel.evaluate(remainingPercent: 0.0) == .exhausted)
        #expect(UrgencyLevel.evaluate(remainingPercent: -5.0) == .exhausted)
        #expect(UrgencyLevel.evaluate(remainingPercent: 0.4) == .critical)
        #expect(UrgencyLevel.evaluate(remainingPercent: 10.0) == .critical)
        #expect(UrgencyLevel.evaluate(remainingPercent: 10.4) == .caution)
        #expect(UrgencyLevel.evaluate(remainingPercent: 30.0) == .caution)
        #expect(UrgencyLevel.evaluate(remainingPercent: 30.1) == .normal)
        #expect(UrgencyLevel.evaluate(remainingPercent: 100.0) == .normal)
    }

    @Test("Remaining percent rounding avoids over-reporting and false zero")
    func percentRounding() {
        #expect(QuotaEvaluators.formatRemainingPercent(0.0) == "0%")
        #expect(QuotaEvaluators.formatRemainingPercent(0.4) == "<1%")
        #expect(QuotaEvaluators.formatRemainingPercent(0.4, compact: true) == "1%")
        #expect(QuotaEvaluators.formatRemainingPercent(29.9) == "29%")
        #expect(QuotaEvaluators.formatRemainingPercent(100.0) == "100%")
    }

    @Test("Bottleneck tie-breaker prefers later reset time and skips expired cached offline meters")
    func bottleneckElection() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let codexSnap = ProviderSnapshot(
            provider: .codex,
            freshness: .live,
            meters: [
                QuotaMeter(id: "c.5h", title: "5h", remainingPercent: 20.2, resetsAt: now.addingTimeInterval(3600)),
                QuotaMeter(id: "c.weekly", title: "Weekly", remainingPercent: 20.5, resetsAt: now.addingTimeInterval(86400 * 3))
            ],
            capturedAt: now
        )
        let expiredOfflineAgy = ProviderSnapshot(
            provider: .antigravity,
            freshness: .cachedOffline(reason: "IDE 未运行"),
            meters: [
                QuotaMeter(id: "a.5h", title: "5h", remainingPercent: 5.0, resetsAt: now.addingTimeInterval(-60))
            ],
            capturedAt: now.addingTimeInterval(-3600)
        )

        let selected = QuotaEvaluators.selectBottleneck(
            snapshots: [.codex: codexSnap, .antigravity: expiredOfflineAgy],
            enabledOrder: [.codex, .antigravity, .grokBot],
            now: now
        )
        #expect(selected?.provider == .codex)
        #expect(selected?.meter.id == "c.weekly")
    }

    @Test("Burn pace flags fast burn when consumption significantly outpaces elapsed time")
    func burnPace() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        // 7-day window, 6 days left -> elapsed ~14.3%, remaining 25% -> used 75% (diff ~60.7% >= 25%)
        let fastMeter = QuotaMeter(
            id: "w",
            title: "Weekly",
            remainingPercent: 25,
            resetsAt: now.addingTimeInterval(6 * 86400),
            windowDuration: 7 * 86400
        )
        #expect(QuotaEvaluators.evaluatePace(meter: fastMeter, now: now) == .fastBurn)

        // 7-day window, 1 day left -> elapsed ~85.7%, remaining 25% -> used 75% (healthy)
        let healthyMeter = QuotaMeter(
            id: "w2",
            title: "Weekly",
            remainingPercent: 25,
            resetsAt: now.addingTimeInterval(1 * 86400),
            windowDuration: 7 * 86400
        )
        #expect(QuotaEvaluators.evaluatePace(meter: healthyMeter, now: now) == .healthy)
    }

    @Test("AppLanguage resolves system preference to zhHans or en and formats bilingual countdowns")
    func bilingualResolution() {
        #expect(AppLanguage.system.resolved(preferredLanguages: ["zh-Hans-CN", "en-US"]) == .zhHans)
        #expect(AppLanguage.system.resolved(preferredLanguages: ["en-US"]) == .en)
        #expect(AppLanguage.zhHans.resolved(preferredLanguages: ["en-US"]) == .zhHans)
        #expect(AppLanguage.en.resolved(preferredLanguages: ["zh-Hans-CN"]) == .en)

        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let future = now.addingTimeInterval(2 * 3600 + 15 * 60)
        #expect(QuotaEvaluators.formatResetCountdown(resetsAt: future, now: now, lang: .zhHans) == "2h 15m 后重置")
        #expect(QuotaEvaluators.formatResetCountdown(resetsAt: future, now: now, lang: .en) == "Resets in 2h 15m")
    }
}
