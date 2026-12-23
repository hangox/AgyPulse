import Darwin
import Foundation

/// 零子进程系统级 Antigravity 磁盘写入与版本探针（基于 Darwin `PROC_UID_ONLY` 增量发现缓存 + `proc_pid_rusage`）
public final class SystemAntigravityProcessDiskProbe: AntigravityProcessDiskProbing, @unchecked Sendable {
    private struct DiscoveryContext {
        let needsDiscovery: Bool
        let knownMatched: [Int32: CachedProcessIdentity]
        let knownNonMatch: Set<Int32>
    }

    private struct CachedProcessIdentity {
        let path: String
        let roleName: String
    }

    private static let largeLogMinBytes: UInt64 = 50_000_000
    private static let largeLogActiveWindowSec: TimeInterval = 60.0
    private static let versionCacheTTLSec: TimeInterval = 60.0
    private static let discoveryIntervalSec: TimeInterval = 15.0
    private static let nonMatchResetIntervalSec: TimeInterval = 60.0

    private let shipItCacheDir: URL
    private let fallbackAppBundleURL: URL
    private let lock = NSLock()
    private var cachedHostVersion: (info: DiskWriteHostVersionInfo, fetchedAt: Date)?
    private var matchedPIDPaths: [Int32: CachedProcessIdentity] = [:]
    private var nonMatchingPIDs: Set<Int32> = []
    private var lastDiscoveryDate: Date?
    private var lastNonMatchPruneDate: Date?

    public init(
        shipItCacheDir: URL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Caches/com.google.antigravity.ShipIt", isDirectory: true),
        fallbackAppBundleURL: URL = URL(fileURLWithPath: "/Applications/Antigravity.app", isDirectory: true)
    ) {
        self.shipItCacheDir = shipItCacheDir
        self.fallbackAppBundleURL = fallbackAppBundleURL
    }

    public func sampleProcesses() -> [DiskWriteProcessSample] {
        let now = Date()
        let discoveryContext = loadDiscoveryContext(now: now)
        let activeTargets: [Int32: CachedProcessIdentity]
        if discoveryContext.needsDiscovery {
            activeTargets = refreshPIDDiscovery(
                knownMatched: discoveryContext.knownMatched,
                knownNonMatch: discoveryContext.knownNonMatch,
                now: now
            )
        } else {
            activeTargets = discoveryContext.knownMatched
        }

        var samples: [DiskWriteProcessSample] = []
        samples.reserveCapacity(activeTargets.count)
        var exitedPIDs: [Int32] = []
        for (pid, identity) in activeTargets {
            if let usage = Self.readProcessRusage(pid: pid) {
                samples.append(
                    DiskWriteProcessSample(
                        pid: pid,
                        roleName: identity.roleName,
                        executablePath: identity.path,
                        diskWrittenBytes: usage.ri_diskio_byteswritten,
                        logicalWrittenBytes: usage.ri_logical_writes
                    )
                )
            } else {
                exitedPIDs.append(pid)
            }
        }

        if !exitedPIDs.isEmpty {
            lock.lock()
            for pid in exitedPIDs { matchedPIDPaths.removeValue(forKey: pid) }
            lock.unlock()
        }
        return samples
    }

    private static func readProcessRusage(pid: Int32) -> rusage_info_v4? {
        var usage = rusage_info_v4()
        let ok = withUnsafeMutablePointer(to: &usage) { ptr in
            ptr.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { rptr in
                proc_pid_rusage(pid, RUSAGE_INFO_V4, rptr)
            }
        }
        return ok == 0 ? usage : nil
    }

    public func detectHostVersion(samplePaths: [String]) -> DiskWriteHostVersionInfo {
        let now = Date()
        lock.lock()
        if let cached = cachedHostVersion, now.timeIntervalSince(cached.fetchedAt) < Self.versionCacheTTLSec {
            lock.unlock()
            return cached.info
        }
        lock.unlock()

        let appBundleURL = Self.resolveAppBundleURL(from: samplePaths) ?? fallbackAppBundleURL
        let installedVersion = Self.readBundleShortVersion(at: appBundleURL)
        let stagedVersion = readStagedShipItVersion()
        let info = DiskWriteHostVersionInfo(
            installedVersion: installedVersion,
            isAffectedVersion: DiskWriteVersionMatcher.isKnownAffectedVersion(installedVersion),
            stagedUpdateVersion: stagedVersion,
            hasFixedUpdateReady: DiskWriteVersionMatcher.isFixedVersion(stagedVersion)
        )

        lock.lock()
        cachedHostVersion = (info, now)
        lock.unlock()
        return info
    }

    public func findSuspectLargeTaskLog(
        antigravityDir: URL,
        conversationId: String,
        now: Date
    ) -> DiskWriteLargeTaskLogInfo? {
        guard !conversationId.isEmpty else { return nil }
        let tasksDir = antigravityDir
            .appendingPathComponent("brain", isDirectory: true)
            .appendingPathComponent(conversationId, isDirectory: true)
            .appendingPathComponent(".system_generated", isDirectory: true)
            .appendingPathComponent("tasks", isDirectory: true)
        guard let entries = try? FileManager.default.contentsOfDirectory(atPath: tasksDir.path) else {
            return nil
        }

        let cutoffEpoch = now.timeIntervalSince1970 - Self.largeLogActiveWindowSec
        var best: DiskWriteLargeTaskLogInfo?
        for fileName in entries where fileName.hasSuffix(".log") {
            let filePath = tasksDir.appendingPathComponent(fileName, isDirectory: false).path
            guard let stat = FastFileStat.read(path: filePath),
                  stat.fileSize >= Self.largeLogMinBytes,
                  stat.mtimeSec >= cutoffEpoch else {
                continue
            }
            if best == nil || stat.fileSize > best!.sizeBytes {
                best = DiskWriteLargeTaskLogInfo(
                    fileName: fileName,
                    filePath: filePath,
                    sizeBytes: stat.fileSize,
                    modifiedAt: Date(timeIntervalSince1970: stat.mtimeSec)
                )
            }
        }
        return best
    }

