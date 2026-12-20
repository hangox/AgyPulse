**简体中文** | [English](README.en.md)

# AgyPulse · 反反重力条

> 专为 **Antigravity 2.0** 与 **Codex (ChatGPT 桌面版)** 打造的 macOS 原生液态玻璃双宿主伴随助手 —— 实时看清速度、缓存与配额，突破大文件上传限制，还有陪你写代码的桌面伙伴。

[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![Platform: macOS 14+](https://img.shields.io/badge/macOS-14.0%2B%20(Liquid%20Glass%20on%2026%2F27)-0B7AF0.svg)](#环境要求)
[![Swift 6](https://img.shields.io/badge/Swift-6.0%2B-F05138.svg)](#从源码构建)

**AgyPulse（反反重力条）** 是一款专为 **Antigravity 2.0** 与 **Codex (ChatGPT 桌面版)** 打造的**零修改、进程外伴随增强工具**。它不修改客户端任何文件或内存，只以轻量浮层的形式安静贴靠在宿主窗口旁，并随窗口浅色 / 深色外观自动适配：

- **窗口大宠物**：8 位官方桌面伙伴趴在窗边陪你开发，会自动躲开鼠标与窗口边界，各有鲜明脾气，还支持自由缩放与自定义皮肤导入导出；
- **会话回顾（Recap）**：切回任意历史会话，自动浮出简洁的进度回顾卡片，立刻接上上下文；
- **悬浮水滴 & 指标大面板**：随时查看生成速率（`tok/s`）、首字等待、缓存命中率与过期倒计时、配额余量及步骤时间轴；
- **后台高耗提醒 & SSD 写入守护**：发现后台安检悄悄消耗过多 Token 时分级弹出提示；同时基于内核 `proc_pid_rusage` 实时监控 Antigravity 进程组磁盘物理写入增量，遇到后台异常狂写 SSD 时立即在水滴上方弹出警告；
- **输入框状态条 & 屋顶萌宠**：紧贴输入框展示核心指标，点击可展开一体式状态抽屉看清上下文构成、配额详情与**每日消耗额度**（含近 7 天趋势、周重置周期拆解、动态配额校准与可选 iCloud 多设备同步）；支持 **Swarm 赛博银钛龙舟多宠协同**、**大文件直接拖放填入绝对路径（突破 200MB 限制）**、遇到按钮自动让位、浅深双色自适应、4 种流光动效、13 只屋顶互动萌宠以及模板与脚本自定义；
- **Codex (ChatGPT 桌面版) 双宿主陪伴条**：同屏独立适配 Codex 桌面端输入框，实时展示模型、配额、速率与抽屉单步工具动作详情，并支持按宿主分别配置外观与屋顶萌宠。

> **快速导航**：[窗口大宠物](#一窗口大宠物) · [会话回顾 Recap](#二会话回顾recap) · [实时指标大面板与守护](#三实时指标大面板后台高耗提醒与-ssd-写入守护) · [输入框状态条与大文件拖放](#四输入框状态条每日消耗与屋顶互动萌宠) · [Codex 双宿主陪伴条](#五codex-chatgpt-桌面版双宿主陪伴条) · [下载安装](#下载安装)

---

## 一、窗口大宠物

趴在 Antigravity 窗边陪你干活的大宠物：移动或缩放窗口时自动隐身、停稳后重新探头；哪边空间充足就去哪边，尽量不挡视线；除了内置 8 位角色，还支持自由调整显示比例，或导入分享自己喜欢的自定义皮肤。

### 自动换边避让（顶沿 → 右侧 → 左侧 → 左下角）

![大宠物四级自动换边避让](docs/assets/corner-pet-husky-dodge.webp)

### 鲜明脾气与专属反应

不同伙伴各有性格，摸头、完成任务、警觉与打盹时表现各不相同：

**红鱼打工人** —— 一身厌世打工人气质：摸头时嫌弃翻白眼、沉头晃胡须，任务完成也只是佛系一字眼点点头。

![红鱼打工人互动效果](docs/assets/corner-pet-fish-red-sweater.webp)

**棕鱼打工人** —— 自带社畜受惊体质：一摸就像被老板拍肩，瞬间瞳孔地震、慌张抬起双鳍微颤。

![棕鱼打工人互动效果](docs/assets/corner-pet-fish-brown-polo.webp)

**呆呆鱼** —— 呆萌社恐嘬手党：平时放空嘬手指，打字单爪盲打也不松嘴；摸头瞬间社恐缩头、半眯着眼贪恋嘬手。

![呆呆鱼互动效果](docs/assets/corner-pet-fish-dopey.webp)

### 日常互动与贴心避让

| 鼠标靠近缩回避让 | 轻抚摸头互动 |
| :---: | :---: |
| ![鼠标靠近只露耳朵](docs/assets/corner-pet-shy-ears.webp) | ![摸头开心眯眼吐舌](docs/assets/corner-pet-petting.webp) |
| 光标接近窗角或宠物时自动缩回并完全穿透点击，不误触任何按钮 | 点击或轻抚头顶即可触发微笑、翻白眼或受惊等专属反馈 |

| 侧边自由拖调高度 | 久置打盹与一键哄睡 |
| :---: | :---: |
| ![侧边垂直拖拽调整高度](docs/assets/corner-pet-side-drag.webp) | ![侧边闭眼打盹](docs/assets/corner-pet-sleep.webp) |
| 停在左/右外侧时按住上下拖动，左右两边分别记住你顺手的高度 | 闲置片刻或右键哄睡自动闭眼打盹，敲键盘或点击立刻醒来 |

### 8 位官方桌面伙伴

| <img src="docs/assets/pet-avatar-golden-cat.webp" width="96" alt="金渐层大猫" /> | <img src="docs/assets/pet-avatar-corgi-red-scarf.webp" width="96" alt="红围巾柯基" /> | <img src="docs/assets/pet-avatar-corgi-caramel-bowtie.webp" width="96" alt="焦糖领结柯基" /> | <img src="docs/assets/pet-avatar-husky.webp" width="96" alt="戏精异瞳二哈" /> |
| :---: | :---: | :---: | :---: |
| **金渐层大猫** | **红围巾柯基** | **焦糖领结柯基** | **戏精异瞳二哈** |
| 圆润呼噜系大猫，动作丰富 | 节日红围巾短腿元气柯基 | 格子领结绅士范小柯基 | 蓝棕异瞳、歪头吐舌小调皮 |

| <img src="docs/assets/pet-avatar-samoyed.webp" width="96" alt="微笑萨摩耶" /> | <img src="docs/assets/pet-avatar-fish-red-sweater.webp" width="96" alt="红鱼打工人" /> | <img src="docs/assets/pet-avatar-fish-brown-polo.webp" width="96" alt="棕鱼打工人" /> | <img src="docs/assets/pet-avatar-fish-dopey.webp" width="96" alt="呆呆鱼" /> |
| :---: | :---: | :---: | :---: |
| **微笑萨摩耶** | **红鱼打工人** | **棕鱼打工人** | **呆呆鱼** |
| 浅蓝铃铛项圈，招牌治愈笑脸 | 厌世死鱼眼，摸头嫌弃翻白眼 | 呆滞受惊脸，一摸就瞳孔地震 | 呆萌嘬手党，社恐缩头单爪盲打 |

---

## 二、会话回顾（Recap）

同时开着多个会话来回切，经常忘记刚才做到哪？切回任意空闲的历史会话时，水滴上方会自动浮出一张简洁的**会话回顾卡**，直接告诉你**刚完成了什么、下一步需要确认什么**，并高亮提示当前上下文水位（达到较高占用时自动变橙色或红色提醒）。

### 切会话动态回顾

![切会话弹出回顾卡片并无缝更新](docs/assets/recap-session-switch.webp)

### 浅色 / 深色自动适配 & 零等待体验

| 浅色窗口下的「回顾」卡片 | 深色窗口下的「回顾」卡片 |
| :---: | :---: |
| ![浅色回顾卡片](docs/assets/recap-light-card.webp) | ![深色回顾卡片](docs/assets/recap-dark-card.webp) |
| 自动适配浅色背景，上下文占用偏高时呈琥珀色提示 | 深色环境下自动切为暗色高对比玻璃质感，柔和不刺眼 |

| 刚切入未总结会话：先看最近问答 | 后台总结就绪：原地无缝升级 |
| :---: | :---: |
| ![切换会话先展示最近问答并提示整理回顾中](docs/assets/recap-fallback-loading.webp) | ![整理完成后原地无缝变为简洁回顾](docs/assets/recap-upgraded-dark.webp) |
| 零等待先展示最后一次「问」与「答」，右上角提示正在整理 | 生成完成后原地刷新为精炼摘要并缓存，下次切回瞬间弹出 |

- **总结方式随心选**：可复用本机 `Antigravity` 或 `Codex` 额度，也可接入 OpenAI 兼容接口 / 本地模型（Ollama、LM Studio、MLX 等），或选择纯本地问答摘要（不消耗任何模型额度）。
- **克制不打扰**：默认常驻到你在该会话发出新消息为止，也可改为固定几秒自动淡出，或随时点击右上角 `×` 手动收起。

---

## 三、实时指标大面板、后台高耗提醒与 SSD 写入守护

### 悬浮水滴 & 指标大面板

平时收敛为桌面角落一颗 `42×42` 半透明液态水滴，直观显示实时速率与上下文环；悬停或点击即可展开全量仪表盘，随时核对生成速率、首字等待、缓存命中与过期倒计时、多模型池配额以及每一步耗时详情（支持图钉固定与悬停一键复制命令）。

![悬浮水滴与展开大面板指标全景](docs/assets/feature-panel-annotated.webp)

### 后台安检高耗提醒

遇到长会话里后台复审反复触发、悄悄吃掉大量 Token 与配额时，AgyPulse 会在水滴旁分级给出轻/重提醒，标明额外消耗总量、占当前会话比例与配额折算，方便你及时点击「查看详情」排查，或开启新会话避免浪费。

| 浅色外观 · 安检高耗提醒 | 深色外观 · 持续高耗警示 |
| :---: | :---: |
| ![浅色安检高耗琥珀色提醒](docs/assets/audit-alert-light.webp) | ![深色安检高耗珊瑚红警示](docs/assets/audit-alert-dark.webp) |
| 达到预警阈值时以琥珀色提示最近触发动作与占比 | 达到高危阈值时切为珊瑚红强提醒，建议拆分短会话 |

### SSD 异常高频写入守护（防烧盘实时监控）

针对 Antigravity 后台任务日志每秒全量重写导致烧 SSD 的问题（以及任何未来版本可能出现的异常暴写），AgyPulse 在后台 `utility` 队列直接调用 macOS 内核 `proc_pid_rusage` 监测 Antigravity 进程组（`language_server`、主进程、Helper）磁盘物理写入增量——零子进程、零主线程阻塞、稳态零重绘：

| 浅色外观 · SSD 写入守护弹窗 | 深色外观 · SSD 写入守护弹窗 |
| :---: | :---: |
| ![浅色 SSD 写入异常弹窗与水滴](docs/assets/disk-write-alert-light.webp) | ![深色 SSD 写入异常弹窗与水滴](docs/assets/disk-write-alert-dark.webp) |
| 直观展示实时 MB/s 速率、进程组已写量与进程拆解 | 自动定位活跃大日志并检测 `2.41+` 修复更新是否就绪 |

- **已知风险版本提早抓 + 全版本通用兜底**：不依赖版本号即可为所有版本提供持续暴写守护（预警红线可选 `10 / 20 / 50 MB/s`，≥ `80 MB/s` 高危，单周期 ≥ `200 MB/s` 瞬时触发）；App 风险版本至 `2.41.0`（稳定版 `2.40.1` 除外）自动降至 `5 MB/s` 提前预警。Google 提到 `2.40.1` 和 `2.41.1` 减少后台写入，当前建议升级至 `2.41.1`；实际写入速率告警仍适用于各版本。
- **一键定位与冷静防扰**：点击「查看详情」可展开大面板核对物理/逻辑速率、在 Finder 中直接高亮膨胀 `.log` 文件，或点击「忽略 30 分钟」（若恶化为高危会自动破冰再提醒）。

---

## 四、输入框状态条、每日消耗与屋顶互动萌宠

紧贴在 Antigravity 输入框顶沿的小型伴随状态条：一眼看到当前模型、上下文占比、缓存与额度信息；浅色与深色工作区自动适配，支持点击展开一体式状态抽屉、大文件原生拖放填入路径、Swarm 赛博银钛龙舟多宠协同、流光动效与屋顶萌宠陪伴。

### 点击展开一体式状态抽屉

![点击状态条展开一体式状态抽屉交互演示](docs/assets/statusbar-drawer-expand.webp)

| 浅色外观 · 一体式状态抽屉 | 深色外观 · 一体式状态抽屉 |
| :---: | :---: |
| ![浅色状态抽屉](docs/assets/statusbar-drawer-light.webp) | ![深色状态抽屉](docs/assets/statusbar-drawer-dark.webp) |

- **原地展开，无需切窗**：轻点状态条即可向下方/上方丝滑展开液态玻璃详情面板，再点收起即可继续输入；
- **上下文一眼看透**：集中呈现上下文百分比与自动压缩警戒线、四大构成比例、单步净增 Top 4 与变化轨迹，鼠标悬停各分段即可查看精确 Token 与占用占比；
- **额度与萌宠同步反馈**：同时追踪 5 小时 / 周配额与缓存、速率表现，展开瞬间屋顶萌宠还会原地起跳轻快回弹。

### 大文件原生拖放填入路径（突破 200MB 限制）

![将 428MB 视频直接拖入状态条并自动填入绝对路径](docs/assets/statusbar-path-drop.webp)

Antigravity 原生拖放区限制单文件不超过 200MB 且不支持部分文档或文件夹直传。现在只需将**任意大小的文件、视频、文件夹或多选内容直接拖到状态条上**，即可秒填本地绝对路径，让 Agent 直接读取源文件：

- **零干扰原生接收**：状态条直连系统原生拖放，不影响下方 Antigravity 输入框原有的小图预览上传；
- **严格校验与安全降级**：自动将规范化路径填入当前活跃输入框；若当前无法可靠确认焦点，自动降级为复制路径到剪贴板并气泡提示 `⌘V` 粘贴，绝不误贴到其他窗口；
- **右键快捷入口**：右键状态条可一键「添入剪贴板中的文件路径」，或通过「选择文件并添入路径…」打开系统选择器多选文件与目录。

### 每日消耗额度、7 日趋势与多设备同步

将鼠标悬停在一体式抽屉中的 **今日消耗** 列（或直接将今日消耗挂载到状态条上），即可查看跨所有 Antigravity 会话汇总的每日用量与额度账本：

| 浅色外观 · 每日消耗与 7 日趋势卡 | 深色外观 · 每日消耗与 7 日趋势卡 |
| :---: | :---: |
| ![浅色每日消耗与7日趋势卡](docs/assets/daily-usage-card-light.webp) | ![深色每日消耗与7日趋势卡](docs/assets/daily-usage-card-dark.webp) |
| 完整拆分新增输入 / 缓存读取 / 输出与思考、7 日柱状图与本周期累计 | 支持多设备 iCloud 汇总与本会话周额度动态校准估算 |

- **7 日趋势 & 周重置周期拆解**：并排展示近 7 天柱状走势与当前周配额周期总消耗，同时自动识别跨周重置边界（拆分显示「重置前 / 重置后」实测掉额）。
- **动态配额校准**：根据历史实测周配额扣减样本持续校准，直观估算当前会话大约消耗了多少比例的周额度。
- **无冲突 iCloud 多设备同步（可选）**：在「设置 → 通用 → 多设备统计同步」开启后，每台 Mac 仅原子写入自己独立的 1 个脱敏计数 JSON 分片至 iCloud Drive，自动合并多台 Mac 今日消耗且零冲突副本。

### Swarm 赛博银钛龙舟与多宠协同

![Swarm 赛博银钛透明机甲龙舟与多宠轮换聚光灯点名](docs/assets/statusbar-swarm-dragonboat.webp)

当多只 Agent 协作执行复杂任务时，状态条屋顶会驶出 **赛博银钛透明机甲龙舟**，主宠坐镇船头击鼓指挥，队友按角色同舟划桨或小憩；发言或忙碌成员自动亮起 **聚光灯点名标牌**，直观呈现正在处理的任务，全员收工还会一起抛洒彩带庆祝。

![多只屋顶萌宠在状态条上协同联动](docs/assets/statusbar-swarm-pets.webp)

### 自动避让、屋顶跑酷与自定义

![状态条遇滚到底部按钮自动裂开避让](docs/assets/statusbar-split-husky.webp)

- **智能让位与跑酷**：遇到「滚到底部 ↓」悬浮球或输入弹层时，状态条会平滑向左右裂开留出通道，屋顶萌宠也能灵活跨过或绕行；
- **双轨自定义展示**：除了预设指标组合，也支持通过 JSON 模板或外部脚本按需定制状态条文字、颜色与分段字段。

### 4 种底缘流光样式（浅色 / 深色对照）

| 样式名称与视觉特征 | 浅色外观（Light） | 深色外观（Dark） |
| :--- | :---: | :---: |
| **原版纯底线（Classic Hairline）**<br>细光束沿底缘平稳流动，简洁克制 | ![原版纯底线 浅色](docs/assets/statusbar-motion-plain-line.webp) | ![原版纯底线 深色](docs/assets/statusbar-motion-plain-line-dark.webp) |
| **底缘柔光扩散（Soft Bottom Glow）**<br>柔和半椭圆光晕向上透出，温润自然 | ![底缘柔光扩散 浅色](docs/assets/statusbar-motion-soft-diffusion.webp) | ![底缘柔光扩散 深色](docs/assets/statusbar-motion-soft-diffusion-dark.webp) |
| **柔光扩散 + 玻璃反射（Glow + Glass Reflection）**<br>柔和光晕叠加玻璃折光与顶缘亮丝，通透质感 | ![柔光扩散加玻璃反射 浅色](docs/assets/statusbar-motion-diffusion-reflect.webp) | ![柔光扩散加玻璃反射 深色](docs/assets/statusbar-motion-diffusion-reflect-dark.webp) |
| **极简微扩散（Subtle Micro Glow）**<br>低矮收敛微光，安静编码几乎零存在感 | ![极简微扩散 浅色](docs/assets/statusbar-motion-subtle-diffusion.webp) | ![极简微扩散 深色](docs/assets/statusbar-motion-subtle-diffusion-dark.webp) |

### 13 只屋顶互动萌宠全集（浅色 / 深色对照）

| 萌宠角色与特色 | 浅色外观（Light） | 深色外观（Dark） |
| :--- | :---: | :---: |
| **橘猫 · 虎斑纹晴海蓝项圈** | ![橘猫 浅色](docs/assets/statusbar-pet-orange-cat.webp) | ![橘猫 深色](docs/assets/statusbar-pet-orange-cat-dark.webp) |
| **布偶猫 · 珍珠白冰蓝眼** | ![布偶猫 浅色](docs/assets/statusbar-pet-ragdoll-cat.webp) | ![布偶猫 深色](docs/assets/statusbar-pet-ragdoll-cat-dark.webp) |
| **黑猫 · 曜石黑琥珀金瞳** | ![黑猫 浅色](docs/assets/statusbar-pet-black-cat.webp) | ![黑猫 深色](docs/assets/statusbar-pet-black-cat-dark.webp) |
| **三花猫 · 奶白暖橘斑块** | ![三花猫 浅色](docs/assets/statusbar-pet-calico-cat.webp) | ![三花猫 深色](docs/assets/statusbar-pet-calico-cat-dark.webp) |
| **柯基 · 短腿小跑翡翠绿项圈** | ![柯基 浅色](docs/assets/statusbar-pet-corgi.webp) | ![柯基 深色](docs/assets/statusbar-pet-corgi-dark.webp) |
| **柴犬 · 豆豆眉蓬松卷尾** | ![柴犬 浅色](docs/assets/statusbar-pet-shiba.webp) | ![柴犬 深色](docs/assets/statusbar-pet-shiba-dark.webp) |
| **哈士奇 · 冷银灰面罩冰蓝眼** | ![哈士奇 浅色](docs/assets/statusbar-pet-husky.webp) | ![哈士奇 深色](docs/assets/statusbar-pet-husky-dark.webp) |
| **金毛 · 奶油金温柔垂耳** | ![金毛 浅色](docs/assets/statusbar-pet-golden-retriever.webp) | ![金毛 深色](docs/assets/statusbar-pet-golden-retriever-dark.webp) |
| **西方丧尸 · 创可贴蹒跚小碎步** | ![西方丧尸 浅色](docs/assets/statusbar-pet-western-zombie.webp) | ![西方丧尸 深色](docs/assets/statusbar-pet-western-zombie-dark.webp) |
| **中国僵尸 · 小官帽并拢蹦跳** | ![中国僵尸 浅色](docs/assets/statusbar-pet-chinese-zombie.webp) | ![中国僵尸 深色](docs/assets/statusbar-pet-chinese-zombie-dark.webp) |
| **中分篮球鸡 · 屋顶小篮球运球投篮** | ![中分篮球鸡 浅色](docs/assets/statusbar-pet-basketball-chick.webp) | ![中分篮球鸡 深色](docs/assets/statusbar-pet-basketball-chick-dark.webp) |
| **西方圣诞老人拉雪橇 · 红鼻驯鹿前导** | ![西方圣诞老人拉雪橇 浅色](docs/assets/statusbar-pet-western-santa-sleigh.webp) | ![西方圣诞老人拉雪橇 深色](docs/assets/statusbar-pet-western-santa-sleigh-dark.webp) |
| **中国鳌拜拉雪橇 · 红顶戴织金大氅与摆动灯笼** | ![中国鳌拜拉雪橇 浅色](docs/assets/statusbar-pet-aobai-sleigh.webp) | ![中国鳌拜拉雪橇 深色](docs/assets/statusbar-pet-aobai-sleigh-dark.webp) |

> **篮球鸡投篮特写**：停下脚步后自动升起透明篮板，三分弧线空心入网。
>
> ![篮球鸡升起透明篮板投篮](docs/assets/statusbar-hoop-chick.webp)

### 设置页实时预览舞台

在设置窗口内无需切回编辑器即可实时调节液态玻璃透明档位、深浅底对照与屋顶萌宠样式：

| 四档液态玻璃质感预览 | 浅底与深底双外观自适应 | 状态条与屋顶萌宠直选 |
| :---: | :---: | :---: |
| ![四档液态玻璃质感](docs/assets/settings-panel-stage.png) | ![浅底与深底双外观](docs/assets/settings-droplet-stage.png) | ![状态条与屋顶萌宠预览](docs/assets/settings-pet-stage.png) |

---

## 五、Codex (ChatGPT 桌面版) 双宿主陪伴条

除了 Antigravity 2.0，AgyPulse 现在也原生适配 **Codex（ChatGPT 桌面版）**，支持两个宿主窗口同屏并存、各自独立运行与跟随：

| 浅色外观 · Codex 状态条抽屉 | 深色外观 · Codex 状态条抽屉 |
| :---: | :---: |
| ![Codex 浅色状态条抽屉](docs/assets/codex-statusbar-light.webp) | ![Codex 深色状态条抽屉](docs/assets/codex-statusbar-dark.webp) |
| 原生贴合 Codex 输入框顶沿，同步展示 5h / 周用量、速率与今日消耗 | 自动适配深色工作区，清晰拆解单步工具动作（编辑 / 终端 / 读取） |

- **单步工具动作语义解析**：在抽屉中直接呈现 Codex 每一步的语义化标签（如「终端」「编辑」「读取」「回复」）与精确步间净增，进展一目了然；
- **多宿主独立偏好**：可为 Antigravity 与 Codex 分别指定不同的状态条缩放、流光动效与屋顶萌宠搭配，互不干扰；
- **智能避让附着栏**：自动识别 Codex 新开会话时的附着式项目栏与弹出控件，确保状态条不挡按钮、点击准确穿透。

---

## 为什么选择 AgyPulse

1. **不修改客户端，升级无感**：独立进程运行，不拆包、不注入任何程序文件；Antigravity 与 Codex 频繁更新也能持续稳定工作，自身退出绝不影响正在运行的对话。
2. **浅深外观自动随宿主切换**：系统开启浅色时使用深色版宿主应用，悬浮窗也能自动切为深色磨砂，告别亮白浮窗刺眼的割裂感；透明区域点击 100% 穿透不挡操作。
3. **数据全透明，及时止损防浪费**：生成速度、首字耗时、Prompt Cache 命中率与失效倒计时、每日消耗与 7 日趋势、各模型配额、后台高耗提醒及 SSD 异常暴写守护一目了然。
4. **两套桌面萌宠，好玩更克制**：屋顶宠、Swarm 赛博龙舟与窗口大宠物各司其职，工作专注时安静陪伴，窗口变化或被遮挡时自动隐藏不抢戏。
5. **纯本地运行，隐私有边界**：只读取本机状态数据，不上传对话与代码内容；模型、自定义密钥及可选的 iCloud 每日用量脱敏计数分片均由你自己掌控。

---

## 下载安装

前往 [GitHub Releases](https://github.com/hangox/AgyPulse/releases) 下载最新公证通用版 `AgyPulse-macOS-universal.zip`（同时支持 Apple Silicon 与 Intel Mac），解压后将 `AgyPulse.app` 拖入 `/Applications` 目录运行即可。

应用内置基于 [Sparkle 2](https://sparkle-project.org/)（EdDSA 验签）的自动检查更新能力。

---

## 环境要求

- **操作系统**：macOS 14.0 (Sonoma) 及以上（Universal Binary：支持 Apple Silicon 与 Intel；在 macOS 26 / 27 上自动启用完整原生液态玻璃质感）
- **开发与构建工具**：Xcode 26 / 27+（含 macOS 26+ SDK）/ Swift 6.2+，可选 [Bun](https://bun.sh/)（运行 `.app` 打包脚本）与 [SwiftLint](https://github.com/realm/SwiftLint)

---

## 从源码构建

```bash
# 1. 调试构建
swift build

# 2. 运行全量单元测试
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
| **辅助功能（Accessibility）** | 监听 Antigravity / Codex 窗口移动与缩放、定位输入框、匹配当前会话、路径填入与大宠物智能避让 | 未授予时自动降级为低频窗口查询，基础水滴与面板仍可用 |
| **屏幕录制（Screen Recording，可选）** | 读取窗口背景明暗，实现跨浅/深窗口自动反色 | 未授予时自动回退至宿主主题配置与系统深浅色 |

### 匿名安装与版本统计（无日常心跳）

为评估版本覆盖情况，官方公证发布的 AgyPulse 仅在**首次安装**（`app_installed`）和**版本升级**（`app_upgraded`，附带 `from_version` 与 `to_version`）时各发送一次纯技术匿名统计，**同一版本日常启动与运行期间 0 网络请求，彻底不做每日心跳**：

- **仅含 7 项纯技术匿名字段 + 禁用 IP**：
  - `distinct_id`（本地随机生成的 UUID v4，不采集硬件 UUID / MAC / 主机名 / 用户名）、`app_id`（固定 `"agypulse"`）、`app_version`、`build`、`arch`（`arm64` / `x86_64`）、`os_major`（macOS 主版本号）、`locale`（系统语言地区标识），并在请求体显式写入 `"$ip": null` 禁用服务端 IP 采集。
- **开源自编译默认不上报**：源码 `Resources/Info.plist` 中统计配置占位键默认为空，且所有调试构建在策略层自动禁用。
- **随时关闭与重置**：可在「设置 → 通用 → 隐私与统计」中关闭 **「发送匿名安装与版本统计」**，或点击 **「重置匿名统计 ID」**。

---

## 模块结构

```text
├── Package.swift                 # SwiftPM 清单（AgyPulseCore + AgyPulse + Sparkle）
├── Sources/
│   ├── AgyPulseCore/             # 无 UI 核心引擎（数据解析、指标估算、状态机与动效逻辑）
│   └── AgyPulse/                 # macOS App 入口、MenuBarExtra、伴随浮窗与界面层
├── Tests/
│   ├── AgyPulseCoreTests/        # 核心引擎单元测试
│   └── AgyPulseAppTests/         # 窗口跟随、面板池与外观调度测试
├── Resources/                    # 应用图标、清单、8 大窗口大宠物与龙舟视觉资源
├── scripts/
│   └── build-app.ts              # 通用 Release 构建与打包脚本
└── docs/
    ├── architecture.md           # 系统架构与实现细节说明
    ├── assets/                   # README 展示图片与动图资源
    └── product/                  # 产品功能与界面指标说明文档（水滴、面板、时间轴与缓存命中）
```

- 产品功能与界面指标速查：[docs/product/README.md](docs/product/README.md)（含 [步骤时间轴与缓存命中说明](docs/product/timeline-and-cache.md)）
- 工程协作细节与架构说明：[CONTRIBUTING.md](CONTRIBUTING.md) 与 [docs/architecture.md](docs/architecture.md)

---

## 开源协议

本项目基于 [MIT License](LICENSE) 开源。自动更新框架 [Sparkle](https://github.com/sparkle-project/Sparkle) 同样遵循 MIT 协议。
