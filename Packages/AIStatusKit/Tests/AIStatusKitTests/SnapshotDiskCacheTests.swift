import Foundation
import Testing
@testable import AIStatusKit

@Suite("SnapshotDiskCache")
struct SnapshotDiskCacheTests {
    @Test("Persists and reloads snapshots with 0600 permissions")
    func saveAndLoad() async throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let fileURL = tmpDir.appendingPathComponent("snapshots.json")
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let cache = SnapshotDiskCache(fileURL: fileURL)
        let snap = ProviderSnapshot(
            provider: .codex,
            freshness: .live,
            planLabel: "ChatGPT Pro",
            meters: [QuotaMeter(id: "codex.weekly", title: "每周配额", remainingPercent: 75)]
        )
        await cache.save([.codex: snap])

        let loaded = await cache.load()
        #expect(loaded[.codex]?.meters.first?.remainingPercent == 75)

        let attrs = try FileManager.default.attributesOfItem(atPath: fileURL.path)
        let perms = attrs[.posixPermissions] as? Int
        #expect(perms == 0o600)
    }

    @Test("Discards incompatible schemaVersion cleanly without crashing")
    func schemaMismatchFallback() async throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        let fileURL = tmpDir.appendingPathComponent("snapshots.json")
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let badJSON = #"{"schemaVersion": 999, "savedAt": "2026-12-01T00:00:00Z", "snapshots": {}}"#
        try badJSON.write(to: fileURL, atomically: true, encoding: .utf8)

        let cache = SnapshotDiskCache(fileURL: fileURL)
        let loaded = await cache.load()
        #expect(loaded.isEmpty)
    }
}
