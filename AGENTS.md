# AGENTS.md

本文件为在 **AgyPulse** 开源仓库中协同工作的 AI Agent 与开发者提供工程指南与行为规范。

## 项目定位

`AgyPulse` 是面向 Antigravity 2.0 打造的独立原生 macOS 浮窗伴随应用（Swift 6 / AppKit + SwiftUI）。它以**无焦点伴随层（`.nonactivatingPanel`）**停靠在当前活跃 Antigravity 窗口内：默认以 `42×42` 3D 透明液态水滴悬浮球贴边呈现，悬停或单击水滴直接展开 macOS 26+ 原生 `.clear` Liquid Glass 大面板，并提供贴合输入框的自定义状态条与 120Hz 阻尼弹簧跟随。

## 模块结构与依赖关系

```mermaid
flowchart TD
    APP["AgyPulse Executable<br/>(MenuBarExtra · 生命周期 · NSPanel 宿主 · Liquid Glass UI)"] --> CORE["AgyPulseCore Library<br/>(无 UI 可测试核心层 · 链接 libsqlite3)"]
    CORE --> MODELS["Models<br/>(OverlayStateMachine · DropletPreferences · ComposerStatusBar · DockAnchor)"]
    CORE --> DS["DesignSystem<br/>(SemanticTokens · DropletVisualTokens · AgyMotion)"]
    CORE --> ENGINE["Data<br/>(Protobuf/SQLite 只读解码 · LRU 缓存 · 会话感知 · LS 配额 · ModelCatalog)"]
    CORE --> WINDOW["Window<br/>(DockAnchorCalculator · WindowFollowSpringEngine · FloatingPointerPassthroughPolicy)"]
    TESTS["AgyPulseCoreTests<br/>(XCTest 全量单元测试)"] --> CORE
```

- `Sources/AgyPulseCore/`：所有核心算法、Protobuf/SQLite 只读解码器、状态机、水滴/状态条模型与布局求解、弹簧跟随引擎、穿透判定策略与设计 Token。严禁直接耦合 UI 副作用，确保无 UI 下跑通 `swift test`。
- `Sources/AgyPulse/`：macOS App 入口、MenuBarExtra、无焦点透明 `NSPanel` 控制器、`PanelSpringFollowAnimator`（120Hz `CADisplayLink`）、`LiquidGlassSurface`、`MiniDotView`、`PopoverHUDView`、`ComposerStatusBarView` 与设置窗口。
- `Tests/AgyPulseCoreTests/`：`AgyPulseCore` 单元测试集合。
- `scripts/build-app.ts`：通用 Release 编译、`.app` 组装、逐层签名与可选公证/appcast 脚本。
- `.agents/skills/agypulse-design-system/SKILL.md`：全界面视觉、双外观域隔离与配色联动规范。

## 常用开发与构建命令

```bash
# 调试构建（检查 Swift 6 严格并发安全）
swift build

# 运行全量单元测试（每次修改代码后必须执行）
swift test

# 执行严格静态代码检查（遵守 .swiftlint.yml）
swiftlint --strict

# 本地 Ad-hoc 打包 dist/AgyPulse.app（无需付费证书，不覆盖 /Applications）
bun scripts/build-app.ts --adhoc --no-install

# 使用指定代码签名证书打包并安装（证书身份亦可通过 AGYPULSE_SIGN_IDENTITY 传入）
bun scripts/build-app.ts --sign "<Signing Identity>"
```

## 编码与架构铁律

1. **语言约定**：
   - 仓内代码注释、调试日志与文档统一使用**简体中文**撰写。
2. **固定包络 `NSPanel`、内核级穿透与松手物理弹簧平移**：
   - 状态条与水滴的透明无边框 `NSPanel` 使用收起、展开静态两档包络。水滴收起档按单行提示或多行任务卡预留固定空间，同档内切换步骤不改变窗口尺寸。展开或显示浮卡前一次放大，收起动画完全结束后一次缩回，重开、隐藏或切换宿主须取消旧任务。切档保持状态条底缘和水滴屏幕中心不变，动画期间仍严禁逐帧改变窗口尺寸，通过 `FloatingPointerPassthroughPolicy` + 鼠标准确命中实时切换 `panel.ignoresMouseEvents`，确保空白区 100% 透传给下层窗口。
   - 宿主窗口拖动期间保持锚点原位不动，松手瞬间经 `PanelSpringFollowAnimator` 以 120Hz `CADisplayLink` 仅驱动 `panel.setFrameOrigin(...)` 播放二阶阻尼弹簧动画。
3. **macOS 26+ Liquid Glass 渲染铁律**：
   - 大尺寸表面、任务微条及 3D 水滴统一使用 `.glassEffect(.clear, ...)`，严禁对主面板使用 `.regular` 或垫实色背板。
   - 所有文字与内部 UI 必须放在 `.glassEffect` 修饰视图内部，禁止在 `.clear` 玻璃内嵌套第二层 `.glassEffect` 按钮或 `GlassEffectContainer`。
   - 外部投影必须通过 Even-Odd 中心挖空遮罩避开玻璃内部，防止中心泛灰。
4. **双外观域严格分离**：
   - 宿主伴随层（水滴、任务微条、展开大面板、状态条）只跟随 `resolvedDarkBackdrop`，绝不裸读系统 `@Environment(\.colorScheme)`；菜单栏控台与设置窗口外壳跟随 macOS 系统外观。详见 `.agents/skills/agypulse-design-system/SKILL.md`。
