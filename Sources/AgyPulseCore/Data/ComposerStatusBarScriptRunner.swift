import Darwin
import Foundation

/// 外部状态条脚本执行失败错误类型
public enum ComposerStatusBarScriptError: Error, Equatable, Sendable {
    case emptyCommand
    case launchFailed(String)
    case timedOut(Int)
    case nonZeroExit(Int32, String)
    case invalidOutput
}

/// 隔离超时与防 pipe 死锁的外部命令异步执行器（/bin/sh -c 驱动）
public actor ComposerStatusBarScriptRunner {
    private static let maxStdoutBytes = 64 * 1024
    private static let maxStderrBytes = 4 * 1024

    public init() {}

    public func execute(
        command: String,
        inputJSON: Data,
        timeoutMs: Int,
        configDirectory: URL
    ) async throws -> String {
        let trimmedCmd = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedCmd.isEmpty else {
            throw ComposerStatusBarScriptError.emptyCommand
        }
        let clampedTimeout = min(5000, max(300, timeoutMs))

        return try await withCheckedThrowingContinuation { continuation in
            launchProcess(
                command: trimmedCmd,
                inputJSON: inputJSON,
                timeoutMs: clampedTimeout,
                configDirectory: configDirectory,
                continuation: continuation
            )
        }
    }
}

private struct SendableTimerBox: @unchecked Sendable {
    let timer: DispatchSourceTimer
}

private final class ScriptExecutionState: @unchecked Sendable {
    private struct FinishedOutput {
        let continuation: CheckedContinuation<String, Error>?
        let stdoutData: Data
        let stderrData: Data
    }

    private let lock = NSLock()
    private var stdoutData = Data()
    private var stderrData = Data()
    private var finished = false
    private var processExited = false
    private var continuation: CheckedContinuation<String, Error>?
    private var timerBox: SendableTimerBox?
    private let maxStdoutBytes: Int
    private let maxStderrBytes: Int
    private let stdoutHandle: FileHandle
    private let stderrHandle: FileHandle

    var hasProcessExited: Bool {
        lock.withLock { processExited }
    }

    init(
        continuation: CheckedContinuation<String, Error>,
        stdoutHandle: FileHandle,
        stderrHandle: FileHandle,
        maxStdoutBytes: Int,
        maxStderrBytes: Int
    ) {
        self.continuation = continuation
        self.stdoutHandle = stdoutHandle
        self.stderrHandle = stderrHandle
        self.maxStdoutBytes = maxStdoutBytes
        self.maxStderrBytes = maxStderrBytes
    }

    func appendStdout(_ chunk: Data) {
        guard !chunk.isEmpty else { return }
        lock.withLock {
            guard stdoutData.count < maxStdoutBytes else { return }
            stdoutData.append(chunk.prefix(maxStdoutBytes - stdoutData.count))
        }
    }

    func appendStderr(_ chunk: Data) {
        guard !chunk.isEmpty else { return }
        lock.withLock {
            guard stderrData.count < maxStderrBytes else { return }
            stderrData.append(chunk.prefix(maxStderrBytes - stderrData.count))
        }
    }

    func markProcessExited() {
        lock.withLock { processExited = true }
    }

    func attachTimer(_ timer: DispatchSourceTimer) {
        let box = SendableTimerBox(timer: timer)
        lock.withLock {
            if finished {
                box.timer.cancel()
            } else {
                timerBox = box
            }
        }
    }

    func completeSuccessIfNeeded(terminationStatus: Int32) {
        let taken: FinishedOutput? = lock.withLock {
            guard !finished else { return nil }
            finished = true
            timerBox?.timer.cancel()
            timerBox = nil
            let cont = continuation
            continuation = nil
            return FinishedOutput(continuation: cont, stdoutData: stdoutData, stderrData: stderrData)
        }
        guard let taken else { return }
        stdoutHandle.readabilityHandler = nil
        stderrHandle.readabilityHandler = nil

        if terminationStatus == 0 {
            let text = String(data: taken.stdoutData, encoding: .utf8) ?? ""
            taken.continuation?.resume(returning: text)
        } else {
            let errText = (String(data: taken.stderrData, encoding: .utf8) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            taken.continuation?.resume(throwing: ComposerStatusBarScriptError.nonZeroExit(terminationStatus, errText))
        }
    }

    func completeFailureIfNeeded(_ error: ComposerStatusBarScriptError) {
        let cont: CheckedContinuation<String, Error>? = lock.withLock {
            guard !finished else { return nil }
            finished = true
            timerBox?.timer.cancel()
            timerBox = nil
            let c = continuation
            continuation = nil
            return c
        }
        guard let cont else { return }
        stdoutHandle.readabilityHandler = nil
        stderrHandle.readabilityHandler = nil
        cont.resume(throwing: error)
    }
}

private extension ComposerStatusBarScriptRunner {
    nonisolated func launchProcess(
        command: String,
        inputJSON: Data,
        timeoutMs: Int,
        configDirectory: URL,
        continuation: CheckedContinuation<String, Error>
    ) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", command]
        process.currentDirectoryURL = configDirectory
        process.environment = buildEnvironment(configDirectory: configDirectory)

