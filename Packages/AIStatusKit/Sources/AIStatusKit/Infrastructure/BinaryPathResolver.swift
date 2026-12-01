import Foundation

public protocol BinaryPathResolving: Sendable {
    func resolve(binaryName: String, customOverridePath: String?) async -> String?
    func hydratedEnvironment(base: [String: String]) async -> [String: String]
}

public actor BinaryPathResolver: BinaryPathResolving {
    private let runner: any SubprocessRunning
    private var cachedShellPATH: String?
    private var hasProbedShell = false

    public init(runner: any SubprocessRunning) {
        self.runner = runner
    }

    public func resolve(binaryName: String, customOverridePath: String?) async -> String? {
        let fm = FileManager.default
        if let customOverridePath {
            let trimmed = customOverridePath.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                let expanded = (trimmed as NSString).expandingTildeInPath
                if fm.isExecutableFile(atPath: expanded) {
                    return expanded
                }
            }
        }

        let pathString = await resolvedPATH()
        for dir in pathString.split(separator: ":") {
            let candidate = URL(fileURLWithPath: String(dir)).appendingPathComponent(binaryName).path
            if fm.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }
        return nil
    }

    public func hydratedEnvironment(base: [String: String] = ProcessInfo.processInfo.environment) async -> [String: String] {
        var env = base
        env["PATH"] = await resolvedPATH()
        return env
    }

    private func resolvedPATH() async -> String {
        if !hasProbedShell {
            hasProbedShell = true
            cachedShellPATH = await probeLoginShellPATH()
        }

        var segments: [String] = []
        if let shellPATH = cachedShellPATH {
            segments.append(contentsOf: shellPATH.split(separator: ":").map(String.init))
        }
        if let currentPATH = ProcessInfo.processInfo.environment["PATH"] {
            segments.append(contentsOf: currentPATH.split(separator: ":").map(String.init))
        }

        let home = NSHomeDirectory()
        let staticFallbacks = [
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "\(home)/.local/bin",
            "\(home)/.cargo/bin",
            "\(home)/.volta/bin",
            "\(home)/.bun/bin",
            "\(home)/.local/share/mise/shims",
            "/usr/bin",
            "/bin"
        ]
        segments.append(contentsOf: staticFallbacks)

        var seen: Set<String> = []
        let deduped = segments.filter { !$0.isEmpty && seen.insert($0).inserted }
        return deduped.joined(separator: ":")
    }

    private func probeLoginShellPATH() async -> String? {
        let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        guard FileManager.default.isExecutableFile(atPath: shell) else { return nil }

        let markerStart = "__AISTATUS_PATH_START__"
        let markerEnd = "__AISTATUS_PATH_END__"
        let cmd = "printf '\(markerStart)%s\(markerEnd)' \"$PATH\""

        guard let result = try? await runner.run(
            executablePath: shell,
            arguments: ["-ilc", cmd],
            environment: ProcessInfo.processInfo.environment,
            stdinData: nil,
            timeoutSeconds: 2.0
        ), !result.timedOut else {
            return nil
        }

        guard let startRange = result.stdout.range(of: markerStart),
              let endRange = result.stdout.range(of: markerEnd),
              startRange.upperBound <= endRange.lowerBound else {
            return nil
        }
        let extracted = String(result.stdout[startRange.upperBound..<endRange.lowerBound])
        return extracted.isEmpty ? nil : extracted
    }
}
