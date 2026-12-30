import AgyPulseCore
import AppKit
import Foundation

/// 后台 SSD 写入采样任务节流与单飞句柄（避免占用 OverlayViewModel 主类体行数）
@MainActor
final class DiskWritePollRuntime {
    var task: Task<Void, Never>?
    var lastDispatchUptime: TimeInterval = 0

    func reset() {
        task?.cancel()
        task = nil
        lastDispatchUptime = 0
    }
}

/// SSD 异常写入在 OverlayViewModel 中的聚合响应式状态容器
public struct DiskWriteAlertRuntimeState: Equatable, Sendable {
    public var summary: DiskWriteAlertSummary = .empty
    public var previewSummary: DiskWriteAlertSummary?
    public var isCardExpandedInHUD: Bool = false
    public var dismissedPopupLevel: DiskWriteAlertLevel?
}

/// OverlayViewModel 的 Antigravity SSD 异常高频写入监控、水滴弹窗控制、大面板明细与预览扩展
public extension OverlayViewModel {
    var diskWriteSummary: DiskWriteAlertSummary { diskWriteAlertState.summary }
    var diskWritePreviewSummary: DiskWriteAlertSummary? { diskWriteAlertState.previewSummary }
    var isDiskWriteCardExpandedInHUD: Bool { diskWriteAlertState.isCardExpandedInHUD }

    /// 当前生效的磁盘写入监测汇总（设置页预览优先于真实进程采样）
    var effectiveDiskWriteSummary: DiskWriteAlertSummary {
        diskWriteAlertState.previewSummary ?? diskWriteAlertState.summary
    }

    /// 是否应当在水滴上方弹出磁盘异常写入警示卡（关闭水滴常驻时仅预览态允许；展开大面板、同级已处理或冷却中时不弹）
    var shouldShowDropletDiskWritePopup: Bool {
        let active = effectiveDiskWriteSummary
        guard isUnified || dropletPreferences.showDroplet || diskWriteAlertState.previewSummary != nil,
              isUnified || !stateMachine.isExpanded,
              active.shouldShowDropletPopup else {
            return false
        }
        return diskWriteAlertState.dismissedPopupLevel != active.level
    }

    /// 点击水滴上方警示卡「查看详情」：记录同级不再复弹、默认展开大面板内明细并打开大面板
    func openDiskWriteDetailsFromDropletPopup() {
        let active = effectiveDiskWriteSummary
        if active.level >= .warning {
            diskWriteAlertState.dismissedPopupLevel = active.level
        }
        diskWriteAlertState.isCardExpandedInHUD = true
        expandDetails()
    }

    /// 点击「忽略 30 分钟」：预览态直接退出预览，真实态对当前级别进入 30 分钟冷却
    func snoozeDiskWriteAlert() {
        if diskWriteAlertState.previewSummary != nil {
            clearDiskWriteAlertPreview()
            return
        }
        diskWriteAlertState.summary = diskWriteMonitor.snoozeCurrentAlert()
    }

    /// 切换大面板内磁盘写入守护卡的展开/收起状态
    func toggleDiskWriteCardExpandedInHUD() {
        diskWriteAlertState.isCardExpandedInHUD.toggle()
    }

    /// 在 Finder 中定位高危任务大日志（无明确单文件时打开宿主 brain 目录）
    func revealSuspectDiskWriteLogInFinder() {
        if let path = effectiveDiskWriteSummary.suspectLog?.filePath,
           FileManager.default.fileExists(atPath: path) {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
            return
        }
        let brainDir = telemetryService.sqliteReader.antigravityDir.appendingPathComponent("brain", isDirectory: true)
        NSWorkspace.shared.open(brainDir)
    }

    /// 切换是否启用 SSD 异常写入监控与弹窗提醒
    func setDiskWriteAlertEnabled(_ enabled: Bool) {
        guard dropletPreferences.diskWriteAlertEnabled != enabled else { return }
        dropletPreferences.diskWriteAlertEnabled = enabled
        preferencesStore.save(dropletPreferences)
        if !enabled {
            diskWritePollRuntime.reset()
            diskWriteMonitor.resetState()
            if diskWriteAlertState.summary != .empty {
                diskWriteAlertState.summary = .empty
            }
            diskWriteAlertState.isCardExpandedInHUD = false
            diskWriteAlertState.dismissedPopupLevel = nil
        } else {
            diskWritePollRuntime.lastDispatchUptime = 0
            pollDiskWriteMonitorIfNeeded()
        }
    }

