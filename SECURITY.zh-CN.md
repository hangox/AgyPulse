[English](SECURITY.md) | **简体中文**

# 安全与隐私说明（Security Policy）

## 本地隐私承诺

**AgyPulse** 是一款完全运行于本机的原生 macOS 伴随工具：

- **只读访问**：仅以只读方式读取本地 `~/.gemini/antigravity` 目录下的会话 SQLite 数据库与状态文件，绝不修改宿主数据。
- **零对话与个人内容上传**：绝不采集或上传任何对话内容、代码片段、文件路径、模型使用细节、硬件 UUID、MAC 地址、主机名、用户名或 IP 地址。
- **极简匿名安装与升级统计（无每日心跳）**：
  - 仅在官方公证发行包（打包阶段通过构建环境注入统计配置）且用户开启开关时，于**首次安装**（`app_installed`）与**版本升级**（`app_upgraded`，附带 `from_version` 与 `to_version`）各异步发送 1 次技术元数据；同一版本日常重启与运行期间 **0 网络请求，彻底不做每日心跳**。
  - 仅发送 7 项纯技术字段：`distinct_id`（本地随机 UUID v4）、`app_id`（固定 `"agypulse"`）、`app_version`、`build`、`arch`（`arm64` / `x86_64`）、`os_major`（macOS 主版本号）、`locale`，并在载荷 `properties` 中显式设置 `"$ip": null` 禁用服务端 IP 记录。
  - **开源自编译默认不上报**：仓库内 `Resources/Info.plist` 的 `AgyPulseAnalyticsHost` 与 `AgyPulsePostHogAPIKey` 均为空占位值，且所有 `#if DEBUG` 构建在逻辑层强制禁用。
  - **关闭与重置方式**：可在「设置 → 通用 → 隐私与统计」随时关闭 **「发送匿名安装与版本统计」** 开关，或点击 **「重置匿名统计 ID」** 立即重新生成随机 UUID v4。
- **网络访问范围**：
  - 仅在启用 Sparkle 自动更新检查时，通过 HTTPS 访问 `SUFeedURL` 检查新版本元数据并执行 Ed25519（EdDSA）签名校验。
  - 仅在满足上述匿名统计条件时，于首次安装或版本升级瞬间向统计服务 `/capture/` 端点发起一次短超时 HTTPS POST（失败静默忽略）。
  - 若用户在「会话回顾（Recap）」设置中显式配置了 OpenAI 兼容 HTTP 接口，仅在用户主动启用该模式时向用户自行指定的端点发送脱敏后的局部对话摘要请求。
- **本地权限边界**：
  - 辅助功能（Accessibility）权限仅用于读取宿主窗口几何坐标与输入焦点位置，不记录键盘击键。
  - 屏幕录制（Screen Recording）权限为可选项，仅在开启自动反色采样时对水滴周边局部区域计算亮度均值，不保存或传输任何屏幕图像。

---

## 安全漏洞反馈

如果您在 AgyPulse 中发现了潜在的安全隐患（例如命令注入、更新验签缺陷、权限越界或本地文件解析异常），请**不要**直接在公开 Issue 中披露利用细节。

请通过以下方式私下反馈：

- 使用 GitHub 仓库的 **Security Advisories（Report a vulnerability）** 入口私密提交；
- 我们会在收到报告后尽快确认、评估并发布安全修复版本。
