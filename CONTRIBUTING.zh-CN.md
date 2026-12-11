[English](CONTRIBUTING.md) | **简体中文**

# 参与贡献与快速排障提 PR（Contributing to AgyPulse）

欢迎为 AgyPulse 贡献代码、反馈问题或提交 Pull Request！

## 1. 一键采集脱敏现场

若遇到配额数值、倒计时或窗口跟随与官方客户端不一致的问题：

1. 在菜单栏点击 **AgyPulse → 复制 AI 诊断包（提 PR）**，或打开 **设置 → 权限与数据 → 问题诊断、AI 修复与提 PR**。
2. AgyPulse 会仅读取白名单字段并自动剥离：
   - `csrfToken` 等本地鉴权凭据
   - 账号邮箱 / 用户名 / User ID
   - 聊天对话内容与 `/Users/<username>` 本机绝对路径
3. **如果你使用 AI 编程助手**（Antigravity / Claude Code / Codex）：点击 **「复制 AI 排障提 PR 提示词」** 或 **「去 Antigravity 排查」** 后粘贴，AI 会自动对比 `summaryBuckets`、`userStatusModelQuotas` 与 `cachedQuotas` 定位问题。
4. **如果你不使用 AI**：可在设置页直接填写现象描述，点击 **「直接提 GitHub Issue」** 或 **「直接提 PR…」**（软件会自动复制含脱敏快照的正文模板并打开对应页面）。

## 2. 本地开发与门禁

```bash
swiftlint --strict --quiet
swift test
```

提交 PR 前请务必确认：
- 已在 `Tests/AgyPulseCoreTests/` 或 `Tests/AgyPulseAppTests/` 补充最小复现或回归测试；
- 上述 `swiftlint` 与 `swift test` 均 0 错误通过；
- Diff 中不包含任何个人邮箱、内网 IP、密钥 Token、本机绝对路径或未公开的内部模型代号。
