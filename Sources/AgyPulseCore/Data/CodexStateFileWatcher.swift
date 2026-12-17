import CoreServices
import Foundation
import os

/// Codex 本地数据文件变更类型掩码
public struct CodexFileChangeKind: OptionSet, Sendable, Equatable {
    public let rawValue: Int

    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    /// `state_5.sqlite` / `-wal` / `-shm` 变更（线程列表、标题与 tokens_used 更新）
    public static let stateDB = CodexFileChangeKind(rawValue: 1 << 0)
    /// `sessions/.../rollout-*.jsonl` 变更（思考、工具运行、token_count 与配额落盘）
    public static let rollout = CodexFileChangeKind(rawValue: 1 << 1)
    /// `models_cache.json` 或 `.codex-global-state.sqlite` 变更（模型目录或外观主题变更）
    public static let metadata = CodexFileChangeKind(rawValue: 1 << 2)
}

private final class CodexFSEventsCallbackBox: @unchecked Sendable {
    weak var watcher: CodexStateFileWatcher?

    init(watcher: CodexStateFileWatcher) {
        self.watcher = watcher
    }
}

// swiftlint:disable:next function_parameter_count
private func codexFSEventsCallback(
    _: ConstFSEventStreamRef,
    _ clientCallBackInfo: UnsafeMutableRawPointer?,
    _ numEvents: Int,
    _ eventPaths: UnsafeMutableRawPointer,
    _: UnsafePointer<FSEventStreamEventFlags>,
    _: UnsafePointer<FSEventStreamEventId>
) {
    guard numEvents > 0, let clientCallBackInfo else { return }
    let box = Unmanaged<CodexFSEventsCallbackBox>.fromOpaque(clientCallBackInfo).takeUnretainedValue()
    guard let watcher = box.watcher else { return }
    let pathsArray = Unmanaged<CFArray>.fromOpaque(eventPaths).takeUnretainedValue()
    guard let paths = pathsArray as? [String] else { return }
    watcher.handleRawFSEventPaths(paths)
}

private func releaseCodexFSEventsBox(_ info: UnsafeRawPointer?) {
    guard let info else { return }
    Unmanaged<CodexFSEventsCallbackBox>.fromOpaque(info).release()
}

/// 基于 macOS 内核 FSEvents 的 `~/.codex` 目录轻量只读监听器（带防抖合并，零额外权限）
public final class CodexStateFileWatcher: @unchecked Sendable {
    private struct UncheckedStreamRef: @unchecked Sendable {
        let raw: FSEventStreamRef
    }

    private struct WatcherState: @unchecked Sendable {
        var stream: FSEventStreamRef?
        var pendingKinds: CodexFileChangeKind = []
        var debounceWorkItem: DispatchWorkItem?
    }

    public let codexDir: URL
    public let debounceInterval: TimeInterval

    private let resolvedRootPath: String
    private let standardizedRootPath: String
    private let onChange: @Sendable (CodexFileChangeKind) -> Void
    private let queue = DispatchQueue(label: "com.hangox.agypulse.codex.fsevents", qos: .userInitiated)
    private let stateLock = OSAllocatedUnfairLock(initialState: WatcherState())

    public init(
        codexDir: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex"),
        debounceInterval: TimeInterval = 0.18,
        onChange: @escaping @Sendable (CodexFileChangeKind) -> Void
    ) {
        self.codexDir = codexDir
        self.debounceInterval = max(0.02, debounceInterval)
        self.resolvedRootPath = Self.normalizePath(codexDir.path, resolveSymlinks: true)
        self.standardizedRootPath = Self.normalizePath(codexDir.path, resolveSymlinks: false)
        self.onChange = onChange
    }

    deinit {
        stop()
    }

    public func start() {
        let alreadyStarted = stateLock.withLock { $0.stream != nil }
        guard !alreadyStarted,
              FileManager.default.fileExists(atPath: codexDir.path) else {
            return
        }

        let box = CodexFSEventsCallbackBox(watcher: self)
        let retainedPtr = Unmanaged.passRetained(box).toOpaque()
        var context = FSEventStreamContext(
            version: 0,
            info: retainedPtr,
            retain: nil,
            release: releaseCodexFSEventsBox,
            copyDescription: nil
        )
        let flags = FSEventStreamCreateFlags(
            kFSEventStreamCreateFlagUseCFTypes
                | kFSEventStreamCreateFlagFileEvents
                | kFSEventStreamCreateFlagNoDefer
        )
        let pathsToWatch = [resolvedRootPath] as CFArray
        guard let stream = FSEventStreamCreate(
            kCFAllocatorDefault,
            codexFSEventsCallback,
            &context,
            pathsToWatch,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            0.12,
            flags
        ) else {
            Unmanaged<CodexFSEventsCallbackBox>.fromOpaque(retainedPtr).release()
            return
        }

        let streamHandle = UncheckedStreamRef(raw: stream)
        let installed = stateLock.withLock { state -> Bool in
            guard state.stream == nil else { return false }
            state.stream = streamHandle.raw
            return true
        }
        guard installed else {
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            return
        }

        FSEventStreamSetDispatchQueue(stream, queue)
        if !FSEventStreamStart(stream) {
            stop()
        }
    }

