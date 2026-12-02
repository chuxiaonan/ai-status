import Foundation
import Testing
@testable import AIStatusKit

private struct StubHTTPClient: HTTPRequesting {
    let handler: @Sendable (URLRequest) async throws -> HTTPResponseData
    func send(_ request: URLRequest, allowLoopbackSelfSignedTLS: Bool) async throws -> HTTPResponseData {
        try await handler(request)
    }
}

private struct StubPathResolver: BinaryPathResolving {
    let resolved: [String: String]
    func resolve(binaryName: String, customOverridePath: String?) async -> String? {
        resolved[binaryName]
    }
    func hydratedEnvironment(base: [String: String]) async -> [String: String] { base }
}

private struct StubSubprocessRunner: SubprocessRunning {
    let output: SubprocessResult
    func run(executablePath: String, arguments: [String], environment: [String: String]?, stdinData: Data?, timeoutSeconds: TimeInterval) async throws -> SubprocessResult {
        output
    }
}

private struct StubProcessInspector: LocalProcessInspecting {
    let candidates: [LocalServerCandidate]
    func findAntigravityServers() async -> [LocalServerCandidate] { candidates }
}

@Suite("Providers Unit Tests (Codex, Antigravity, GrokBot)")
struct ProvidersTests {
    private func loadFixture(_ name: String) throws -> Data {
        let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
        return try Data(contentsOf: url)
    }

    // MARK: - Codex (3+ cases)
    @Test("Codex: parses real wham/usage fixture into normalized remaining percentages")
    func codexNormalResponse() async throws {
        let fixtureData = try loadFixture("codex_wham_usage")
        let provider = CodexProvider(
            httpClient: StubHTTPClient { _ in HTTPResponseData(statusCode: 200, body: fixtureData) },
            pathResolver: StubPathResolver(resolved: [:]),
            runner: StubSubprocessRunner(output: SubprocessResult(exitCode: 1, stdout: "", stderr: "", timedOut: false)),
            authFileURLOverride: URL(fileURLWithPath: "/nonexistent/auth.json")
        )

        let result = await provider.fetchSnapshot(context: ProviderExecutionContext(overrideSecret: "test-token"))
        guard case .snapshot(let snap) = result else {
            Issue.record("Expected snapshot, got \(result)")
            return
        }
        #expect(snap.planLabel == "ChatGPT Pro")
        #expect(snap.meters.count == 2)
        // secondary_window used 32% -> remaining 68%
        #expect(snap.meters[0].remainingPercent == 68)
        // primary_window used 25% -> remaining 75%
        #expect(snap.meters[1].remainingPercent == 75)
        #expect(snap.auxiliaryCredit?.formattedBalance == "120.5 credits")
    }

    @Test("Codex: handles 401 unauthorized gracefully")
    func codexUnauthorized() async {
        let provider = CodexProvider(
            httpClient: StubHTTPClient { _ in HTTPResponseData(statusCode: 401, body: Data()) },
            pathResolver: StubPathResolver(resolved: [:]),
            runner: StubSubprocessRunner(output: SubprocessResult(exitCode: 1, stdout: "", stderr: "", timedOut: false)),
            authFileURLOverride: URL(fileURLWithPath: "/nonexistent/auth.json")
        )
        let result = await provider.fetchSnapshot(context: ProviderExecutionContext(overrideSecret: "expired"))
        if case .authRequired = result {
            #expect(true)
        } else {
            Issue.record("Expected authRequired, got \(result)")
        }
    }

    @Test("Codex: returns authRequired when auth.json and CLI are absent")
    func codexUnauthenticated() async {
        let provider = CodexProvider(
            httpClient: StubHTTPClient { _ in HTTPResponseData(statusCode: 200, body: Data()) },
            pathResolver: StubPathResolver(resolved: [:]),
            runner: StubSubprocessRunner(output: SubprocessResult(exitCode: 1, stdout: "", stderr: "", timedOut: false)),
            authFileURLOverride: URL(fileURLWithPath: "/nonexistent/auth.json")
        )
        let result = await provider.fetchSnapshot(context: ProviderExecutionContext(overrideSecret: nil))
        if case .authRequired = result {
            #expect(true)
        } else {
            Issue.record("Expected authRequired, got \(result)")
        }
    }

