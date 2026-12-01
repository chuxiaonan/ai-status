import Foundation
import Testing
@testable import AIStatusKit

@Suite("NotificationRuleEngine")
struct NotificationRuleEngineTests {
    @Test("Deduplicates alerts despite 5-second server resetsAt jitter")
    func jitterSafeDeduplication() async {
        let engine = NotificationRuleEngine()
        let prefs = NotificationPreferences(notifyBelow20: true, notifyBelow5: true, notifyOnReset: true)
        let baseReset = Date(timeIntervalSince1970: 1_800_000_000)

        let snap1 = ProviderSnapshot(
            provider: .codex,
            freshness: .live,
            meters: [QuotaMeter(id: "5h", title: "5h", remainingPercent: 18, resetsAt: baseReset)]
        )
        let events1 = await engine.evaluate(snapshot: snap1, preferences: prefs)
        #expect(events1.count == 1)
        #expect(events1.first?.kind == .low20)

        // Next poll has 4-second jitter in resetsAt -> MUST NOT re-fire!
        let snap2 = ProviderSnapshot(
            provider: .codex,
            freshness: .live,
            meters: [QuotaMeter(id: "5h", title: "5h", remainingPercent: 16, resetsAt: baseReset.addingTimeInterval(4))]
        )
        let events2 = await engine.evaluate(snapshot: snap2, preferences: prefs)
        #expect(events2.isEmpty)

        // Drop below 5% -> fires critical5 once
        let snap3 = ProviderSnapshot(
            provider: .codex,
            freshness: .live,
            meters: [QuotaMeter(id: "5h", title: "5h", remainingPercent: 3, resetsAt: baseReset.addingTimeInterval(2))]
        )
        let events3 = await engine.evaluate(snapshot: snap3, preferences: prefs)
        #expect(events3.count == 1)
        #expect(events3.first?.kind == .critical5)

        // Advance to new reset cycle (+5 hours) and recover to 100% -> fires resetRecovered
        let snap4 = ProviderSnapshot(
            provider: .codex,
            freshness: .live,
            meters: [QuotaMeter(id: "5h", title: "5h", remainingPercent: 100, resetsAt: baseReset.addingTimeInterval(5 * 3600))]
        )
        let events4 = await engine.evaluate(snapshot: snap4, preferences: prefs)
        #expect(events4.count == 1)
        #expect(events4.first?.kind == .resetRecovered)
    }

    @Test("Handles nil resetsAt fallback deduplication and unlocks above 30%")
    func nilResetFallback() async {
        let engine = NotificationRuleEngine()
        let prefs = NotificationPreferences(notifyBelow20: true, notifyBelow5: true, notifyOnReset: false)

        let low = ProviderSnapshot(
            provider: .grokBot,
            freshness: .live,
            meters: [QuotaMeter(id: "pool", title: "Pool", remainingPercent: 15, resetsAt: nil)]
        )
        #expect((await engine.evaluate(snapshot: low, preferences: prefs)).count == 1)
        #expect((await engine.evaluate(snapshot: low, preferences: prefs)).isEmpty)

        // Recover above 30% unlocks latch
        let recovered = ProviderSnapshot(
            provider: .grokBot,
            freshness: .live,
            meters: [QuotaMeter(id: "pool", title: "Pool", remainingPercent: 50, resetsAt: nil)]
        )
        #expect((await engine.evaluate(snapshot: recovered, preferences: prefs)).isEmpty)
        #expect((await engine.evaluate(snapshot: low, preferences: prefs)).count == 1)
    }
}
