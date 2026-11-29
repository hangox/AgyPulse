import CoreGraphics
import Foundation

/// 当前进程作为拖拽目标提供给 macOS「系统设置 -> 辅助功能」列表时的可用状态
public enum AppBundleDragTarget: Equatable, Sendable {
    /// 标准 `.app` 应用包路径，可直接拖拽至系统设置列表
    case draggable(bundleURL: URL, displayName: String)
    /// 命令行或裸二进制运行环境（非 `.app` 包或路径不存在），降级提示用户运行打包后的 `.app`
    case unavailableInDevMode(reason: String)

    /// 可拖拽时的 `.app` 文件地址；不可用时为 nil
    public var bundleURL: URL? {
        guard case .draggable(let url, _) = self else { return nil }
        return url
    }

    /// 对外展示的包名（不可用时返回默认名称）
    public var displayName: String {
        switch self {
        case .draggable(_, let name):
            return name
        case .unavailableInDevMode:
            return "AgyPulse.app"
        }
    }
}

/// 引导伴随卡相对「系统设置」窗口的停靠方位
public enum SystemSettingsDockSide: Equatable, Sendable {
    /// 停靠在「系统设置」右侧，箭头指向左
    case right
    /// 停靠在「系统设置」左侧，箭头指向右
    case left
    /// 未检测到「系统设置」窗口时的悬浮兜底位置
    case floatingFallback
}

/// 需要通过「系统设置 -> 隐私与安全性」引导开启的系统权限类型
public enum SystemPermissionKind: Equatable, Sendable {
    /// 窗口跟随与会话同步（macOS 27 起称「设备控制和数据访问」，旧版称「辅助功能」）
    case accessibility
    /// 水滴背景自动反色（macOS 14+ 称「录屏与系统录音」）
    case screenCapture
}

/// 引导伴随卡的目标位置与停靠方位
public struct GuideWindowDockPlacement: Equatable, Sendable {
    public let origin: CGPoint
    public let side: SystemSettingsDockSide

    public init(origin: CGPoint, side: SystemSettingsDockSide) {
        self.origin = origin
        self.side = side
    }
}

/// 辅助功能与录屏权限拖拽授权所需的纯函数评估与置顶向导定位计算器（无 UI 依赖，100% 可单测）
public enum AccessibilityGrantEvaluator {
    /// 调试模式提示文案
    public static var devModeUnavailableReason: String {
        L10n.tr(
            "当前为命令行调试模式，请先运行打包后的 AgyPulse.app 以使用图标拖拽授权",
            en: "Running in CLI debug mode. Launch the packaged AgyPulse.app to drag its icon for permission."
        )
    }

    /// 签名更新后 TCC 残影自救提示文案
    public static var staleEntryRecoveryHint: String {
        L10n.tr(
            "已开启仍未生效？先点“−”移除再拖入",
            en: "Enabled but not working? Click “−” to remove, then drag it back in."
        )
    }

    /// 录屏与系统录音权限异常自救提示文案
    public static var screenCaptureRecoveryHint: String {
        L10n.tr(
            "开启后如仍未生效，请点“−”移除重拖或重启应用",
            en: "If it still doesn't take effect, click “−” to remove and re-add or restart the app."
        )
    }

    /// 根据权限类型与 macOS 主版本号返回对应系统隐私面板标题
    public static func systemPrivacyPaneTitle(
        for kind: SystemPermissionKind = .accessibility,
        macOSMajorVersion: Int = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
    ) -> String {
        switch kind {
        case .accessibility:
            return macOSMajorVersion >= 27
                ? L10n.tr("设备控制和数据访问", en: "Device Control & Data Access")
                : L10n.tr("辅助功能", en: "Accessibility")
        case .screenCapture:
            return macOSMajorVersion >= 14
                ? L10n.tr("录屏与系统录音", en: "Screen & System Audio Recording")
                : L10n.tr("屏幕录制", en: "Screen Recording")
        }
    }

    /// 根据权限类型返回伴随卡底部异常自救提示
    public static func recoveryHint(for kind: SystemPermissionKind) -> String {
        switch kind {
        case .accessibility:
            return staleEntryRecoveryHint
        case .screenCapture:
            return screenCaptureRecoveryHint
        }
    }

    /// 根据权限类型返回伴随卡授权生效后的完成态说明
    public static func grantedSubtitle(for kind: SystemPermissionKind) -> String {
        switch kind {
        case .accessibility:
            return L10n.tr("窗口跟随与会话同步已就绪", en: "Window tracking and session sync ready")
        case .screenCapture:
            return L10n.tr("水滴背景自动反色已就绪", en: "Auto backdrop contrast ready")
        }
    }

    /// 根据伴随卡相对系统设置的停靠方位生成主引导文案
    public static func dockPrimaryHint(for side: SystemSettingsDockSide) -> String {
        switch side {
        case .right:
            return L10n.tr("在左侧列表开启", en: "Enable in the left list")
        case .left:
            return L10n.tr("在右侧列表开启", en: "Enable in the right list")
        case .floatingFallback:
            return L10n.tr("在系统设置中开启", en: "Enable in System Settings")
        }
    }

