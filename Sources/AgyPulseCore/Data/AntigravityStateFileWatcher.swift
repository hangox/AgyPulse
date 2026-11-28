import CoreServices
import Foundation
import os

/// Antigravity 本地状态文件变更语义掩码
public struct AntigravityFileChangeKind: OptionSet, Sendable, Equatable {
    public let rawValue: Int

    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    /// annotations/<id>.pbtxt 变更（用户切换左侧会话列表触发）
    public static let annotation = AntigravityFileChangeKind(rawValue: 1 << 0)
    /// conversations/<id>.db / -wal / -shm 变更（新建会话、思考、工具运行与步骤落盘）
    public static let conversationDB = AntigravityFileChangeKind(rawValue: 1 << 1)
    /// antigravity_state.pbtxt 变更（发送消息前预选模型切换）
    public static let preselectedModel = AntigravityFileChangeKind(rawValue: 1 << 2)
    /// conversation_summaries.db / -wal / -shm 变更（会话摘要与标题更新）
    public static let summary = AntigravityFileChangeKind(rawValue: 1 << 3)
}

private final class FSEventsCallbackBox: @unchecked Sendable {
    weak var watcher: AntigravityStateFileWatcher?

    init(watcher: AntigravityStateFileWatcher) {
        self.watcher = watcher
    }
}

// swiftlint:disable:next function_parameter_count
private func fsEventsStreamCallback(
    _: ConstFSEventStreamRef,
    _ clientCallBackInfo: UnsafeMutableRawPointer?,
    _ numEvents: Int,
    _ eventPaths: UnsafeMutableRawPointer,
    _: UnsafePointer<FSEventStreamEventFlags>,
    _: UnsafePointer<FSEventStreamEventId>
) {
    guard numEvents > 0, let clientCallBackInfo else { return }
    let box = Unmanaged<FSEventsCallbackBox>.fromOpaque(clientCallBackInfo).takeUnretainedValue()
    guard let watcher = box.watcher else { return }
    let pathsArray = Unmanaged<CFArray>.fromOpaque(eventPaths).takeUnretainedValue()
    guard let paths = pathsArray as? [String] else { return }
    watcher.handleRawFSEventPaths(paths)
}

private func releaseFSEventsCallbackBox(_ info: UnsafeRawPointer?) {
    guard let info else { return }
    Unmanaged<FSEventsCallbackBox>.fromOpaque(info).release()
}

/// 基于 macOS 内核 FSEvents 的 Antigravity 本地数据目录实时监听与防抖合并器（零额外权限）
public final class AntigravityStateFileWatcher: @unchecked Sendable {
    private struct UncheckedStreamRef: @unchecked Sendable {
        let raw: FSEventStreamRef
    }

    private struct WatcherState: @unchecked Sendable {
        var stream: FSEventStreamRef?
        var pendingKinds: AntigravityFileChangeKind = []
        var debounceWorkItem: DispatchWorkItem?
    }

    public let antigravityDir: URL
    public let debounceInterval: TimeInterval

    private let resolvedRootPath: String
    private let standardizedRootPath: String
    private let onChange: @Sendable (AntigravityFileChangeKind) -> Void
    private let queue = DispatchQueue(label: "com.hangox.agypulse.fsevents", qos: .userInitiated)
    private let stateLock = OSAllocatedUnfairLock(initialState: WatcherState())

    public init(
        antigravityDir: URL,
        debounceInterval: TimeInterval = 0.15,
        onChange: @escaping @Sendable (AntigravityFileChangeKind) -> Void
    ) {
        self.antigravityDir = antigravityDir
        self.debounceInterval = max(0.01, debounceInterval)
        self.resolvedRootPath = Self.normalizePath(antigravityDir.path, resolveSymlinks: true)
        self.standardizedRootPath = Self.normalizePath(antigravityDir.path, resolveSymlinks: false)
        self.onChange = onChange
    }

    deinit {
        stop()
    }