    public func stop() {
        let activeHandle: UncheckedStreamRef? = stateLock.withLock { state in
            state.debounceWorkItem?.cancel()
            state.debounceWorkItem = nil
            state.pendingKinds = []
            let existing = state.stream
            state.stream = nil
            return existing.map(UncheckedStreamRef.init(raw:))
        }
        guard let activeStream = activeHandle?.raw else { return }
        FSEventStreamStop(activeStream)
        FSEventStreamInvalidate(activeStream)
        FSEventStreamRelease(activeStream)
    }

    /// 依据文件路径分类是否属于需要触发 Codex 遥测刷新的关键本地文件
    public static func classifyChange(atPath rawPath: String, codexDirPath: String) -> CodexFileChangeKind {
        let resolvedRoot = normalizePath(codexDirPath, resolveSymlinks: true)
        let standardRoot = normalizePath(codexDirPath, resolveSymlinks: false)
        return classifyChange(atPath: rawPath, resolvedRootPath: resolvedRoot, standardizedRootPath: standardRoot)
    }

    fileprivate func handleRawFSEventPaths(_ paths: [String]) {
        let collected = paths.reduce(into: CodexFileChangeKind()) { acc, path in
            acc.formUnion(
                Self.classifyChange(
                    atPath: path,
                    resolvedRootPath: resolvedRootPath,
                    standardizedRootPath: standardizedRootPath
                )
            )
        }
        guard !collected.isEmpty else { return }

        stateLock.withLock { state in
            guard state.stream != nil else { return }
            state.pendingKinds.formUnion(collected)
            state.debounceWorkItem?.cancel()
            let item = DispatchWorkItem { [weak self] in
                self?.flushPendingChanges()
            }
            state.debounceWorkItem = item
            queue.asyncAfter(deadline: .now() + debounceInterval, execute: item)
        }
    }

    private func flushPendingChanges() {
        let kindsToEmit: CodexFileChangeKind = stateLock.withLock { state in
            guard state.stream != nil else { return [] }
            let kinds = state.pendingKinds
            state.pendingKinds = []
            state.debounceWorkItem = nil
            return kinds
        }
        guard !kindsToEmit.isEmpty else { return }
        onChange(kindsToEmit)
    }

    private static func normalizePath(_ path: String, resolveSymlinks: Bool) -> String {
        let url = URL(fileURLWithPath: path)
        let normalized = resolveSymlinks
            ? url.resolvingSymlinksInPath().standardizedFileURL.path
            : url.standardizedFileURL.path
        return normalized.count > 1 && normalized.hasSuffix("/") ? String(normalized.dropLast()) : normalized
    }

    private static func classifyChange(
        atPath rawPath: String,
        resolvedRootPath: String,
        standardizedRootPath: String
    ) -> CodexFileChangeKind {
        let candidates = [normalizePath(rawPath, resolveSymlinks: true), normalizePath(rawPath, resolveSymlinks: false)]
        var relative: String?
        for root in [resolvedRootPath, standardizedRootPath] where !root.isEmpty {
            let prefix = root == "/" ? "/" : "\(root)/"
            if let hit = candidates.first(where: { $0.hasPrefix(prefix) }) {
                relative = String(hit.dropFirst(prefix.count))
                break
            }
        }
        guard let relative else { return [] }

        if relative == "state_5.sqlite" || relative == "state_5.sqlite-wal" || relative == "state_5.sqlite-shm" {
            return .stateDB
        }
        if relative.hasPrefix("sessions/") && relative.hasSuffix(".jsonl") {
            return .rollout
        }
        if relative == "models_cache.json"
            || relative == ".codex-global-state.sqlite"
            || relative == ".codex-global-state.sqlite-wal" {
            return .metadata
        }
        return []
    }
}
