import AgyPulseCore
import AppKit

/// 仅在当前进程中生效，退出后自动恢复。弱引用避免诊断工具延长浮窗寿命。
@MainActor
final class OverlayPerformance: NSObject {
    static let shared = OverlayPerformance()
    let roofs = NSHashTable<PetRoofCALayerView>.weakObjects()
    let corners = NSHashTable<CornerPetStageView>.weakObjects()
    private(set) var roofPaused = false
    private(set) var cornerPaused = false
    private(set) var hoverPaused = false
    private var timer: Timer?
    private var lastSample = 0.0
    private var counts = Counts()
    private weak var summary: NSMenuItem?
    private var latest = ""

    struct Counts {
        var roof = 0
        var corner = 0
        var hits = 0
        var misses = 0
        var layouts = 0

        func report(seconds: Double) -> String {
            let total = hits + misses
            let ratio = total == 0 ? "—" : "\(Int((100 * Double(hits) / Double(total)).rounded()))%"
            let rates = [roof, corner, layouts].map { String(format: "%.1f", Double($0) / max(0.001, seconds)) }
            return L10n.tr("小宠 \(rates[0])/秒 · 大宠 \(rates[1])/秒 · 定位 \(rates[2])/秒 · 缓存 \(ratio)",
                           en: "Roof \(rates[0])/s · Corner \(rates[1])/s · Layout \(rates[2])/s · Cache \(ratio)")
        }
    }

    func record(_ key: WritableKeyPath<Counts, Int>) {
        if timer != nil { counts[keyPath: key] += 1 }
    }

    func makeItem() -> NSMenuItem {
        let root = NSMenuItem(title: L10n.tr("性能诊断", en: "Performance"), action: nil, keyEquivalent: "")
        let menu = NSMenu()
        let choices = [
            (L10n.tr("暂停全部桌宠动画", en: "Pause all pets"), roofPaused && cornerPaused),
            (L10n.tr("暂停状态条小宠", en: "Pause roof pets"), roofPaused),
            (L10n.tr("暂停角落大宠", en: "Pause corner pets"), cornerPaused),
            (L10n.tr("暂停宠物跟随和悬停反应", en: "Pause pet tracking and hover"), hoverPaused),
            (L10n.tr("每秒统计", en: "Live statistics"), timer != nil)
        ]
        for (tag, choice) in choices.enumerated() {
            let item = menu.addItem(withTitle: choice.0, action: #selector(toggle(_:)), keyEquivalent: "")
            item.tag = tag
            item.target = self
            item.state = choice.1 ? .on : .off
        }
        if timer != nil {
            menu.addItem(.separator())
            summary = menu.addItem(withTitle: latest, action: nil, keyEquivalent: "")
        }
        root.submenu = menu
        return root
    }

    @objc private func toggle(_ sender: NSMenuItem) {
        switch sender.tag {
        case 0: setPaused(roof: !(roofPaused && cornerPaused), corner: !(roofPaused && cornerPaused))
        case 1: setPaused(roof: !roofPaused, corner: cornerPaused)
        case 2: setPaused(roof: roofPaused, corner: !cornerPaused)
        case 3:
            hoverPaused.toggle()
            for roof in roofs.allObjects {
                roof.isPointerInsidePet = false
                roof.hoveredSwarmMemberName = nil
            }
        case 4: toggleStatistics()
        default: break
        }
    }

    func setPaused(roof: Bool, corner: Bool) {
        if roofPaused != roof {
            roofPaused = roof
            for view in roofs.allObjects { view.updateTimerAndRenderIfNeeded() }
        }
        if cornerPaused != corner {
            cornerPaused = corner
            for view in corners.allObjects { view.syncDisplayLinkState() }
        }
    }

    private func toggleStatistics() {
        if let timer {
            timer.invalidate()
            self.timer = nil
            return
        }
        counts = Counts()
        latest = L10n.tr("正在采样…", en: "Sampling…")
        lastSample = ProcessInfo.processInfo.systemUptime
        let sample = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.publish() }
        }
        timer = sample
        RunLoop.main.add(sample, forMode: .common)
    }

    private func publish() {
        let now = ProcessInfo.processInfo.systemUptime
        latest = counts.report(seconds: now - lastSample)
        summary?.title = latest
        lastSample = now
        counts = Counts()
    }
}