    /// 启动内核级文件变更监听（幂等；若目录尚未创建则安全忽略）
    public func start() {
        let alreadyStarted = stateLock.withLock { $0.stream != nil }
        guard !alreadyStarted,
              FileManager.default.fileExists(atPath: antigravityDir.path) else {
            return
        }

        let box = FSEventsCallbackBox(watcher: self)
        let retainedBoxPtr = Unmanaged.passRetained(box).toOpaque()
        var context = FSEventStreamContext(
            version: 0,
            info: retainedBoxPtr,
            retain: nil,
            release: releaseFSEventsCallbackBox,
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
            fsEventsStreamCallback,
            &context,
            pathsToWatch,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            0.10,
            flags
        ) else {
            Unmanaged<FSEventsCallbackBox>.fromOpaque(retainedBoxPtr).release()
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

    /// 停止内核监听并释放 FSEventStream 资源（幂等）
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

    /// 依据原始文件路径判定其是否属于需要触发遥测刷新的 Antigravity 核心状态文件
    public static func classifyChange(
        atPath rawPath: String,
        antigravityDirPath: String
    ) -> AntigravityFileChangeKind {
        let resolvedRoot = normalizePath(antigravityDirPath, resolveSymlinks: true)
        let standardRoot = normalizePath(antigravityDirPath, resolveSymlinks: false)
        return classifyChange(
            atPath: rawPath,
            resolvedRootPath: resolvedRoot,
            standardizedRootPath: standardRoot
        )
    }

    fileprivate func handleRawFSEventPaths(_ paths: [String]) {
        let collectedKinds = paths.reduce(into: AntigravityFileChangeKind()) { result, path in
            result.formUnion(
                Self.classifyChange(
                    atPath: path,
                    resolvedRootPath: resolvedRootPath,
                    standardizedRootPath: standardizedRootPath
                )
            )
        }
        guard !collectedKinds.isEmpty else { return }

        stateLock.withLock { state in
            guard state.stream != nil else { return }
            state.pendingKinds.formUnion(collectedKinds)
            state.debounceWorkItem?.cancel()

            let workItem = DispatchWorkItem { [weak self] in
                self?.flushPendingChanges()
            }
            state.debounceWorkItem = workItem
            queue.asyncAfter(deadline: .now() + debounceInterval, execute: workItem)
        }
    }

    private func flushPendingChanges() {
        let kindsToEmit: AntigravityFileChangeKind = stateLock.withLock { state in
            guard state.stream != nil else { return [] }
            let kinds = state.pendingKinds
            state.pendingKinds = []
            state.debounceWorkItem = nil
            return kinds
        }
        guard !kindsToEmit.isEmpty else { return }
        onChange(kindsToEmit)
    }
}

private extension AntigravityStateFileWatcher {
    static func normalizePath(_ path: String, resolveSymlinks: Bool) -> String {
        let url = URL(fileURLWithPath: path)
        let normalized = resolveSymlinks
            ? url.resolvingSymlinksInPath().standardizedFileURL.path
            : url.standardizedFileURL.path
        if normalized.count > 1 && normalized.hasSuffix("/") {
            return String(normalized.dropLast())
        }
        return normalized
    }

    static func classifyChange(
        atPath rawPath: String,
        resolvedRootPath: String,
        standardizedRootPath: String
    ) -> AntigravityFileChangeKind {
        let candidateRoots = [resolvedRootPath, standardizedRootPath]
        let candidatePaths = [
            normalizePath(rawPath, resolveSymlinks: true),
            normalizePath(rawPath, resolveSymlinks: false),
        ]

        guard let relative = extractRelativePath(
            candidatePaths: candidatePaths,
            candidateRoots: candidateRoots
        ) else {
            return []
        }

        return classifyRelativePath(relative)
    }

    static func extractRelativePath(
        candidatePaths: [String],
        candidateRoots: [String]
    ) -> String? {
        for root in candidateRoots where !root.isEmpty {
            let prefix = root == "/" ? "/" : "\(root)/"
            for candidate in candidatePaths where candidate.hasPrefix(prefix) {
                return String(candidate.dropFirst(prefix.count))
            }
        }
        return nil
    }

    static func classifyRelativePath(_ relativePath: String) -> AntigravityFileChangeKind {
        if relativePath == "antigravity_state.pbtxt" {
            return .preselectedModel
        }
        if relativePath == "conversation_summaries.db"
            || relativePath == "conversation_summaries.db-wal"
            || relativePath == "conversation_summaries.db-shm" {
            return .summary
        }
        if relativePath.hasPrefix("annotations/") {
            let fileName = String(relativePath.dropFirst("annotations/".count))
            guard !fileName.contains("/"), fileName.hasSuffix(".pbtxt") else { return [] }
            let convId = String(fileName.dropLast(".pbtxt".count))
            return ConversationSQLiteReader.isValidConversationId(convId) ? .annotation : []
        }
        if relativePath.hasPrefix("conversations/") {
            let fileName = String(relativePath.dropFirst("conversations/".count))
            guard !fileName.contains("/") else { return [] }
            guard let convId = extractConversationIdFromDBFileName(fileName) else { return [] }
            return ConversationSQLiteReader.isValidConversationId(convId) ? .conversationDB : []
        }
        return []
    }

    static func extractConversationIdFromDBFileName(_ fileName: String) -> String? {
        let suffixes = [".db-wal", ".db-shm", ".db"]
        for suffix in suffixes where fileName.hasSuffix(suffix) {
            return String(fileName.dropLast(suffix.count))
        }
        return nil
    }
}