    // MARK: - Antigravity (3+ cases)
    @Test("Antigravity: parses real RetrieveUserQuotaSummary fixture and sorts tightest pools first")
    func antigravityNormalResponse() async throws {
        let fixtureData = try loadFixture("antigravity_quota_summary")
        let inspector = StubProcessInspector(candidates: [
            LocalServerCandidate(pid: 10001, ports: [18080], csrfToken: "csrf-stub", commandPath: "language_server")
        ])
        let provider = AntigravityProvider(
            httpClient: StubHTTPClient { _ in HTTPResponseData(statusCode: 200, body: fixtureData) },
            processInspector: inspector
        )

        let result = await provider.fetchSnapshot(context: ProviderExecutionContext(environment: [:]))
        guard case .snapshot(let snap) = result else {
            Issue.record("Expected snapshot, got \(result)")
            return
        }
        #expect(snap.meters.count == 4)
        // Lowest bucket is 3p-5h (18%) -> sorted first and primary
        #expect(snap.meters[0].id == "agy.3p-5h")
        #expect(snap.meters[0].remainingPercent == 18.0)
        #expect(snap.meters[0].isPrimary == true)
        #expect(snap.meters[2].isPrimary == false)
    }

    @Test("Antigravity: returns hostOffline when IDE/App is closed")
    func antigravityOffline() async {
        let provider = AntigravityProvider(
            httpClient: StubHTTPClient { _ in HTTPResponseData(statusCode: 200, body: Data()) },
            processInspector: StubProcessInspector(candidates: [])
        )
        let result = await provider.fetchSnapshot(context: ProviderExecutionContext(environment: [:]))
        if case .hostOffline = result {
            #expect(true)
        } else {
            Issue.record("Expected hostOffline, got \(result)")
        }
    }

    @Test("Antigravity: returns authRequired when language server responds 401 missing CSRF")
    func antigravityMissingCsrf() async {
        let inspector = StubProcessInspector(candidates: [
            LocalServerCandidate(pid: 10001, ports: [18080], csrfToken: nil, commandPath: "language_server")
        ])
        let provider = AntigravityProvider(
            httpClient: StubHTTPClient { _ in HTTPResponseData(statusCode: 401, body: Data()) },
            processInspector: inspector
        )
        let result = await provider.fetchSnapshot(context: ProviderExecutionContext(environment: [:]))
        if case .authRequired = result {
            #expect(true)
        } else {
            Issue.record("Expected authRequired, got \(result)")
        }
    }

    @Test("Antigravity: discovers live daemon json file with ports and csrfToken")
    func antigravityDaemonDiscovery() async throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("agy-daemon-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let currentPID = getpid()
        let daemonJSON = #"{"pid": \#(currentPID), "httpPort": 18080, "httpsPort": 18081, "lsVersion": "2.36.0", "csrfToken": "demo-csrf"}"#
        try daemonJSON.write(to: tmpDir.appendingPathComponent("hub_18080.json"), atomically: true, encoding: .utf8)

        let inspector = LocalProcessInspector(
            runner: StubSubprocessRunner(output: SubprocessResult(exitCode: 1, stdout: "", stderr: "", timedOut: false)),
            daemonDirectoryURL: tmpDir
        )
        let servers = await inspector.findAntigravityServers()
        #expect(servers.count == 1)
        #expect(servers.first?.pid == currentPID)
        #expect(servers.first?.ports == [18080, 18081])
        #expect(servers.first?.csrfToken == "demo-csrf")
    }

