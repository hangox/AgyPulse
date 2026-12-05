import Foundation

/// 开放式自定义宠物协议说明文档、内置创作模板与一键 AI 造宠提示词
public enum ComposerStatusBarPetTemplates {
    public static let sampleCyberCatJSON: String = """
    {
      "version": 1,
      "id": "cyber_cat",
      "name": "赛博夜猫",
      "shortName": "夜猫",
      "subtitle": "霓虹紫电毛色，最爱半夜陪你改 Bug",
      "species": "cat",
      "appearance": {
        "mode": "parametric",
        "emoji": "🐱",
        "parametric": {
          "furHex": "#7C3AED",
          "bellyHex": "#F5F3FF",
          "markingHex": "#C084FC",
          "collarHex": "#22D3EE",
          "eyeHex": "#FDE047",
          "earStyle": "pointed",
          "tailStyle": "longCat",
          "pattern": "tabby"
        }
      },
      "treat": {
        "kind": "emoji",
        "label": "能量电池",
        "emoji": "🔋"
      },
      "behavior": {
        "celebrationStyle": "tieredCeremony",
        "sleepDelaySec": 22,
        "speedMultiplier": 1.12,
        "enableBubbles": true
      },
      "speech": {
        "idle": ["夜猫待机中…"],
        "thinking": ["量子推演方案中…"],
        "streamingFast": ["火力全开，冲呀！"],
        "completedLight": ["小活搞定 ✨"],
        "completedHeavy": ["大工程上线！完美收工～"]
      }
    }
    """

    public static let guideMarkdown: String = """
    # AgyPulse 屋顶自定义萌宠协议 (`pet.json`)

    将宠物配置放于 `~/.config/agypulse/pets/<pet-id>/pet.json` 后会自动热重载出现在设置页图鉴与右键菜单中。
    `<pet-id>` 仅允许字母/数字起始，可包含字母、数字、`-` 和 `_`（最长 64 字符）。

    ## 支持的 3 种外观模式 (`appearance.mode`)
    1. `parametric`：参数化捏宠（自动融入内置 3D Emoji / 卡通 / 微像素画风），可定制 `furHex` / `bellyHex` / `markingHex` /
       `collarHex` / `eyeHex`、`earStyle`（`pointed` | `floppy`）、`tailStyle`
       （`longCat` | `fluffyCat` | `stubbyCorgi` | `curlyShiba` | `huskyTail` | `goldenTail`）、
       `pattern`（`solid` | `tabby` | `calico` | `mask` | `corgiButt`）。
    2. `emoji`：直接填入任意 Unicode Emoji（如 `🦊`、`🐼`、`🦖`、`👾`、`🧛`）。
    3. `pixelMatrix`：自定义像素点阵，在 `palette` 定义字符到 `#RRGGBB` 色板（`.` 为透明），`frames` 填入 `8×8 ～ 32×24` 字符画数组。

    ## 完成庆祝、物理步态与专属台词
    - `behavior.celebrationStyle`：`tieredCeremony`（默认分档仪式感）| `gentleBow`（极简鞠躬）| `joyfulSprint`（元气撒欢）| `off`
    - `behavior.gaitProfile`：`quadruped`（四足小跑，默认）| `zombieShuffle`（丧尸蹒跚）
      | `jiangshiHop`（僵尸蹦跳）| `dribbleBounce`（双足运球）| `sleighGlide`（雪橇滑行）
    - `behavior.supportsTalismanFreeze`：`true` / `false`（是否开启单击贴符定身 1.5s 与再点揭符互动）
    - `speech` 支持场景：`idle`, `thinking`, `streaming`, `streamingFast`, `tool`,
      `compacting`, `criticalContext`, `wakeUp`, `comboCheer`, `treat`, `completedLight`, `completedHeavy`

    ## 示例配置
    ```json
    \(sampleCyberCatJSON)
    ```
    """

    public static func copyableAIPrompt() -> String {
        """
        请帮我为 AgyPulse 屋顶宠物创建一个自定义角色包，落盘到 `~/.config/agypulse/pets/<pet-id>/pet.json`（无需改源码，保存即自动热重载）。

        规则约束：
        1. `<pet-id>` 仅用英文字母/数字/连字符/下划线（正则 `^[A-Za-z0-9][A-Za-z0-9_-]{0,63}$`），目录名与 `id` 字段一致；
        2. `species` 可填 `cat`、`dog` 或通用 `custom`；
        3. `appearance.mode` 支持：
           - `parametric`：用 `furHex/bellyHex/markingHex/collarHex/eyeHex` 捏出专属猫狗；
           - `emoji`：直接用单个 Emoji（如 🦊/🐼/🦕/👾/🧟）；
           - `pixelMatrix`：24×16 字符像素矩阵（`.` 为透明，其余字母在 `palette` 映射 `#RRGGBB`）；
        4. 可在 `treat` 定制专属零食（如 `{"kind":"emoji","label":"小电池","emoji":"🔋"}`），
           并在 `behavior.celebrationStyle` 选 `tieredCeremony`/`gentleBow`/`joyfulSprint`；
        5. 在 `speech` 中编写鲜明人设短台词（每句建议 ≤ 14 字），特别是 `completedLight` 与 `completedHeavy`（任务完成庆祝台词）。

        参考模板：
        ```json
        \(sampleCyberCatJSON)
        ```
        请先询问或按我描述的角色性格生成 JSON 并写入对应 `~/.config/agypulse/pets/<pet-id>/pet.json`。
        """
    }
}
