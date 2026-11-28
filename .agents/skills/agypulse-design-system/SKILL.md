---
name: agypulse-design-system
description: AgyPulse 全界面视觉与配色设计系统规范。当修改 AgyPulse 配色、深浅色、Liquid Glass 材质、3D 水滴、工作态任务微条、展开大面板、设置窗口预览或顶部菜单栏控台，或新增 UI 状态与组件时自动启用，提供双外观域隔离规则、App Icon 同源色彩母本与 4 界面全触点联动核对清单。
---

# AgyPulse 设计系统与全界面配色联动规范

防止「改了大面板漏改水滴」「浅色系统配黑色 Antigravity 时弹窗泛白」「黑底白字或荧光色刺眼突兀」的系统化设计约束。

---

## 一、双外观域严格分离铁律（改前必先定域）

AgyPulse 的 4 个界面按**实际附着宿主**划分为两个完全独立的视觉外观域，禁止混用：

| 归属域 | 覆盖界面 | 外观决定源 | 强制工程要求 |
|---|---|---|---|
| **域 A：Antigravity 宿主伴随层** | 1. **3D 水滴悬浮球**（`MiniDotView`）<br>2. **工作态任务微条**（`DropletTaskHintPillView`）<br>3. **展开详情大面板**（`PopoverHUDView` 含 4 子卡、Toast、尺寸手柄、悬浮右键及会话下拉菜单） | **只跟随 `resolvedDarkBackdrop`**（即 Antigravity 宿主主题 / 局部画面采样 / 用户右键强制外观），**绝不跟随 macOS 系统外观** | 1. 随 `resolvedDarkBackdrop` 同步设置 `FloatingCompanionPanel.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)`，避免「浅色系统 + 黑色 Antigravity」时 `.glassEffect` 仍输出白雾玻璃。<br>2. SwiftUI 子视图必须显式接收 `isDarkBackdrop` 与 `.environment(\.colorScheme, isDark ? .dark : .light)`，禁止裸读 `@Environment(\.colorScheme)` 决定伴随层底色。 |
| **域 B：macOS 系统原生层** | 4A. **顶部菜单栏控台**（`MenuBarControlCenterView`）<br>4B. **独立设置窗口**（`SettingsView`） | 外壳与窗体跟随 **macOS 系统深浅色**，不与周围系统面板割裂 | 1. 内部品牌主色、状态语义色必须与域 A 共用同一色彩母本。<br>2. 设置页内的「水滴悬浮球」「展开面板」预览舞台**不得**只跟系统色锁死，必须提供「浅底宿主 / 深底宿主」独立切换（或双底对照），默认可直观调校黑色 Antigravity 下的玻璃质感。 |

---

## 二、App Icon 同源色彩母本

源自 [Resources/AppIcon.icon/icon.json](../../../Resources/AppIcon.icon/icon.json) 的 **晴海蓝 + 曜石深灰** 双主题语义色系，全产品唯一真源收口在 [SemanticTokens.swift](../../../Sources/AgyPulseCore/DesignSystem/SemanticTokens.swift)：

| 色彩角色 | 浅色模式 | 深色模式（曜石蓝晶体系） | 用途边界 |
|---|---|---|---|
| **品牌主色（Pulse Blue）** | `#0B7AF0` | `#4DA3FF` | 主速率数字、趋势柱、高亮按钮、选中环、菜单激活圆底 |
| **L0 主玻璃烟熏底** | 高透浅雾 | `#141821`（曜石烟灰） | 大面板（`极透 34% / 清透 54% / 柔雾 74%`）与任务微条主玻璃填充 |
| **L1 内部子卡凹槽** | 轻量白透 | `#1C2230`（`44% ~ 58%`） | `liquidGlassWell`（Hero 卡、趋势图、配额、时间轴、菜单摘要卡） |
| **L2 控件与悬停面** | 浅灰微透 | `#252D3E` | 顶栏圆钮、会话胶囊、时间轴悬停行、设置缩略卡高亮 |
| **边框与折射描边** | 冷灰 `10%` + 柔白 | 冷灰白 `rgba(210, 224, 248, 0.10 ~ 0.18)` | 玻璃外缘与凹槽描边；黑底严禁超过 `26%` |
| **文字三级** | `#0F172A` / `#334155` / `#64748B` | `#E8EDF5` / `#A6B3C6` / `#738196` | 主文柔白、次文冷银、辅助灰蓝；禁止纯 `#FFFFFF` 刺眼文本 |
| **健康绿（Normal）** | `#10B981` | `#30B87A` | 上下文 <70%、配额充足、流式完成、菜单活跃点 |
| **预警琥珀（Elevated）** | `#D97706` | `#D99B26` | 上下文 70–84%、工具执行中、权限提示 |
| **高危珊瑚红（Critical）** | `#DC2626` | `#E0626E` | 上下文 ≥85%、高危状态 |

