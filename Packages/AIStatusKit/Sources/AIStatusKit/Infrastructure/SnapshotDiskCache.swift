import Foundation

public protocol SnapshotCacheStoring: Sendable {
    func load() async -> [ProviderID: ProviderSnapshot]
    func save(_ snapshots: [ProviderID: ProviderSnapshot]) async
}

private struct PersistedSnapshotEnvelope: Codable, Sendable {
    let schemaVersion: Int
    let savedAt: Date
    let snapshots: [String: ProviderSnapshot]
}

public actor SnapshotDiskCache: SnapshotCacheStoring {
    private let fileURL: URL

    public init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
            self.fileURL = appSupport
                .appendingPathComponent("AIStatus", isDirectory: true)
                .appendingPathComponent("snapshots.json")
        }
    }

    public func load() -> [ProviderID: ProviderSnapshot] {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return [:]
        }
        do {
            let data = try Data(contentsOf: fileURL)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let envelope = try decoder.decode(PersistedSnapshotEnvelope.self, from: data)

            guard envelope.schemaVersion == AppConstants.snapshotCacheSchemaVersion else {
                AppLogger.infra.warning("Snapshot cache schema mismatch (\(envelope.schemaVersion)), resetting cache.")
                try? FileManager.default.removeItem(at: fileURL)
                return [:]
            }

            var result: [ProviderID: ProviderSnapshot] = [:]
            for (key, snapshot) in envelope.snapshots {
                if let pid = ProviderID(rawValue: key) {
                    result[pid] = snapshot
                }
            }
            return result
        } catch {
            AppLogger.infra.warning("Failed to decode snapshot cache, discarding old file: \(error.localizedDescription, privacy: .public)")
            try? FileManager.default.removeItem(at: fileURL)
            return [:]
        }
    }

    public func save(_ snapshots: [ProviderID: ProviderSnapshot]) {
        do {
            let dir = fileURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

            let rawMap = Dictionary(uniqueKeysWithValues: snapshots.map { ($0.key.rawValue, $0.value) })
            let envelope = PersistedSnapshotEnvelope(
                schemaVersion: AppConstants.snapshotCacheSchemaVersion,
                savedAt: Date(),
                snapshots: rawMap
            )

            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(envelope)
            try data.write(to: fileURL, options: [.atomic])

            // Enforce POSIX 0600 permissions per AGENTS.md & doc/02
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        } catch {
            AppLogger.infra.error("Failed to save snapshot cache: \(error.localizedDescription, privacy: .public)")
        }
    }
}
