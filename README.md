# AgyPulse · 反反重力

> 专为 **Antigravity 2.0** 打造的 macOS 液态玻璃伴随水滴 —— 把失重狂奔的 AI，用实时脉搏拉回地面。

[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![Platform: macOS 14+](https://img.shields.io/badge/macOS-14.0%2B%20(Liquid%20Glass%20on%2026%2F27)-0B7AF0.svg)](#环境要求)
[![Swift 6](https://img.shields.io/badge/Swift-6.0%2B-F05138.svg)](#从源码构建)

**AgyPulse（反反重力）** 是一款专为 **Antigravity 2.0** 打造的**零侵入进程外动态增强**原生 macOS 应用（Swift 6 / AppKit + SwiftUI），严格遵循 **macOS 27 液态玻璃（Liquid Glass）** 设计语言并支持**黑白（深/浅色）双外观自适应**。

它不修改、不注入 Antigravity 任何程序文件或内存，而是以独立进程的无焦点伴随浮层（`.nonactivatingPanel`）贴靠在当前活跃的 Antigravity 窗口内：默认收敛为 `42×42` 3D 透明液态水滴悬浮球，悬停或单击即可展开原生 `.clear` Liquid Glass 大面板，并在输入框上方提供可自定义的伴随状态条与屋顶互动萌宠，实时解码本机会话速率（`tok/s`）、首字延迟（TTFT）、Prompt Cache 命中率、上下文占比、配额余量与步骤时间轴。

---

## 实机效果预览

**深/浅色自动适配 & 状态条自动裂开避让**（50fps 动态预览）：

![黑底状态条避让与屋顶跑酷](docs/assets/statusbar-split-husky.webp)

![白底雪橇与上下文压缩](docs/assets/statusbar-sleigh-compact.webp)

![篮球鸡升起透明篮板投篮进球](docs/assets/statusbar-hoop-chick.webp)

### 状态条底缘流光动效（4 种样式 · 白底飘雪实机录制）

**原版纯底线（Classic Hairline）** — 底缘 1.5pt 渐变细光束，经典克制

![原版纯底线](docs/assets/statusbar-motion-plain-line.webp)

**底缘柔光扩散（Soft Bottom Glow）** — 底芯叠加向上半椭圆软光池，温润透光

![底缘柔光扩散](docs/assets/statusbar-motion-soft-diffusion.webp)

**柔光扩散 + 玻璃反射（Glow + Glass Reflection）** — 底缘扩散叠加 18° 腹腔折光与顶缘全内反射亮丝

![柔光扩散 + 玻璃反射](docs/assets/statusbar-motion-diffusion-reflect.webp)

**极简微扩散（Subtle Micro Glow）** — 低高度收敛光晕，安静编码零干扰

![极简微扩散](docs/assets/statusbar-motion-subtle-diffusion.webp)

### 13 只官方屋顶互动萌宠全集（白底飘雪实机录制）

**橘猫** — 虎斑纹 · 奶白胸腹 · 晴海蓝小项圈

![橘猫](docs/assets/statusbar-pet-orange-cat.webp)

**布偶猫** — 珍珠白绒毛 · 重点色耳尾 · 冰蓝玻璃珠眼

![布偶猫](docs/assets/statusbar-pet-ragdoll-cat.webp)

**黑猫** — 曜石柔光黑 · 琥珀金瞳

![黑猫](docs/assets/statusbar-pet-black-cat.webp)

**三花猫** — 雪白毛底 · 暖橘与焦糖深棕斑块

![三花猫](docs/assets/statusbar-pet-calico-cat.webp)

**柯基** — 短腿小跑 · 白桃翘臀 · 翡翠绿项圈

![柯基](docs/assets/statusbar-pet-corgi.webp)

**柴犬** — 豆豆眉 · 蓬松卷尾 · 吐舌疾奔

![柴犬](docs/assets/statusbar-pet-shiba.webp)

**哈士奇** — 冷银灰面罩 · 冰蓝眼 · 蓬松狼尾

![哈士奇](docs/assets/statusbar-pet-husky.webp)

**金毛** — 奶油金毛 · 温柔垂耳 · 温暖深棕眼

![金毛](docs/assets/statusbar-pet-golden-retriever.webp)

**西方丧尸** — 薄荷灰绿呆萌脸 · 创可贴 · 破洞夹克 · 蹒跚小碎步

![西方丧尸](docs/assets/statusbar-pet-western-zombie.webp)

**中国僵尸** — 清代小官帽 · 亮黄朱砂符 · 祥云官服 · 双脚并拢蹦跳

![中国僵尸](docs/assets/statusbar-pet-chinese-zombie.webp)

**中分篮球鸡** — 银灰蓬松中分头 · 黑色背带裤 · 独立物理小篮球三分投篮

![中分篮球鸡](docs/assets/statusbar-pet-basketball-chick.webp)

**西方圣诞老人拉雪橇** — 红鼻子鲁道夫前导 · 烫金冰刀雪橇 · 礼盒拐杖糖

![西方圣诞老人拉雪橇](docs/assets/statusbar-pet-western-santa-sleigh.webp)

**中国鳌拜拉雪橇** — 红顶戴暖帽 · 炸裂大白胡 · 深红织金白貂毛大氅 · 摆动红灯笼雪橇

![中国鳌拜拉雪橇](docs/assets/statusbar-pet-aobai-sleigh.webp)

**macOS 27 液态玻璃质感 & 双外观对照设置舞台**：

![展开面板与四档液态玻璃预览](docs/assets/settings-panel-stage.png)

![水滴浅底与深底双外观自适应预览](docs/assets/settings-droplet-stage.png)

![状态条与 13 只屋顶萌宠设置预览](docs/assets/settings-pet-stage.png)

---

## 核心亮点

1. **零修改进程外动态增强（更新不失效 · 不崩宿主 · 不被检测篡改）**
   - **完全免改客户端**：不解包 `asar`、不写入任何补丁、不做内存/代码注入，宿主客户端保持 100% 官方原装文件与签名完整性，不会被检测到修改 Antigravity。
   - **升级无感不失效**：通过系统 Accessibility 与本机只读状态解码运行，Antigravity 频繁自动升级也不会让增强失效。
   - **进程物理隔离不崩宿主**：作为独立原生 Swift 进程伴随贴靠，空白透明区域 100% 鼠标穿透，拖动宿主窗口松手后经 120Hz `CADisplayLink` 二阶欠阻尼弹簧平滑追随；即使自身退出也绝不会拖垮正在执行任务的 Antigravity。

2. **原生 macOS 27 液态玻璃（Liquid Glass）与黑白双外观自适应**
   - **严格遵循 Liquid Glass 规范**：大面板、任务微条、水滴及缩放微胶囊统一使用原生 `.glassEffect(.clear)` 光学折射与 Even-Odd 中心挖空阴影（防止玻璃中心泛灰），支持「极透水晶 / 清透均衡 / 柔雾通透 / 厚磨砂」四档质感调节。
   - **黑白双色自适应与双外观域隔离**：伴随浮层通过局部 8×8 像素亮度采样与宿主主题联动，自动识别 Antigravity 当前是浅色还是深色窗口——解决「浅色系统配黑色编辑器」浮窗泛白刺眼的痛点，浅底清透自然、黑底自动切换为低眩光「曜石蓝晶」玻璃与降饱和护眼语义色；菜单栏控台与设置窗口则自然跟随 macOS 系统深浅色。

3. **3D 液态水滴悬浮球（`42×42`）与直达式全量指标大面板**
   - 水滴球心直读实时速率（`tok/s`），外圈 `0.5pt` 发丝圆弧按绿/琥珀/红反映上下文水位；工作态自动弹出头顶任务微条与历史会话切换回顾卡（Recap），亦可随时关闭水滴仅保留状态条。
   - 悬停或单击水滴秒开大面板（支持 `📌` 常驻盯屏、右下/底部手柄缩放尺寸、移开或按 `Esc` 收回），汇集非对称 Hero 速率/TTFT/Prompt Cache 实时与稳态命中率主卡、24 步液态光柱趋势图（区分 Orchestrator 规划/执行双相）、各模型池 5 小时滚动与每周配额倒计时，以及触底懒加载步骤时间轴（悬停一键复制命令/路径）。

4. **输入框伴随状态条（Composer Status Bar）与屋顶互动萌宠**
   - 贴合 Antigravity 输入框顶部，遇到「滚到底部」按钮或内部弹层时自动裂开/避让，支持声明式 JSON 模板或外部脚本双轨定制，并配备独立缩放的 Liquid Glass 微胶囊。
   - 内置 13 只 Core Animation 屋顶互动萌宠（哈士奇跑酷、中分篮球鸡干拔三分、小僵尸贴符、12 月圣诞老人与鳌拜双雪橇等，支持任务完成庆祝与导入自定义帧动画）。

5. **纯本地只读、零内容上传、极简透明隐私**
   - 仅以只读模式打开本地 `~/.gemini/antigravity` SQLite 与 Protobuf 状态文件，配合 5 会话有界 LRU 缓存；不采集、不上传任何对话、代码或个人身份内容（仅官方发行包支持可选的首次安装/版本升级纯技术统计，开源自编译默认不上报）。

---

## 下载安装

前往 [GitHub Releases](https://github.com/hangox/AgyPulse/releases) 下载最新公证通用版 `AgyPulse-macOS-universal.zip`（同时支持 Apple Silicon 与 Intel Mac），解压后将 `AgyPulse.app` 拖入 `/Applications` 目录运行即可。

应用内置基于 [Sparkle 2](https://sparkle-project.org/)（EdDSA 验签）的自动检查更新能力。

---

## 环境要求

- **操作系统**：macOS 14.0 (Sonoma) 及以上（Universal Binary：支持 Apple Silicon 与 Intel；在 macOS 27 / 26+ 上自动启用完整原生 `.clear` Liquid Glass 与高帧率 `displayLink`）
- **开发与构建工具**：Xcode 26 / 27+（含 macOS 26+ SDK）/ Swift 6.2+，可选 [Bun](https://bun.sh/)（运行 `.app` 打包脚本）与 [SwiftLint](https://github.com/realm/SwiftLint)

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