    /// 根据当前运行载体状态生成伴随卡副引导文案
    public static func dockSecondaryHint(for target: AppBundleDragTarget) -> String {
        switch target {
        case .unavailableInDevMode:
            return L10n.tr("请通过 AgyPulse.app 运行", en: "Please run via AgyPulse.app")
        case .draggable:
            return L10n.tr("未显示时可拖入图标", en: "Drag the icon in if unlisted")
        }
    }

    /// 校验当前运行载体是否满足跨窗拖拽 `.app` 进系统设置列表的条件
    public static func resolveDragTarget(
        bundleURL: URL,
        bundleIdentifier: String?,
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> AppBundleDragTarget {
        let isValidBundle = LaunchAtLoginEvaluator.isValidAppBundle(
            bundleURL: bundleURL,
            bundleIdentifier: bundleIdentifier
        )
        guard isValidBundle, fileExists(bundleURL.path) else {
            return .unavailableInDevMode(reason: devModeUnavailableReason)
        }
        return .draggable(
            bundleURL: bundleURL,
            displayName: bundleURL.lastPathComponent
        )
    }

    /// 计算紧贴「系统设置」侧边停靠的目标位置（优先右侧，放不下时自动翻转至左侧，未找到系统设置时退回兜底位置）
    public static func resolveDockedPlacement(
        windowSize: CGSize,
        settingsFrameCocoa: CGRect?,
        visibleScreenFrame: CGRect,
        gap: CGFloat = 12
    ) -> GuideWindowDockPlacement {
        guard let settingsFrame = settingsFrameCocoa else {
            return GuideWindowDockPlacement(
                origin: preferredGuideWindowOrigin(
                    windowSize: windowSize,
                    visibleScreenFrame: visibleScreenFrame
                ),
                side: .floatingFallback
            )
        }

        let preferredY = settingsFrame.maxY - windowSize.height - 96
        let clampedY = clampCoordinate(
            preferred: preferredY,
            spanStart: visibleScreenFrame.minY,
            spanEnd: visibleScreenFrame.maxY,
            length: windowSize.height,
            margin: 12
        )

        let edgeMargin: CGFloat = 8
        let rightX = settingsFrame.maxX + gap
        if rightX + windowSize.width <= visibleScreenFrame.maxX - edgeMargin {
            return GuideWindowDockPlacement(
                origin: CGPoint(x: rightX, y: clampedY),
                side: .right
            )
        }

        let leftX = settingsFrame.minX - gap - windowSize.width
        if leftX >= visibleScreenFrame.minX + edgeMargin {
            return GuideWindowDockPlacement(
                origin: CGPoint(x: leftX, y: clampedY),
                side: .left
            )
        }

        let rightSpace = visibleScreenFrame.maxX - settingsFrame.maxX
        let leftSpace = settingsFrame.minX - visibleScreenFrame.minX
        let side: SystemSettingsDockSide = rightSpace >= leftSpace ? .right : .left
        let desiredX = side == .right ? rightX : leftX
        let clampedX = clampCoordinate(
            preferred: desiredX,
            spanStart: visibleScreenFrame.minX,
            spanEnd: visibleScreenFrame.maxX,
            length: windowSize.width,
            margin: edgeMargin
        )
        return GuideWindowDockPlacement(
            origin: CGPoint(x: clampedX, y: clampedY),
            side: side
        )
    }

    /// 计算置顶引导窗在可见屏幕内的建议坐标：默认居中偏左以便为右侧「系统设置」留出拖放空间
    public static func preferredGuideWindowOrigin(
        windowSize: CGSize,
        visibleScreenFrame: CGRect,
        horizontalOffset: CGFloat = 260
    ) -> CGPoint {
        let centeredX = visibleScreenFrame.midX - (windowSize.width / 2)
        let desiredX = centeredX - horizontalOffset
        let centeredY = visibleScreenFrame.midY - (windowSize.height / 2)

        let clampedX = clampCoordinate(
            preferred: desiredX,
            spanStart: visibleScreenFrame.minX,
            spanEnd: visibleScreenFrame.maxX,
            length: windowSize.width,
            margin: 24
        )
        let clampedY = clampCoordinate(
            preferred: centeredY,
            spanStart: visibleScreenFrame.minY,
            spanEnd: visibleScreenFrame.maxY,
            length: windowSize.height,
            margin: 24
        )
        return CGPoint(x: clampedX, y: clampedY)
    }

    private static func clampCoordinate(
        preferred: CGFloat,
        spanStart: CGFloat,
        spanEnd: CGFloat,
        length: CGFloat,
        margin: CGFloat
    ) -> CGFloat {
        let safeMin = spanStart + margin
        let safeMax = spanEnd - length - margin
        if safeMin <= safeMax {
            return min(max(preferred, safeMin), safeMax)
        }
        let tightMin = spanStart
        let tightMax = max(tightMin, spanEnd - length)
        let centered = spanStart + ((spanEnd - spanStart - length) / 2)
        return min(max(centered, tightMin), tightMax)
    }
}