        let stdinPipe = Pipe()
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardInput = stdinPipe
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        let execState = ScriptExecutionState(
            continuation: continuation,
            stdoutHandle: stdoutPipe.fileHandleForReading,
            stderrHandle: stderrPipe.fileHandleForReading,
            maxStdoutBytes: Self.maxStdoutBytes,
            maxStderrBytes: Self.maxStderrBytes
        )
        configureIOAndTermination(
            process: process,
            stdoutPipe: stdoutPipe,
            stderrPipe: stderrPipe,
            execState: execState
        )
        let timer = createTimeoutTimer(timeoutMs: timeoutMs, process: process, execState: execState)

        do {
            _ = fcntl(stdinPipe.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
            try process.run()
            execState.attachTimer(timer)
            timer.resume()
            if !inputJSON.isEmpty {
                try? stdinPipe.fileHandleForWriting.write(contentsOf: inputJSON)
            }
            try? stdinPipe.fileHandleForWriting.close()
        } catch {
            timer.cancel()
            execState.completeFailureIfNeeded(.launchFailed(error.localizedDescription))
        }
    }

    nonisolated func configureIOAndTermination(
        process: Process,
        stdoutPipe: Pipe,
        stderrPipe: Pipe,
        execState: ScriptExecutionState
    ) {
        stdoutPipe.fileHandleForReading.readabilityHandler = { handle in
            execState.appendStdout(handle.availableData)
        }
        stderrPipe.fileHandleForReading.readabilityHandler = { handle in
            execState.appendStderr(handle.availableData)
        }
        process.terminationHandler = { finishedProc in
            execState.markProcessExited()
            stdoutPipe.fileHandleForReading.readabilityHandler = nil
            stderrPipe.fileHandleForReading.readabilityHandler = nil
            execState.appendStdout(stdoutPipe.fileHandleForReading.availableData)
            execState.appendStderr(stderrPipe.fileHandleForReading.availableData)
            execState.completeSuccessIfNeeded(terminationStatus: finishedProc.terminationStatus)
        }
    }

    nonisolated func createTimeoutTimer(
        timeoutMs: Int,
        process: Process,
        execState: ScriptExecutionState
    ) -> DispatchSourceTimer {
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
        timer.schedule(deadline: .now() + .milliseconds(timeoutMs))
        timer.setEventHandler {
            // 先确定超时结果，防止终止回调抢先把超时报告为信号退出。
            execState.completeFailureIfNeeded(.timedOut(timeoutMs))
            if process.isRunning {
                let pid = process.processIdentifier
                process.terminate()
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + .milliseconds(150)) {
                    if !execState.hasProcessExited, pid > 0 {
                        _ = Darwin.kill(pid, SIGKILL)
                    }
                }
            }
        }
        return timer
    }

    nonisolated func buildEnvironment(configDirectory: URL) -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let extraPaths = [
            "\(home)/.bun/bin",
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "\(home)/.local/bin",
        ]
        let existing = (env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin")
            .split(separator: ":")
            .map(String.init)
        var merged: [String] = []
        var seen = Set<String>()
        for entry in extraPaths + existing where !entry.isEmpty && seen.insert(entry).inserted {
            merged.append(entry)
        }
        env["PATH"] = merged.joined(separator: ":")
        env["AGYPULSE_STATUSLINE"] = "1"
        env["AGYPULSE_CONFIG_DIR"] = configDirectory.path
        return env
    }
}
