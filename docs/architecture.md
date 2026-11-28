# AgyPulse 技术架构说明

本文档概述 AgyPulse 的模块分层、Liquid Glass 渲染约束、窗口穿透与物理弹簧跟随机制，以及本地数据只读协议。

---

## 1. 模块分层

```mermaid
flowchart TD
    APP["AgyPulse Executable<br/>(AppKit NSPanel · MenuBarExtra · SwiftUI Liquid Glass UI)"] --> CORE["AgyPulseCore Library<br/>(无 UI 纯 Swift 引擎 · libsqlite3)"]
    CORE --> MODELS["Models<br/>OverlayStateMachine · DropletPreferences<br/>ComposerStatusBar · SessionRecap"]
    CORE --> DS["DesignSystem<br/>SemanticTokens · DropletVisualTokens · AgyMotion"]
    CORE --> DATA["Data<br/>ProtobufWireDecoder · ConversationSQLiteReader<br/>ActiveSessionResolver · LanguageServerQuotaClient · ModelCatalog"]
    CORE --> WIN["Window<br/>DockAnchorCalculator · WindowFollowSpringEngine<br/>FloatingPointerPassthroughPolicy"]
    TESTS["AgyPulseCoreTests"] --> CORE
```

- **`AgyPulseCore`**：严禁引入 AppKit 窗口副作用，保证所有核心算法都能通过 `swift test` 脱离桌面独立回归。
- **`AgyPulse`**：负责 `MenuBarExtra`、无焦点 `.nonactivatingPanel` 悬浮宿主、120Hz `CADisplayLink` 弹簧平移、8×8 局部屏幕亮度采样与 SwiftUI 视图渲染。

---

## 2. 固定包络 `NSPanel` 与内核级鼠标穿透

- 伴随窗口采用固定大尺寸透明无边框 `NSPanel`，展开/收起面板与任务微条时**绝不调整 `NSWindow` 几何宽高**，避免 AppKit 窗口缩放引起卡顿与位置跳动。
- 通过 `FloatingPointerPassthroughPolicy` 实时计算当前可见交互热区（水滴、展开面板、桥接条与状态条）；指针落在透明空白区时实时切换 `panel.ignoresMouseEvents = true`，实现 100% 内核级透传。
- 宿主窗口拖动期间伴随层按兵不动，松手瞬间经 `WindowFollowSpringEngine` + `CADisplayLink` 仅驱动 `panel.setFrameOrigin(...)` 播放二阶欠阻尼弹簧追随。
- 拖拽水滴后的停靠位置仅以相对宿主四角的 `{ corner, dx, dy }` 持久化，自动适配窗口缩放与多屏切换。

---

## 3. macOS 26+ Liquid Glass 渲染要点

- **统一采用 `.glassEffect(.clear, ...)`**：主面板与水滴均使用 `.clear` 变体，避免 `.regular` 在大面积表面叠加高不透明雾层。
- **内部文字置入玻璃修饰层内部**：确保前景内容位于 `SDFLayer` 上方。
- **禁止嵌套双层 `.glassEffect`**：大面板内部子卡使用通透蚀刻凹槽（`liquidGlassWell`）实现层次对比。
- **Even-Odd 中心挖空外部阴影**：使用自定义挖空遮罩绘制外部投影，防止投影渗透到透明玻璃内部导致发灰。
- **双外观域隔离**：宿主伴随层随 `resolvedDarkBackdrop`（Antigravity 主题/采样）独立切换 `panel.appearance`；菜单栏控台与设置窗外壳跟随 macOS 系统外观。

---

## 4. 本地只读数据与动态模型目录

- 对话数据库位于本地 `~/.gemini/antigravity/conversations/*.db`，以只读模式打开并设置 `busy_timeout = 3000`。
- 已终态步骤的 Protobuf `step_payload` 仅解析一次摘要并存入最多 5 个会话的有界 LRU 缓存，严禁常驻大体积原始 Blob。
- 模型 ID 与可读名称映射由运行时 Language Server `GetUserStatus` 响应动态合并进 `ModelCatalog`，Recap 可用模型由 `agy models` 动态拉取缓存，不在代码中硬编码内部或未公开模型代号。