    // MARK: - Grok Bot (4 cases)
    @Test("Grok Bot: reads desktop sand-client-persistence base32 weekly-usage.cache blob")
    func grokBotDesktopWeeklyUsageCache() async throws {
        let fixtureData = try loadFixture("grokbot_weekly_usage_cache")
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("grok-persist-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        // Base32("sand.client.slice.account.demo.weekly-usage.cache")
        let blobName = "onqw4zbomnwgszlooqxhg3djmnss4ylomnxw63tufzsgk3lpfz3wkzllnr4s25ltmftwkltdmfrwqzi.blob"
        try fixtureData.write(to: tmpDir.appendingPathComponent(blobName))

        let provider = GrokBotProvider(
            pathResolver: StubPathResolver(resolved: [:]),
            runner: StubSubprocessRunner(output: SubprocessResult(exitCode: 1, stdout: "", stderr: "", timedOut: false)),
            desktopStatusURLOverride: URL(fileURLWithPath: "/nonexistent/desktop-status.json"),
            persistenceDirURLOverride: tmpDir,
            usageLedgerURLOverride: URL(fileURLWithPath: "/nonexistent/latest.json")
        )

        let result = await provider.fetchSnapshot(context: ProviderExecutionContext())
        guard case .snapshot(let snap) = result else {
            Issue.record("Expected snapshot, got \(result)")
            return
        }
        #expect(snap.planLabel == "Premium")
        #expect(abs((snap.meters.first?.remainingPercent ?? 0) - 95.7746) < 0.01)
        #expect(snap.auxiliaryCredit?.formattedBalance == "$18.50 可用")
    }

    @Test("Grok Bot: parses usage ledger fixture with weekly pool and auxiliary credits")
    func grokBotNormalLedger() async throws {
        let fixtureData = try loadFixture("grokbot_usage_ledger")
        let tmpFile = FileManager.default.temporaryDirectory.appendingPathComponent("grok-ledger-\(UUID().uuidString).json")
        try fixtureData.write(to: tmpFile)
        defer { try? FileManager.default.removeItem(at: tmpFile) }

        let provider = GrokBotProvider(
            pathResolver: StubPathResolver(resolved: [:]),
            runner: StubSubprocessRunner(output: SubprocessResult(exitCode: 1, stdout: "", stderr: "", timedOut: false)),
            desktopStatusURLOverride: URL(fileURLWithPath: "/nonexistent/desktop-status.json"),
            persistenceDirURLOverride: URL(fileURLWithPath: "/nonexistent/persist"),
            usageLedgerURLOverride: tmpFile
        )

        let result = await provider.fetchSnapshot(context: ProviderExecutionContext())
        guard case .snapshot(let snap) = result else {
            Issue.record("Expected snapshot, got \(result)")
            return
        }
        #expect(snap.planLabel == "Pro")
        #expect(snap.meters.first?.remainingPercent == 82.0)
        #expect(snap.auxiliaryCredit?.formattedBalance == "$18.50 可用")
        #expect(snap.auxiliaryCredit?.isOnDemandEnabled == true)
    }

    @Test("Grok Bot: reports honest authRequired when desktop app is signed in without CLI ledger")
    func grokBotDesktopSignedInOnly() async throws {
        let tmpStatus = FileManager.default.temporaryDirectory.appendingPathComponent("grok-status-\(UUID().uuidString).json")
        try #"{"version":1,"pid":12345,"appVersion":"1.4.0","signedIn":true}"#.write(to: tmpStatus, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: tmpStatus) }

        let provider = GrokBotProvider(
            pathResolver: StubPathResolver(resolved: [:]),
            runner: StubSubprocessRunner(output: SubprocessResult(exitCode: 1, stdout: "", stderr: "", timedOut: false)),
            desktopStatusURLOverride: tmpStatus,
            persistenceDirURLOverride: URL(fileURLWithPath: "/nonexistent/persist"),
            usageLedgerURLOverride: URL(fileURLWithPath: "/nonexistent/latest.json")
        )
        let result = await provider.fetchSnapshot(context: ProviderExecutionContext())
        if case .authRequired(let hint) = result {
            #expect(hint.contains("v1.4.0"))
        } else {
            Issue.record("Expected authRequired, got \(result)")
        }
    }

    @Test("Grok Bot: returns hostOffline when neither CLI nor desktop app exists")
    func grokBotOffline() async {
        let provider = GrokBotProvider(
            pathResolver: StubPathResolver(resolved: [:]),
            runner: StubSubprocessRunner(output: SubprocessResult(exitCode: 1, stdout: "", stderr: "", timedOut: false)),
            desktopStatusURLOverride: URL(fileURLWithPath: "/nonexistent/desktop-status.json"),
            persistenceDirURLOverride: URL(fileURLWithPath: "/nonexistent/persist"),
            usageLedgerURLOverride: URL(fileURLWithPath: "/nonexistent/latest.json")
        )
        let result = await provider.fetchSnapshot(context: ProviderExecutionContext())
        if case .hostOffline = result {
            #expect(true)
        } else {
            Issue.record("Expected hostOffline, got \(result)")
        }
    }
}
