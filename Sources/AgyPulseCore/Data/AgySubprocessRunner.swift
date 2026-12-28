import Darwin
import Foundation
import os

/// 基于独立进程组（`POSIX_SPAWN_SETPGROUP`）与硬看门狗的无孤儿异步子进程执行器
internal final class AgyProcessRunnerBox: @unchecked Sendable {
    private struct RunnerState {
        var continuation: CheckedContinuation<String, Error>?
        var childPid: pid_t = 0
        var finished = false
        var didTimeOut = false
        var wasCancelled = false
        var timeoutTimer: DispatchSourceTimer?
    }

    private let executablePath: String
    private let arguments: [String]
    private let workingDirectory: String
    private let hardTimeoutSec: TimeInterval
    private let stateLock: OSAllocatedUnfairLock<RunnerState>

    init(
        executablePath: String,
        arguments: [String],
        workingDirectory: String = "/tmp",
        hardTimeoutSec: TimeInterval = 30.0
    ) {
        self.executablePath = executablePath
        self.arguments = arguments
        self.workingDirectory = workingDirectory
        self.hardTimeoutSec = hardTimeoutSec
        self.stateLock = OSAllocatedUnfairLock(initialState: RunnerState())
    }

    /// 启动子进程并挂载看门狗定时器，绑定异步 Continuation
    func start(continuation: CheckedContinuation<String, Error>) {
        let shouldLaunch = stateLock.withLock { state -> Bool in
            guard !state.finished && !state.wasCancelled else { return false }
            state.continuation = continuation
            return true
        }
        guard shouldLaunch else {
            continuation.resume(throwing: CancellationError())
            return
        }

        DispatchQueue.global(qos: .utility).async { [weak self] in
            self?.runBlocking()
        }
    }

    /// 清洗拉起 `agy` 子进程时的环境变量，防止继承已失效的沙盒代理、临时证书及宿主会话变量
    static func sanitizedChildEnvironment(
        from baseEnv: [String: String],
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> [String: String] {
        let certKeys = [
            "SSL_CERT_FILE", "CURL_CA_BUNDLE", "GRPC_DEFAULT_SSL_ROOTS_FILE_PATH",
            "NODE_EXTRA_CA_CERTS", "AWS_CA_BUNDLE", "PIP_CERT",
            "REQUESTS_CA_BUNDLE", "GIT_SSL_CAINFO", "npm_config_cafile",
        ]
        let isSandboxPolluted = hasSandboxPollution(in: baseEnv, certKeys: certKeys, fileExists: fileExists)
        var env = baseEnv.filter { key, _ in
            !key.hasPrefix("ANTIGRAVITY_") && !key.hasPrefix("JETSKI_")
                && key != "AGY_REQUIRE_AUTHENTICATED_UI_BOOTSTRAP"
        }
        if let rawPath = env["PATH"] {
            env["PATH"] = rawPath.split(separator: ":", omittingEmptySubsequences: false)
                .filter { !$0.contains("/agy-plugin-cli-") }.joined(separator: ":")
        }
        for key in certKeys where !(env[key] ?? "").isEmpty && !fileExists(env[key] ?? "") { env.removeValue(forKey: key) }
        if isSandboxPolluted {
            for key in ["HTTP_PROXY", "HTTPS_PROXY", "http_proxy", "https_proxy", "ALL_PROXY", "all_proxy"] {
                if let value = env[key]?.lowercased(), value.contains("127.0.0.1") || value.contains("localhost") {
                    env.removeValue(forKey: key)
                }
            }
        }
        env["AGYPULSE_RECAP_CHILD"] = "1"
        return env
    }

    /// 取消回调可能由主线程同步调用。立即发出终止信号，宽限期与子进程回收留在后台。
    func cancel() {
        let (continuation, pid) = stateLock.withLock { state -> (CheckedContinuation<String, Error>?, pid_t) in
            guard !state.finished else { return (nil, 0) }
            state.finished = true
            state.wasCancelled = true
            state.timeoutTimer?.cancel()
            state.timeoutTimer = nil
            defer { state.continuation = nil }
            let pid = state.childPid
            if pid > 1 { _ = kill(-pid, SIGTERM) }
            return (state.continuation, pid)
        }
        if pid > 1 {
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + .milliseconds(150)) { [self] in
                stateLock.withLock { state in
                    if state.childPid == pid { _ = kill(-pid, SIGKILL) }
                }
            }
        }
        continuation?.resume(throwing: CancellationError())
    }
}