    /// 更新磁盘异常写入预警红线（MB/s）
    func setDiskWriteWarningRateMBps(_ rateMBps: Int) {
        let clamped = DropletDisplayPreferences.clampDiskWriteWarningRateMBps(rateMBps)
        guard dropletPreferences.diskWriteWarningRateMBps != clamped else { return }
        dropletPreferences.diskWriteWarningRateMBps = clamped
        preferencesStore.save(dropletPreferences)
        diskWritePollRuntime.lastDispatchUptime = 0
        pollDiskWriteMonitorIfNeeded()
    }

    /// 从设置页或调试参数触发水滴上方 SSD 异常写入警示卡预览（完全脱敏且不污染真实采样）
    func presentDiskWriteAlertPreview(level: DiskWriteAlertLevel) {
        let targetLevel: DiskWriteAlertLevel = (level == .critical) ? .critical : .warning
        diskWriteAlertState.dismissedPopupLevel = nil
        diskWriteAlertState.previewSummary = Self.makeDiskWritePreviewSummary(level: targetLevel)
        diskWriteAlertState.isCardExpandedInHUD = true
        setManuallyHidden(false)
        if isUnified { dismissAllStatusBarDrawers(); return }
        if stateMachine.isExpanded {
            collapsePanel()
        }
    }

    /// 清除设置页触发的 SSD 异常写入预览态，恢复真实监控数据
    func clearDiskWriteAlertPreview() {
        diskWriteAlertState.previewSummary = nil
        diskWriteAlertState.dismissedPopupLevel = nil
        pollDiskWriteMonitorIfNeeded()
    }
}

extension OverlayViewModel {
    /// 随遥测周期在后台 utility 队列单飞采样 Antigravity 进程组磁盘写入量（零主线程阻塞、稳态零重绘）
    func pollDiskWriteMonitorIfNeeded() {
        guard dropletPreferences.diskWriteAlertEnabled else {
            diskWritePollRuntime.reset()
            if diskWriteAlertState.summary != .empty {
                diskWriteMonitor.resetState()
                diskWriteAlertState.summary = .empty
                diskWriteAlertState.isCardExpandedInHUD = false
                diskWriteAlertState.dismissedPopupLevel = nil
            }
            return
        }

        guard diskWritePollRuntime.task == nil else { return }
        let nowUptime = ProcessInfo.processInfo.systemUptime
        if diskWritePollRuntime.lastDispatchUptime > 0
            && (nowUptime - diskWritePollRuntime.lastDispatchUptime) < 3.0 {
            return
        }
        diskWritePollRuntime.lastDispatchUptime = nowUptime

        let config = dropletPreferences.diskWriteAlertConfig
        let antigravityDir = telemetryService.sqliteReader.antigravityDir
        let conversationId = snapshot.conversationId
        let monitor = diskWriteMonitor

        diskWritePollRuntime.task = Task.detached(priority: .utility) { [weak self, monitor] in
            let nextSummary = monitor.pollIfNeeded(
                config: config,
                antigravityDir: antigravityDir,
                conversationId: conversationId
            )
            await MainActor.run {
                guard let self else { return }
                self.diskWritePollRuntime.task = nil
                guard !Task.isCancelled, self.dropletPreferences.diskWriteAlertEnabled else { return }
                self.applyPolledDiskWriteSummary(nextSummary)
            }
        }
    }

    private func applyPolledDiskWriteSummary(_ nextSummary: DiskWriteAlertSummary) {
        // 正常态(.none)归约为 .empty，消除稳态下每 3 秒一次的无效 SwiftUI 状态变更重绘
        let uiSummary: DiskWriteAlertSummary = nextSummary.level == .none ? .empty : nextSummary
        let prevLevel = diskWriteAlertState.summary.level
        if diskWriteAlertState.summary != uiSummary {
            diskWriteAlertState.summary = uiSummary
        }
        if isUnified && diskWritePreviewSummary != nil { return }
        if prevLevel == .none && uiSummary.level >= .warning {
            diskWriteAlertState.isCardExpandedInHUD = true
        } else if uiSummary.level == .none,
                  diskWriteAlertState.isCardExpandedInHUD || diskWriteAlertState.dismissedPopupLevel != nil {
            diskWriteAlertState.isCardExpandedInHUD = false
            diskWriteAlertState.dismissedPopupLevel = nil
        }
    }

