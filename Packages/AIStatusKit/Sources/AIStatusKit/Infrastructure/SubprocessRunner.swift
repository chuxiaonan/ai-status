import Foundation

public struct SubprocessResult: Sendable {
    public let exitCode: Int32
    public let stdout: String
    public let stderr: String
    public let timedOut: Bool

    public init(exitCode: Int32, stdout: String, stderr: String, timedOut: Bool) {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
        self.timedOut = timedOut
    }
}

public protocol SubprocessRunning: Sendable {
    func run(
        executablePath: String,
        arguments: [String],
        environment: [String: String]?,
        stdinData: Data?,
        timeoutSeconds: TimeInterval
    ) async throws -> SubprocessResult
}

public actor SubprocessRunner: SubprocessRunning {
    private var activePIDs: Set<pid_t> = []

    public init() {}

    public func terminateAllActiveProcesses() {
        for pid in activePIDs {
            _ = kill(pid, SIGTERM)
            _ = kill(pid, SIGKILL)
        }
        activePIDs.removeAll()
    }

    private func register(pid: pid_t) {
        activePIDs.insert(pid)
    }

    private func unregister(pid: pid_t) {
        activePIDs.remove(pid)
    }

    public func run(
        executablePath: String,
        arguments: [String] = [],
        environment: [String: String]? = nil,
        stdinData: Data? = nil,
        timeoutSeconds: TimeInterval = 8.0
    ) async throws -> SubprocessResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments
        if let environment {
            process.environment = environment
        }

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        let stdinPipe = Pipe()

        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        if stdinData != nil {
            process.standardInput = stdinPipe
        }

        try process.run()
        let pid = process.processIdentifier
        register(pid: pid)

        if let stdinData {
            stdinPipe.fileHandleForWriting.write(stdinData)
            try? stdinPipe.fileHandleForWriting.close()
        }

        let maxBytes = 1_048_576 // 1 MB cap per doc/03

        let stdoutTask = Task.detached(priority: .utility) { () -> Data in
            let handle = stdoutPipe.fileHandleForReading
            defer { try? handle.close() }
            var buffer = Data()
            while true {
                let chunk = handle.readData(ofLength: 16_384)
                if chunk.isEmpty { break }
                if buffer.count < maxBytes {
                    buffer.append(chunk.prefix(maxBytes - buffer.count))
                }
            }
            return buffer
        }

        let stderrTask = Task.detached(priority: .utility) { () -> Data in
            let handle = stderrPipe.fileHandleForReading
            defer { try? handle.close() }
            var buffer = Data()
            while true {
                let chunk = handle.readData(ofLength: 16_384)
                if chunk.isEmpty { break }
                if buffer.count < maxBytes {
                    buffer.append(chunk.prefix(maxBytes - buffer.count))
                }
            }
            return buffer
        }

        let timedOut = await withTaskCancellationHandler {
            await withTaskGroup(of: Bool.self) { group in
                group.addTask {
                    await withCheckedContinuation { continuation in
                        DispatchQueue.global(qos: .utility).async {
                            process.waitUntilExit()
                            continuation.resume()
                        }
                    }
                    return false
                }
                group.addTask {
                    try? await Task.sleep(for: .seconds(timeoutSeconds))
                    return true
                }
                let first = await group.next() ?? false
                group.cancelAll()
                if first && process.isRunning {
                    Self.forceTerminate(process)
                }
                return first
            }
        } onCancel: {
            Self.forceTerminate(process)
        }

        unregister(pid: pid)

        let outData = await stdoutTask.value
        let errData = await stderrTask.value

        return SubprocessResult(
            exitCode: process.isRunning ? -1 : process.terminationStatus,
            stdout: String(data: outData, encoding: .utf8) ?? "",
            stderr: String(data: errData, encoding: .utf8) ?? "",
            timedOut: timedOut
        )
    }

    private nonisolated static func forceTerminate(_ process: Process) {
        guard process.isRunning else { return }
        let pid = process.processIdentifier
        process.terminate()
        usleep(300_000) // 300ms grace period before SIGKILL
        if process.isRunning {
            _ = kill(pid, SIGKILL)
        }
    }
}
