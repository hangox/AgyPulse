# AgyPulse · 反反重力

> 专为 **Antigravity 2.0** 打造的 macOS 液态玻璃伴随水滴 —— 把失重狂奔的 AI，用实时脉搏拉回地面。

[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![Platform: macOS 14+](https://img.shields.io/badge/macOS-14.0%2B%20(Liquid%20Glass%20on%2026%2B)-0B7AF0.svg)](#环境要求)
[![Swift 6](https://img.shields.io/badge/Swift-6.0%2B-F05138.svg)](#从源码构建)

**AgyPulse（反反重力）** 是一款专为 **Antigravity 2.0** 打造的独立原生 macOS 浮点伴随监控应用（Swift 6 / AppKit + SwiftUI）。

它以不抢占输入焦点的无框伴随浮层（`.nonactivatingPanel`）贴靠在当前活跃的 Antigravity 窗口内：默认收敛为 `42×42` 3D 透明液态水滴悬浮球，悬停或单击水滴直接展开原生 `.clear` Liquid Glass 大面板，并在输入框上方提供可自定义的伴随状态条，实时解码本机会话生成速率（`tok/s`）、首字延迟（TTFT）、上下文占比、配额余量与步骤时间轴。

---

## 核心特性

- **无打扰 3D 液态水滴悬浮球（`42×42`）**
  - 7 层光学折射水滴 + 外围 `0.5pt` 上下文发丝圆弧 + 球心实时速率读数；支持自动跟随宿主主题或屏幕局部采样明暗反色。
  - 工作态自动在头顶弹出双行任务微条与历史会话切换回顾卡（Recap）。
- **直达式 macOS 原生 `.clear` Liquid Glass 大面板**
  - 悬停或单击水滴即可展开完整仪表盘（支持 `📌` 常驻盯屏、右下/底部手柄缩放尺寸、移开或按 `Esc` 自动收回）。
  - 非对称 Hero 速率/TTFT/上下文主卡、24 步液态光柱趋势图（支持编排双相区分）、配额条与触底懒加载步骤时间轴（悬停一键复制命令/路径）。
- **输入框伴随状态条（Composer Status Bar）**
  - 贴合 Antigravity 输入框顶部，支持双轨自定义（声明式 JSON 模板或外部脚本命令），自动避让滚动到底部悬浮球与内部弹层。
- **内核级空白区鼠标穿透与 120Hz 阻尼弹簧跟随**
  - 恒定透明包络 `NSPanel` 实时动态切换 `ignoresMouseEvents`，所有空白透明区域 100% 透传至下层编辑器。
  - 拖动宿主窗口期间按兵不动，松手瞬间经 120Hz `CADisplayLink` 二阶欠阻尼弹簧平滑追随，并持久化相对角落偏移 `{ corner, dx, dy }`。
- **纯本地只读、零内容上传、极简透明隐私**
  - 仅以只读模式打开本地 `~/.gemini/antigravity` SQLite 与 Protobuf 状态文件，配合 5 会话有界 LRU 缓存；不采集、不上传任何对话、代码或个人身份内容（仅官方发行包支持可选的首次安装/版本升级纯技术统计，开源自编译默认不上报）。

---

## 下载安装

前往 [GitHub Releases](https://github.com/hangox/AgyPulse/releases) 下载最新公证通用版 `AgyPulse-macOS-universal.zip`（同时支持 Apple Silicon 与 Intel Mac），解压后将 `AgyPulse.app` 拖入 `/Applications` 目录运行即可。

应用内置基于 [Sparkle 2](https://sparkle-project.org/)（EdDSA 验签）的自动检查更新能力。

---

## 环境要求

- **操作系统**：macOS 14.0 (Sonoma) 及以上（Universal Binary：支持 Apple Silicon 与 Intel；macOS 26+ 自动启用原生 `.clear` Liquid Glass 与高帧率 `displayLink`）
- **开发与构建工具**：Xcode 26+（含 macOS 26 SDK）/ Swift 6.2+，可选 [Bun](https://bun.sh/)（运行 `.app` 打包脚本）与 [SwiftLint](https://github.com/realm/SwiftLint)

---

## 从源码构建

```bash
# 1. 调试构建
swift build

# 2. 运行全量单元测试（无 UI 核心层）
swift test

# 3. 严格静态检查
swiftlint --strict

# 4. 直接运行调试版可执行文件
swift run AgyPulse

# 5. 编译 Release 并组装 Universal (arm64 + x86_64) dist/AgyPulse.app（使用本地 Ad-hoc 签名）
#    如需仅编译单架构，可附加 --arch arm64 或 --arch x86_64
bun scripts/build-app.ts --adhoc --no-install
```

> 提示：若本机已安装 Apple Developer ID 或 Apple Development 证书，可省略 `--adhoc`，脚本会自动选用稳定证书签名（或在环境变量 `AGYPULSE_SIGN_IDENTITY` 中显式指定），避免每次重编后重新授予系统辅助功能权限。

---

## 系统权限与隐私说明

AgyPulse 严格遵循最小权限与纯本地原则（详见 [SECURITY.md](SECURITY.md)）：

| 权限 | 用途 | 降级策略 |
|---|---|---|
| **辅助功能（Accessibility）** | 通过 `AXObserver` 以 60fps 监听 Antigravity 窗口移动/缩放、定位输入框与自动匹配当前会话 | 未授予时自动降级为 `CGWindowList` 低频轮询，基础水滴与面板仍可用 |
| **屏幕录制（Screen Recording，可选）** | 局部 8×8 像素亮度采样，实现跨浅/深窗口自动反色 | 未授予时自动回退至 Antigravity 主题文件与系统深浅色 |

### 匿名安装与版本统计（无日常心跳）

为评估版本覆盖情况，官方公证发布的 AgyPulse 仅在**首次安装**（`app_installed`）和**版本升级**（`app_upgraded`，附带 `from_version` 与 `to_version`）时各发送一次纯技术匿名统计，**同一版本日常启动与运行期间 0 网络请求，彻底不做每日心跳**：

- **仅含 7 项纯技术匿名字段 + 禁用 IP**：
  - `distinct_id`（本地随机生成的 UUID v4，不采集硬件 UUID / MAC / 主机名 / 用户名）、`app_id`（固定 `"agypulse"`）、`app_version`、`build`、`arch`（`arm64` / `x86_64`）、`os_major`（macOS 主版本号）、`locale`（系统语言地区标识），并在请求体显式写入 `"$ip": null` 禁用服务端 IP 采集。
- **开源自编译默认不上报**：源码 `Resources/Info.plist` 中统计配置占位键默认为空，且所有 `#if DEBUG` 构建在策略层自动禁用。
- **随时关闭与重置**：可在「设置 → 通用 → 隐私与统计」中关闭 **「发送匿名安装与版本统计」**，或点击 **「重置匿名统计 ID」**。

---

## 模块结构

```text
├── Package.swift                 # SwiftPM 清单（AgyPulseCore + AgyPulse + Sparkle）
├── Sources/
│   ├── AgyPulseCore/             # 无 UI 纯 Swift 核心引擎（Protobuf/SQLite、状态机、弹簧物理、Token）
│   └── AgyPulse/                 # macOS App 入口、MenuBarExtra、NSPanel 宿主与 Liquid Glass UI
├── Tests/
│   └── AgyPulseCoreTests/        # XCTest 全量单元测试
├── Resources/                    # AppIcon.icon 与 Info.plist
├── scripts/
│   └── build-app.ts              # 通用 Release 构建、逐层签名与可选公证/appcast 脚本
└── docs/
    ├── architecture.md           # 系统架构、Liquid Glass 避坑与本地协议说明
    └── product/                  # 产品功能与界面指标说明文档（水滴、面板、时间轴与缓存命中）
```

- 产品功能与界面指标速查：[docs/product/README.md](docs/product/README.md)（含 [步骤时间轴与缓存命中说明](docs/product/timeline-and-cache.md)）
- 工程协作细节与架构说明：[CONTRIBUTING.md](CONTRIBUTING.md) 与 [docs/architecture.md](docs/architecture.md)

---

## 开源协议

本项目基于 [MIT License](LICENSE) 开源。自动更新框架 [Sparkle](https://github.com/sparkle-project/Sparkle) 同样遵循 MIT 协议。
