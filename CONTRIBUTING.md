# 贡献指南（Contributing）

欢迎向 **AgyPulse** 提交 Issue、功能建议与 Pull Request！

---

## 开发环境准备

- macOS 14.0+（推荐 macOS 26+ 以体验与调试原生 `.clear` Liquid Glass 效果）
- Xcode 16+ / Swift 6.0+
- [SwiftLint](https://github.com/realm/SwiftLint)（`brew install swiftlint`）
- 可选：[Bun](https://bun.sh/)（用于执行 `scripts/build-app.ts` 打包 `.app`）

---

## 本地开发与验证命令

```bash
# 调试构建（验证 Swift 6 严格并发安全）
swift build

# 运行无 UI 核心层单元测试（提交前必须 100% 通过）
swift test

# 执行严格静态代码检查（遵守 .swiftlint.yml，必须 0 违规）
swiftlint --strict

# 打包本地自用 .app（无需付费证书）
bun scripts/build-app.ts --adhoc --no-install
```

---

## 核心架构红线

提交代码前请确认遵守以下架构约束（更多细节见 [AGENTS.md](AGENTS.md) 与 [docs/architecture.md](docs/architecture.md)）：

1. **核心算法与 UI 解耦**：所有解析、状态机、几何布局、物理弹簧、格式化与策略判定逻辑必须放入 `Sources/AgyPulseCore/` 并配套单元测试，确保脱离桌面环境跑通 `swift test`。
2. **恒定包络 `NSPanel` 与内核级穿透**：禁止通过调整 `NSWindow` 宽高做展开动画；空白透明区域通过 `FloatingPointerPassthroughPolicy` 动态切换 `ignoresMouseEvents` 透传给下层宿主窗口。
3. **macOS 26+ Liquid Glass 规范**：主大面板与 3D 水滴统一使用 `.glassEffect(.clear, ...)`，禁止对主面板使用 `.regular` 导致大面积白雾糊屏；禁止在 `.clear` 容器内嵌套第二层 `.glassEffect`；外部阴影必须使用 Even-Odd 挖空遮罩。
4. **双外观域严格分离**：宿主伴随层（水滴、任务微条、展开大面板）跟随 `resolvedDarkBackdrop`；系统原生层（菜单栏控台、设置窗口外壳）跟随 macOS 系统外观。
5. **SQLite 只读与内存防爆**：只读打开 Antigravity 对话库并设置 `busy_timeout`，大文本 Payload 仅解码摘要进入有界 LRU 缓存。
6. **避免硬编码内部/未公开模型代号**：模型映射由运行时 Language Server `GetUserStatus` 与 `agy models` 动态获取，源码及单测中统一使用通用/公开模型名称。

---

## Pull Request 规范

1. 从 `main` 分支拉出语义化特性分支（如 `feat/...`、`fix/...`）。
2. 确保 `swift test` 全量通过、`swiftlint --strict` 为 0 违规。
3. PR 描述中说明改动背景、测试方式；若涉及 UI/材质调整，建议附上浅色与深色背景对比截图。