5. **相对锚点持久化（严禁存储屏幕绝对坐标）**：
   - 拖拽停靠位置以 `DockAnchorPosition { corner, dx, dy }` 形式持久化，兼容多显示器热插拔与窗口缩放。
6. **SQLite 只读与内存防爆**：
   - 对话数据库仅以只读模式打开并显式配置 `busy_timeout = 3000`；已完结步骤的 `step_payload` 只解码一次摘要写入有界 LRU 缓存（最多 5 个会话），严禁常驻大文本 Blob。
   - WAL 模式历史库缺失 `-shm` 且无非空 `-wal`（`-wal` 不存在或大小为 0）导致只读探针触发 `SQLITE_CANTOPEN (14)` 时，须统一通过 `SQLiteDatabaseHelper` 安全降级为 `SQLITE_OPEN_URI` + `?immutable=1`（存在非空 `-wal` 时严禁启用 `immutable=1`）。
7. **动态模型发现原则**：
   - 模型 ID 名称映射由运行时 Language Server `GetUserStatus` 与 `agy models` 动态填充，严禁在源码或测试中硬编码未公开内部模型代号或个人私密配置。
8. **消除重复代码与代码规范**：
   - 公共工具函数抽入 `AgyPulseCore` 共享复用，严格满足 `.swiftlint.yml` 长度与复杂度限制。
9. **Electron / Chromium 宿主 `AXManualAccessibility` 先激活后扫描（严禁鸡生蛋死锁）**：
   - Electron 应用正常启动（不带 `--force-renderer-accessibility`）时默认懒加载渲染层无障碍树；在未安装其他常驻辅助功能工具提前点亮 AX 树的干净 macOS 环境中，`AXWebArea` 不会自动暴露。
   - 所有扫描宿主 `AXWebArea` / `AXURL` / 输入框 / 内部弹窗的探针入口（`WindowGeometryProbe`、`ComposerGeometryProbe`、`HostInternalModalProbe` 等），**必须在遍历 `AXWebArea` 之前**主动调用 `WindowGeometryProbe.enableManualAccessibilityIfNeeded(appElement:pid:)` 写入 `AXManualAccessibility = true`，严禁等到发现空 `AXWebArea` 后才触发激活。
   - 激活状态须统一经 `ManualAccessibilityActivationGate`（有界 16 PID FIFO）门控：仅在 `AXUIElementSetAttributeValue` 返回 `.success` 时锁定该 PID，失败则按 1s 冷却允许重试，防止宿主冷启动未就绪或后补辅助功能权限时被永久跳过。
10. **桌面端主线程预算**：新增或修改功能时，能安全离开主线程的工作默认移到后台。文件与数据库读写、解析、同步跨进程查询及可独立完成的图像计算使用有界并发或独立串行队列。主线程保留必须由 AppKit 执行的操作、输入响应与界面状态提交。跨线程传递不可变快照，合并重复请求，窗口切换或销毁时取消任务并拒收过期结果。勿用继承主线程隔离的 `Task` 包装同步重活。涉及高频路径时，改动前后在相同场景采样并核对交互行为。

## 性能 Review 红线与必检清单

每次代码修改都要自查，每次 Review 都要给出性能结论。涉及 `Sources/` 必须逐项检查。非运行时改动须说明不适用的理由。

1. 禁止在主线程新增同步 AX 遍历、全量 SQLite 或磁盘扫描、重图像光栅化。继承 MainActor 的 Task 不能包装同步重活。后台任务须有界、合并重复请求、支持取消并拒收过期结果。
2. 禁止无界高频 Timer、常驻 30 Hz 热追踪和逐属性 AX 往返。优先使用 AXNodeSnapshot 批读，同类事件合并。核对空闲退避、交互唤醒、失焦、遮挡与多宿主隔离。
3. 隐藏、空态或折叠后无内容的浮窗和接收窗须 orderOut。仍有水滴或状态条的固定包络保留穿透。禁止无条件高频 order(.above, ...)、同尺寸重复定位或透明区无效重绘。检查 Dock 叠层。
4. 常驻栏与高频遥测区禁止逐位动画、无条件 60fps TimelineView 或 DisplayLink。@Published 和 Observable 按值去重、隔离依赖。宠物与特效应复用有界纹理，按状态降帧，静止停表。验证唤醒、转场、拖动与 120Hz 松手弹簧。
5. 保持只读 SQLite 与有界缓存，复核 WAL、截断、文件替换、跨日和重置。禁止无界扫描历史文件、逐库重复 stat、反复解码已完结步骤。非首屏扫描错峰。
6. 高频路径改动必须附同机、同显示配置、同宿主窗口与任务状态的前后实测。分别记录启动和稳态，提供样本时长、CPU%、Mach 发送消息/秒的均值和 P95、在屏窗口与至少 3 秒 sample 热点及主线程复核。可用系统 top 采集 CPU 与 MSGSENT 累计差值，按实际秒数换算，首帧不计。静置 CPU 争取低于 1%，上限 2%，发送低于 200 次/秒。普通伴随争取低于 3%～4%，上限 5%，发送低于 500 次/秒。多屏和 Dock 变更补做对应实测。无帧数据不得声称流畅度达标。

缺少性能 Review、命中红线、高频改动缺失同场景数据、超标或出现性能回归均阻塞放行。PR 只提交脱敏结果，不提交原始采样、用户内容和机器信息。