---

## 三、深色模式防突兀与低眩光护栏

1. **黑底水滴球禁止纯死黑**：`MiniDotView` 在 `isDarkBackdrop == true` 时，球体玻璃基底必须掺入 `18% ~ 24%` 品牌深海蓝（`#1B4D89`），确保待机无进度环时也呈现「曜石蓝晶球」质感。
2. **收敛黑底高光与焦散**：
   - 左上主/次高光透明度不超过 `0.38 / 0.24`（严禁 `0.90+` 惨白点）；
   - 右下内沿新月不超过 `0.30` 淡晴海蓝；
   - 球外黑底投影焦散亮斑不超过 `0.12`，外缘描边不超过 `0.26`。
3. **黑底状态色降饱和护眼**：禁止使用 `#4ADE80` / `#FDE047` / `#FB7185` 等高饱和荧光色，统一走收敛翡翠绿、暖金琥珀与珊瑚红。
4. **深色大面板禁叠白雾**：`liquidGlassWell` 与 `GlassIntensityVisualParams.darkPalette` 禁止在深色分支填充高亮白色，统一使用 L0/L1 曜石色阶；严禁在 `.clear` 玻璃容器内嵌套第二层 `.glassEffect`。
5. **去“AI 味”装饰**：禁止赛博蓝紫渐变、无意义发光圆斑与彩虹进度条。

---

## 四、改色 / 新增 UI 组件 9 触点全量核对清单

每次调整配色、材质、状态色或新增控件时，**必须按顺序逐项核查以下 9 个位置是否需要同步更新**，禁止只改单一文件：

1. **核心语义色板（真源）**：`Sources/AgyPulseCore/DesignSystem/SemanticTokens.swift`
2. **伴随窗口级外观桥接**：`Sources/AgyPulse/Window/FloatingPanelController.swift`
3. **状态 1 · 3D 水滴悬浮球**：`Sources/AgyPulse/Views/MiniDotView.swift`、`MiniDotView+OpticalLayers.swift`
4. **状态 2 · 工作态头顶任务微条**：`Sources/AgyPulse/Views/DropletTaskHintPillView.swift`、`ToolActionBadgeStyle.swift`
5. **状态 3 · 展开详情大面板与光学层**：`LiquidGlassSurface.swift`、`LiquidGlassOpticalLayers.swift`、`PopoverHUDView.swift`、`HUDHeroMetricsCardView.swift`、`HUDSubcomponentsView.swift`、`TimelineRowView.swift`、`HudCornerResizeHandleView.swift`、`HudVerticalResizeHandleView.swift`
6. **悬浮右键与菜单**：`Sources/AgyPulse/Window/FloatingPanelController+ContextMenu.swift`
7. **界面 4B · 设置窗口与预览舞台**：`SettingsView.swift`、`SettingsDropletPreviewView.swift`、`SettingsGlassPreviewView.swift`、`SettingsPanelPaneView.swift`、`SettingsDropletPaneView.swift`、`SettingsStatusBarPreviewView.swift`
8. **界面 4A · 顶部菜单栏控台**：`Sources/AgyPulse/Views/MenuBarControlCenterView.swift`、`MenuBarControlCenterComponents.swift`
9. **契约单测与交叉验收**：`Tests/AgyPulseCoreTests/SemanticTokensAndFormatterTests.swift`、`DropletAndRingMetricsTests.swift` —— 更新色值契约后必跑 `swift test && swiftlint --strict`，并在视觉检查时覆盖「浅色 macOS 系统 + 黑色 Antigravity」交叉组合。