private extension AgyProcessRunnerBox {
    func runBlocking() {
        guard !stateLock.withLock({ $0.finished }) else { return }
        do {
            let spawnResult = try spawnIsolatedChild()
            let pid = spawnResult.pid
            let cancelledMidLaunch = registerSpawnedChildAndCheckCancel(pid: pid)
            if cancelledMidLaunch {
                Self.terminateProcessGroup(pid)
                spawnResult.stdoutHandle.closeFile()
                spawnResult.stderrHandle.closeFile()
                _ = Self.waitForChildExit(pid: pid)
                return
            }

            armWatchdogTimer(for: pid)
            let result = collectOutputAndCleanup(pid: pid, spawnResult: spawnResult)
            deliverResult(result)
        } catch {
            claimContinuationForDelivery()?.resume(
                throwing: SessionRecapError.agyExecutionFailed(error.localizedDescription)
            )
        }
    }

    func registerSpawnedChildAndCheckCancel(pid: pid_t) -> Bool {
        stateLock.withLock { state in
            state.childPid = pid
            return state.wasCancelled || state.finished
        }
    }

    func armWatchdogTimer(for pid: pid_t) {
        guard hardTimeoutSec > 0 else { return }
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
        let delayNs = Int(max(50, hardTimeoutSec * 1_000.0))
        timer.schedule(deadline: .now() + .milliseconds(delayNs))
        timer.setEventHandler { [weak self] in
            self?.handleWatchdogExpired(pid: pid)
        }
        let installed = stateLock.withLock { state -> Bool in
            guard !state.finished && !state.wasCancelled else { return false }
            state.timeoutTimer = timer
            return true
        }
        timer.activate()
        if !installed { timer.cancel() }
    }

    func handleWatchdogExpired(pid: pid_t) {
        let shouldKill = stateLock.withLock { state -> Bool in
            guard !state.finished, state.childPid == pid else { return false }
            state.didTimeOut = true
            state.timeoutTimer?.cancel()
            state.timeoutTimer = nil
            return true
        }
        if shouldKill {
            Self.terminateProcessGroup(pid)
        }
    }

    struct SpawnedProcessHandles {
        let pid: pid_t
        let stdoutHandle: FileHandle
        let stderrHandle: FileHandle
    }

    struct CollectedProcessOutput {
        let exitStatus: Int32
        let stdout: String
        let stderr: String
    }

    func makePipePair(streamName: String) throws -> [Int32] {
        var fds: [Int32] = [-1, -1]
        guard pipe(&fds) == 0 else {
            throw SessionRecapError.agyExecutionFailed(
                L10n.tr("创建 \(streamName) 管道失败 (errno=\(errno))", en: "Failed to create \(streamName) pipe (errno=\(errno))")
            )
        }
        return fds
    }

    func spawnIsolatedChild() throws -> SpawnedProcessHandles {
        let stdoutFds = try makePipePair(streamName: "stdout")
        let stderrFds: [Int32]
        do {
            stderrFds = try makePipePair(streamName: "stderr")
        } catch {
            close(stdoutFds[0])
            close(stdoutFds[1])
            throw error
        }

        _ = fcntl(stdoutFds[0], F_SETFD, FD_CLOEXEC)
        _ = fcntl(stderrFds[0], F_SETFD, FD_CLOEXEC)

        var fileActions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&fileActions)
        defer { posix_spawn_file_actions_destroy(&fileActions) }
        configureFileActions(&fileActions, stdoutFds: stdoutFds, stderrFds: stderrFds)

