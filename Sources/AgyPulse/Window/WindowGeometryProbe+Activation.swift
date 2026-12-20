import AgyPulseCore
import ApplicationServices
import os

extension WindowGeometryProbe {
    private static let manualAXActivationGate = OSAllocatedUnfairLock(initialState: ManualAccessibilityActivationGate())

    /// 并发探测时先占用冷却窗口，锁内绝不执行跨进程调用。
    private static func reserveActivation(pid: Int32, nowNs: UInt64) -> Bool {
        manualAXActivationGate.withLock { gate in
            guard gate.shouldAttemptActivation(for: pid, nowNs: nowNs) else { return false }
            gate.recordAttemptResult(pid: pid, succeeded: false, nowNs: nowNs)
            return true
        }
    }

    /// 确保宿主已开启无障碍树：支持手动 AX 或直接启用 Chromium `AXEnhancedUserInterface`
    @discardableResult
    static func enableManualAccessibility(
        appElement: AXUIElement,
        pid: pid_t,
        allowEnhancedUIFallback: Bool
    ) -> Bool {
        let pidValue = Int32(pid)
        let nowNs = DispatchTime.now().uptimeNanoseconds
        guard reserveActivation(pid: pidValue, nowNs: nowNs) else {
            return false
        }
        let err = AXUIElementSetAttributeValue(
            appElement,
            "AXManualAccessibility" as CFString,
            kCFBooleanTrue
        )
        var succeeded = err == .success
        if !succeeded && err == .attributeUnsupported && allowEnhancedUIFallback {
            succeeded = applyEnhancedUserInterface(appElement: appElement)
        }
        manualAXActivationGate.withLock { [succeeded] in $0.recordAttemptResult(pid: pidValue, succeeded: succeeded, nowNs: nowNs) }
        return succeeded
    }

    @discardableResult
    static func enableEnhancedUserInterface(appElement: AXUIElement, pid: pid_t) -> Bool {
        let pidValue = Int32(pid)
        let nowNs = DispatchTime.now().uptimeNanoseconds
        guard reserveActivation(pid: pidValue, nowNs: nowNs) else {
            return false
        }
        let succeeded = applyEnhancedUserInterface(appElement: appElement)
        manualAXActivationGate.withLock { [succeeded] in $0.recordAttemptResult(pid: pidValue, succeeded: succeeded, nowNs: nowNs) }
        return succeeded
    }

    private static func applyEnhancedUserInterface(appElement: AXUIElement) -> Bool {
        if readAXBoolAttribute(appElement, attribute: "AXEnhancedUserInterface") == true {
            return true
        }
        let err = AXUIElementSetAttributeValue(appElement, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
        return err == .success || readAXBoolAttribute(appElement, attribute: "AXEnhancedUserInterface") == true
    }

    @discardableResult
    static func enableManualAccessibilityIfNeeded(appElement: AXUIElement, pid: pid_t) -> Bool {
        enableManualAccessibility(appElement: appElement, pid: pid, allowEnhancedUIFallback: true)
    }
}