    /// 将 SSD 异常写入告警等级叠加到水滴外环颜色上，仅向上升级、不降级原有上下文/安检告警
    func applyingDiskWriteSeverityIfNeeded(to base: MiniDotRingDisplay) -> MiniDotRingDisplay {
        let active = effectiveDiskWriteSummary
        guard active.shouldShowDropletPopup else { return base }
        let targetSeverity: ContextRingSeverity
        switch active.level {
        case .critical:
            targetSeverity = .critical
        case .warning:
            targetSeverity = base.severity == .critical ? .critical : .elevated
        case .none:
            return base
        }
        guard targetSeverity != base.severity else { return base }
        return MiniDotRingDisplay(
            contextRatio: base.contextRatio,
            contextCapTokens: base.contextCapTokens,
            severity: targetSeverity,
            primaryText: base.primaryText,
            unitText: base.unitText,
            activityState: base.activityState,
            isAnimatedPulse: base.isAnimatedPulse
        )
    }

    static func makeDiskWritePreviewSummary(level: DiskWriteAlertLevel) -> DiskWriteAlertSummary {
        level == .critical ? makeCriticalDiskWritePreview() : makeWarningDiskWritePreview()
    }

    private static func makeCriticalDiskWritePreview() -> DiskWriteAlertSummary {
        let hostVersion = DiskWriteHostVersionInfo(
            installedVersion: "2.41.0",
            isAffectedVersion: true,
            stagedUpdateVersion: "2.41.1",
            hasFixedUpdateReady: true
        )
        let processes = [
            DiskWriteProcessSample(
                pid: 41766,
                roleName: "language_server",
                executablePath: "/Applications/Antigravity.app/Contents/Resources/bin/language_server",
                diskWrittenBytes: 11_800_000_000,
                logicalWrittenBytes: 12_900_000_000,
                diskWriteRateBps: 164_000_000,
                logicalWriteRateBps: 182_000_000
            ),
            DiskWriteProcessSample(
                pid: 41417,
                roleName: "Antigravity",
                executablePath: "/Applications/Antigravity.app/Contents/MacOS/Antigravity",
                diskWrittenBytes: 2_400_000_000,
                logicalWrittenBytes: 2_900_000_000,
                diskWriteRateBps: 22_000_000,
                logicalWriteRateBps: 26_000_000
            ),
        ]
        let suspectLog = DiskWriteLargeTaskLogInfo(
            fileName: "task-21.log",
            filePath: "/Users/example/.gemini/antigravity/brain/demo/.system_generated/tasks/task-21.log",
            sizeBytes: 1_710_000_000,
            modifiedAt: Date()
        )
        return DiskWriteAlertSummary(
            level: .critical,
            currentRateBps: 186_000_000,
            logicalRateBps: 208_000_000,
            peakRateBps: 214_000_000,
            totalDiskWrittenBytes: 14_200_000_000,
            totalLogicalWrittenBytes: 15_800_000_000,
            sustainedSec: 42,
            topProcesses: processes,
            hostVersion: hostVersion,
            suspectLog: suspectLog,
            isSnoozed: false,
            isPreview: true
        )
    }

    private static func makeWarningDiskWritePreview() -> DiskWriteAlertSummary {
        let hostVersion = DiskWriteHostVersionInfo(
            installedVersion: "2.41.0",
            isAffectedVersion: true,
            stagedUpdateVersion: nil,
            hasFixedUpdateReady: false
        )
        let processes = [
            DiskWriteProcessSample(
                pid: 41766,
                roleName: "language_server",
                executablePath: "/Applications/Antigravity.app/Contents/Resources/bin/language_server",
                diskWrittenBytes: 3_620_000_000,
                logicalWrittenBytes: 4_180_000_000,
                diskWriteRateBps: 24_100_000,
                logicalWriteRateBps: 29_500_000
            ),
            DiskWriteProcessSample(
                pid: 41417,
                roleName: "Antigravity",
                executablePath: "/Applications/Antigravity.app/Contents/MacOS/Antigravity",
                diskWrittenBytes: 1_200_000_000,
                logicalWrittenBytes: 1_450_000_000,
                diskWriteRateBps: 4_400_000,
                logicalWriteRateBps: 5_200_000
            ),
        ]
        return DiskWriteAlertSummary(
            level: .warning,
            currentRateBps: 28_500_000,
            logicalRateBps: 34_700_000,
            peakRateBps: 32_200_000,
            totalDiskWrittenBytes: 4_820_000_000,
            totalLogicalWrittenBytes: 5_630_000_000,
            sustainedSec: 18,
            topProcesses: processes,
            hostVersion: hostVersion,
            suspectLog: nil,
            isSnoozed: false,
            isPreview: true
        )
    }
}