        var attr: posix_spawnattr_t?
        posix_spawnattr_init(&attr)
        defer { posix_spawnattr_destroy(&attr) }
        posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETPGROUP))
        posix_spawnattr_setpgroup(&attr, 0)
        // 让 agy 及其派生子进程优先调度至能效核（E-core），避免抢占前台 UI 与 IDE 算力
        _ = posix_spawnattr_set_qos_class_np(&attr, QOS_CLASS_UTILITY)

        let argvPtrs = makeCStringArray([executablePath] + arguments)
        let envPtrs = makeCStringArray(buildChildEnvironmentStrings())
        defer {
            Self.freeCStringArray(argvPtrs)
            Self.freeCStringArray(envPtrs)
        }

        var childPid: pid_t = 0
        let spawnRc = posix_spawn(&childPid, executablePath, &fileActions, &attr, argvPtrs, envPtrs)
        close(stdoutFds[1])
        close(stderrFds[1])

        guard spawnRc == 0 else {
            close(stdoutFds[0])
            close(stderrFds[0])
            throw SessionRecapError.agyExecutionFailed(String(cString: strerror(spawnRc)))
        }

        // 对独立进程组整组降权（覆盖后续派生的 MCP/npx 孙进程）
        _ = setpriority(PRIO_PGRP, UInt32(childPid), 10)

        return SpawnedProcessHandles(
            pid: childPid,
            stdoutHandle: FileHandle(fileDescriptor: stdoutFds[0], closeOnDealloc: true),
            stderrHandle: FileHandle(fileDescriptor: stderrFds[0], closeOnDealloc: true)
        )
    }

    func configureFileActions(
        _ fileActions: inout posix_spawn_file_actions_t?,
        stdoutFds: [Int32],
        stderrFds: [Int32]
    ) {
        posix_spawn_file_actions_addopen(&fileActions, STDIN_FILENO, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_adddup2(&fileActions, stdoutFds[1], STDOUT_FILENO)
        posix_spawn_file_actions_adddup2(&fileActions, stderrFds[1], STDERR_FILENO)
        posix_spawn_file_actions_addclose(&fileActions, stdoutFds[0])
        posix_spawn_file_actions_addclose(&fileActions, stdoutFds[1])
        posix_spawn_file_actions_addclose(&fileActions, stderrFds[0])
        posix_spawn_file_actions_addclose(&fileActions, stderrFds[1])
        posix_spawn_file_actions_addchdir_np(&fileActions, workingDirectory)
    }

    func collectOutputAndCleanup(
        pid: pid_t,
        spawnResult: SpawnedProcessHandles
    ) -> CollectedProcessOutput {
        let pipeGroup = DispatchGroup()
        let outBox = OSAllocatedUnfairLock(initialState: Data())
        let errBox = OSAllocatedUnfairLock(initialState: Data())

        func drain(_ handle: FileHandle, into box: OSAllocatedUnfairLock<Data>) {
            DispatchQueue.global(qos: .utility).async(group: pipeGroup) {
                let data = handle.readDataToEndOfFile()
                box.withLock { $0 = data }
            }
        }
        drain(spawnResult.stdoutHandle, into: outBox)
        drain(spawnResult.stderrHandle, into: errBox)
        let exitStatus = Self.waitForChildExit(pid: pid)
        stateLock.withLock { $0.childPid = 0 }
        // 主子进程退出后立刻清扫整个进程组，防止派生的 MCP/npx 孙进程成为孤儿占用内存并拖住管道 EOF
        Self.terminateProcessGroup(pid)
        _ = pipeGroup.wait(timeout: .now() + 1.0)
        spawnResult.stdoutHandle.closeFile()
        spawnResult.stderrHandle.closeFile()

        let stdout = String(data: outBox.withLock { $0 }, encoding: .utf8) ?? ""
        let stderr = String(data: errBox.withLock { $0 }, encoding: .utf8) ?? ""
        return CollectedProcessOutput(exitStatus: exitStatus, stdout: stdout, stderr: stderr)
    }

    func deliverResult(_ result: CollectedProcessOutput) {
        let timedOut = stateLock.withLock { state -> Bool in
            state.timeoutTimer?.cancel()
            state.timeoutTimer = nil
            return state.didTimeOut
        }
        guard let cont = claimContinuationForDelivery() else { return }

        if timedOut {
            cont.resume(throwing: SessionRecapError.agyTimedOut)
            return
        }
        if result.exitStatus == 0 {
            cont.resume(returning: result.stdout)
            return
        }

        let trimmedErr = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        let combinedLower = "\(trimmedErr)\n\(result.stdout)".lowercased()
        if Self.looksLikeTimeoutMessage(combinedLower) {
            cont.resume(throwing: SessionRecapError.agyTimedOut)
            return
        }
        cont.resume(throwing: SessionRecapError.agyExecutionFailed(String(trimmedErr.prefix(120))))
    }

    func claimContinuationForDelivery() -> CheckedContinuation<String, Error>? {
        stateLock.withLock { state in
            state.timeoutTimer?.cancel()
            state.timeoutTimer = nil
            guard !state.finished else { return nil }
            state.finished = true
            let cont = state.continuation
            state.continuation = nil
            return cont
        }
    }

    static func hasSandboxPollution(
        in env: [String: String], certKeys: [String], fileExists: (String) -> Bool
    ) -> Bool {
        let markers = [
            "ANTIGRAVITY_AGENT", "ANTIGRAVITY_CONVERSATION_ID",
            "ANTIGRAVITY_SOURCE_METADATA", "ANTIGRAVITY_LS_ADDRESS",
        ]
        if markers.contains(where: { !(env[$0] ?? "").isEmpty }) { return true }
        return certKeys.contains { key in
            guard let path = env[key], !path.isEmpty else { return false }
            return path.contains("proxy_cert_") && !fileExists(path)
        }
    }

    func buildChildEnvironmentStrings() -> [String] {
        var env = Self.sanitizedChildEnvironment(from: ProcessInfo.processInfo.environment)
        // 为 `#!/usr/bin/env node` 等基于 nvm/Homebrew 的 CLI 补全可执行所在 bin 目录到 PATH 前端
        let execDir = URL(fileURLWithPath: executablePath).deletingLastPathComponent().path
        let existingDirs = (env["PATH"] ?? "").split(separator: ":").map(String.init).filter { !$0.isEmpty }
        let extra = [execDir, "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"]
            .filter { !$0.isEmpty && !existingDirs.contains($0) }
        var uniqueExtra: [String] = []
        for dir in extra where !uniqueExtra.contains(dir) { uniqueExtra.append(dir) }
        env["PATH"] = (uniqueExtra + existingDirs).joined(separator: ":")
        return env.map { "\($0.key)=\($0.value)" }
    }

    func makeCStringArray(_ items: [String]) -> [UnsafeMutablePointer<CChar>?] {
        var ptrs: [UnsafeMutablePointer<CChar>?] = items.map { strdup($0) }
        ptrs.append(nil)
        return ptrs
    }

    static func freeCStringArray(_ ptrs: [UnsafeMutablePointer<CChar>?]) {
        for ptr in ptrs {
            free(ptr)
        }
    }

    static func waitForChildExit(pid: pid_t) -> Int32 {
        var status: Int32 = 0
        while waitpid(pid, &status, 0) < 0 {
            if errno == EINTR { continue }
            return -1
        }
        // 解析 WIFEXITED / WIFSIGNALED 编码结果
        if (status & 0x7F) == 0 {
            return (status >> 8) & 0xFF
        }
        return 128 + (status & 0x7F)
    }

    static func terminateProcessGroup(_ pgid: pid_t) {
        guard pgid > 1 else { return }
        // 信号发出后进程组可能尚未回收。在后台分别等待正常终止和强制终止完成。
        for signal in [SIGTERM, SIGKILL] {
            if kill(-pgid, signal) != 0 && errno == ESRCH { return }
            for _ in 0 ..< 6 {
                usleep(signal == SIGTERM ? 25_000 : 5_000)
                if kill(-pgid, 0) != 0 && errno == ESRCH { return }
            }
        }
    }

    static func looksLikeTimeoutMessage(_ lowerText: String) -> Bool {
        let keywords = ["print timeout", "timed out", "context deadline exceeded"]
        return keywords.contains { lowerText.contains($0) }
    }
}
