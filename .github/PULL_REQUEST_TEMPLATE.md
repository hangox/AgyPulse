## 改动与问题描述
- 关联 Issue（如有）：
- 改动摘要（修复了什么 / 新增了什么）：

## 脱敏诊断快照（如涉及配额 / 窗口跟随问题，可从设置页导出）
<details>
<summary>点击展开脱敏诊断 JSON</summary>

```json
```

</details>

## 提交前自检
- [ ] 已补充或更新对应的单元测试（`Tests/AgyPulseCoreTests` / `Tests/AgyPulseAppTests`）
- [ ] `swiftlint --strict --quiet` 0 违规通过
- [ ] `swift test` 全量通过
- [ ] Diff 已脱敏（无个人邮箱、Token、本机路径、内网 IP 或未公开代号）

## 性能 Review（每次必填）

- [ ] 已完成性能 Review，逐项核对主线程、AX 与 IPC、窗口合成、动画与光栅化、SQLite 与文件系统。
- [ ] 高频改动已附同场景前后量化证据及 3 秒 sample 热点，已复核交互与回归。非高频变更已说明理由。

请在下方填写脱敏结果。静置与普通伴随分行说明环境、窗口数、时长、CPU% 与 Mach 发送/秒的均值和 P95、热点符号及结论。适用时另列冷启动、多屏和 Dock。缺证或超预算不得放行。

- 性能结论（高频路径写明前后数据，非高频路径说明原因）
