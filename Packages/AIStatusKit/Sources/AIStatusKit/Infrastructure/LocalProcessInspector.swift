import Foundation

public struct LocalServerCandidate: Sendable, Equatable {
    public let pid: Int32
    public let ports: [Int]
    public let csrfToken: String?
    public let commandPath: String

    public init(pid: Int32, ports: [Int], csrfToken: String?, commandPath: String) {
        self.pid = pid
        self.ports = ports
        self.csrfToken = csrfToken
        self.commandPath = commandPath
    }
}

public protocol LocalProcessInspecting: Sendable {
    func findAntigravityServers() async -> [LocalServerCandidate]
}

private struct AntigravityDaemonFileDTO: Decodable, Sendable {
    let pid: Int32?
    let httpPort: Int?
    let httpsPort: Int?
    let csrfToken: String?
    let lsVersion: String?
}

public struct LocalProcessInspector: LocalProcessInspecting {
    private let runner: any SubprocessRunning
    private let daemonDirectoryURL: URL

    public init(
        runner: any SubprocessRunning,
        daemonDirectoryURL: URL? = nil
    ) {
        self.runner = runner
        self.daemonDirectoryURL = daemonDirectoryURL ?? URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent(".gemini/antigravity/daemon", isDirectory: true)
    }

    public func findAntigravityServers() async -> [LocalServerCandidate] {
        // Priority 1: Zero-subprocess Antigravity 2.0 daemon discovery (~/.gemini/antigravity/daemon/*.json)
        let daemonCandidates = discoverFromDaemonFiles()
        if !daemonCandidates.isEmpty {
            return daemonCandidates
        }

        // Priority 2: Fallback ps + lsof scan for Antigravity 1.x / IDE
        return await discoverFromProcessTable()
    }

    private func discoverFromDaemonFiles() -> [LocalServerCandidate] {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(
            at: daemonDirectoryURL,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        let jsonFiles = files
            .filter { $0.pathExtension.lowercased() == "json" }
            .sorted { lhs, rhs in
                let lDate = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let rDate = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return lDate > rDate
            }

        var candidates: [LocalServerCandidate] = []
        for file in jsonFiles {
            guard let data = try? Data(contentsOf: file),
                  let dto = try? JSONDecoder().decode(AntigravityDaemonFileDTO.self, from: data),
                  let pid = dto.pid else {
                continue
            }

            // Verify PID is still alive (kill(pid, 0) == 0 or EPERM) so stale daemon files trigger .hostOffline
            if kill(pid, 0) != 0 && errno == ESRCH {
                continue
            }

            var ports: [Int] = []
            if let httpPort = dto.httpPort { ports.append(httpPort) }
            if let httpsPort = dto.httpsPort, !ports.contains(httpsPort) { ports.append(httpsPort) }
            guard !ports.isEmpty else { continue }

            candidates.append(
                LocalServerCandidate(
                    pid: pid,
                    ports: ports,
                    csrfToken: dto.csrfToken,
                    commandPath: "daemon/\(file.lastPathComponent)"
                )
            )
        }
        return candidates
    }

    private func discoverFromProcessTable() async -> [LocalServerCandidate] {
        let uid = String(getuid())
        guard let psResult = try? await runner.run(
            executablePath: "/bin/ps",
            arguments: ["-u", uid, "-o", "pid=,args="],
            environment: nil,
            stdinData: nil,
            timeoutSeconds: 2.0
        ), !psResult.timedOut, psResult.exitCode == 0 else {
            return []
        }

        var matched: [(pid: Int32, csrf: String?, commandPath: String)] = []

        for line in psResult.stdout.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            let parts = trimmed.split(maxSplits: 1, whereSeparator: { $0.isWhitespace })
            guard parts.count == 2, let pid = Int32(parts[0]) else { continue }
            let argsString = String(parts[1])

            // Match both Antigravity 2.0 (Antigravity.app/.../language_server) and Antigravity 1.x (language_server_macos*)
            let lower = argsString.lowercased()
            guard lower.contains("antigravity") && lower.contains("language_server") else {
                continue
            }

            let tokens = argsString.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            var csrf: String?
            for idx in tokens.indices {
                if tokens[idx] == "--csrf_token", idx + 1 < tokens.count {
                    csrf = tokens[idx + 1]
                    break
                } else if tokens[idx].hasPrefix("--csrf_token=") {
                    csrf = String(tokens[idx].dropFirst("--csrf_token=".count))
                    break
                }
            }

            matched.append((pid: pid, csrf: csrf, commandPath: tokens.first ?? "language_server"))
        }

        // Latest started PID first per doc/03 multi-instance disambiguation
        matched.sort { $0.pid > $1.pid }

        var candidates: [LocalServerCandidate] = []
        for entry in matched {
            let ports = await listeningLoopbackPorts(for: entry.pid)
            if !ports.isEmpty {
                candidates.append(
                    LocalServerCandidate(
                        pid: entry.pid,
                        ports: ports,
                        csrfToken: entry.csrf,
                        commandPath: entry.commandPath
                    )
                )
            }
        }
        return candidates
    }

    private func listeningLoopbackPorts(for pid: Int32) async -> [Int] {
        guard let result = try? await runner.run(
            executablePath: "/usr/sbin/lsof",
            arguments: ["-a", "-p", String(pid), "-iTCP", "-sTCP:LISTEN", "-n", "-P"],
            environment: nil,
            stdinData: nil,
            timeoutSeconds: 2.0
        ), !result.timedOut, result.exitCode == 0 else {
            return []
        }

        var ports: [Int] = []
        for line in result.stdout.split(separator: "\n") {
            let text = String(line)
            guard text.contains("127.0.0.1:") || text.contains("[::1]:") || text.contains("*:") else {
                continue
            }
            if let colonRange = text.range(of: ":", options: .backwards) {
                let afterColon = text[colonRange.upperBound...]
                let portDigits = afterColon.prefix(while: { $0.isNumber })
                if let port = Int(portDigits), !ports.contains(port) {
                    ports.append(port)
                }
            }
        }
        return ports
    }
}