    private func loadDiscoveryContext(now: Date) -> DiscoveryContext {
        lock.lock()
        defer { lock.unlock() }

        if let lastPrune = lastNonMatchPruneDate,
           now.timeIntervalSince(lastPrune) >= Self.nonMatchResetIntervalSec {
            nonMatchingPIDs.removeAll(keepingCapacity: true)
            lastNonMatchPruneDate = now
        } else if lastNonMatchPruneDate == nil {
            lastNonMatchPruneDate = now
        }

        let stale = lastDiscoveryDate.map { now.timeIntervalSince($0) >= Self.discoveryIntervalSec } ?? true
        return DiscoveryContext(
            needsDiscovery: stale,
            knownMatched: matchedPIDPaths,
            knownNonMatch: nonMatchingPIDs
        )
    }

    private func refreshPIDDiscovery(
        knownMatched: [Int32: CachedProcessIdentity],
        knownNonMatch: Set<Int32>,
        now: Date
    ) -> [Int32: CachedProcessIdentity] {
        let userPIDs = Self.listCurrentUserPIDs()
        guard !userPIDs.isEmpty else {
            lock.lock()
            matchedPIDPaths.removeAll()
            lastDiscoveryDate = now
            lock.unlock()
            return [:]
        }

        var nextMatched: [Int32: CachedProcessIdentity] = [:]
        var nextNonMatch = Set<Int32>(minimumCapacity: userPIDs.count)
        var pathBuffer = [UInt8](repeating: 0, count: Int(MAXPATHLEN) * 4)

        for pid in userPIDs where pid > 0 {
            if let match = knownMatched[pid] {
                nextMatched[pid] = match
                continue
            }
            if knownNonMatch.contains(pid) {
                nextNonMatch.insert(pid)
                continue
            }
            let pathLen = pathBuffer.withUnsafeMutableBytes { rawBuf -> Int32 in
                guard let base = rawBuf.baseAddress else { return 0 }
                return proc_pidpath(pid, base, UInt32(rawBuf.count))
            }
            guard pathLen > 0,
                  let path = String(bytes: pathBuffer.prefix(Int(pathLen)), encoding: .utf8) else {
                continue
            }
            if Self.isAntigravityProcessPath(path) {
                nextMatched[pid] = CachedProcessIdentity(
                    path: path,
                    roleName: Self.normalizeRoleName(forExecutablePath: path)
                )
            } else {
                nextNonMatch.insert(pid)
            }
        }

        lock.lock()
        matchedPIDPaths = nextMatched
        nonMatchingPIDs = nextNonMatch
        lastDiscoveryDate = now
        lock.unlock()
        return nextMatched
    }

}

extension SystemAntigravityProcessDiskProbe {
    private static func listCurrentUserPIDs() -> [Int32] {
        let uid = getuid()
        let neededBytes = proc_listpids(UInt32(PROC_UID_ONLY), uid, nil, 0)
        guard neededBytes > 0 else { return [] }
        let capacity = max(Int(neededBytes) / MemoryLayout<Int32>.stride + 64, 128)
        var pids = [Int32](repeating: 0, count: capacity)
        let bytesWritten = proc_listpids(
            UInt32(PROC_UID_ONLY),
            uid,
            &pids,
            Int32(pids.count * MemoryLayout<Int32>.stride)
        )
        guard bytesWritten > 0 else { return [] }
        let count = Int(bytesWritten) / MemoryLayout<Int32>.stride
        pids.removeLast(pids.count - count)
        return pids
    }

    static func isAntigravityProcessPath(_ path: String) -> Bool {
        path.contains("/Antigravity.app/")
            || (path.hasSuffix("/language_server") && (path.contains("antigravity") || path.contains("Antigravity")))
    }

    static func normalizeRoleName(forExecutablePath path: String) -> String {
        let lastComponent = URL(fileURLWithPath: path).lastPathComponent
        if lastComponent == "language_server" { return "language_server" }
        if lastComponent == "Antigravity" { return "Antigravity" }
        if lastComponent.hasPrefix("Antigravity Helper") { return "Antigravity Helper" }
        return lastComponent
    }

    static func resolveAppBundleURL(from samplePaths: [String]) -> URL? {
        for path in samplePaths {
            if let range = path.range(of: ".app/") {
                let bundlePath = String(path[..<range.upperBound].dropLast())
                return URL(fileURLWithPath: bundlePath, isDirectory: true)
            }
        }
        return nil
    }

    static func readBundleShortVersion(at appBundleURL: URL) -> String? {
        let plistURL = appBundleURL
            .appendingPathComponent("Contents", isDirectory: true)
            .appendingPathComponent("Info.plist", isDirectory: false)
        guard let data = try? Data(contentsOf: plistURL),
              let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            return nil
        }
        return dict["CFBundleShortVersionString"] as? String
    }

    private func readStagedShipItVersion() -> String? {
        let statePlist = shipItCacheDir.appendingPathComponent("ShipItState.plist", isDirectory: false)
        guard let data = try? Data(contentsOf: statePlist),
              let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let urlString = dict["updateBundleURL"] as? String,
              let bundleURL = URL(string: urlString),
              bundleURL.isFileURL else {
            return nil
        }
        return Self.readBundleShortVersion(at: bundleURL)
    }
}
