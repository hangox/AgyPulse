import Foundation

/// 窗口大宠物开放自定义皮肤协议说明文档、内置模板与一键 AI 造宠提示词
public enum CornerPetCustomSkinTemplates {
    public static let minimalSkinJSONSample: String = """
    {
      "schemaVersion": 1,
      "displayNameZh": "招财柴犬",
      "displayNameEn": "Lucky Shiba",
      "symbolName": "dog.fill",
      "eyeStyle": "canine",
      "bodyImage": "body.png",
      "liveEyesEnabled": false
    }
    """

    public static let dualModeSkinJSONSample: String = """
    {
      "schemaVersion": 1,
      "displayNameZh": "招财柴犬",
      "displayNameEn": "Lucky Shiba",
      "symbolName": "dog.fill",
      "eyeStyle": "canine",
      "bodyImage": "body.png",
      "liveEyesEnabled": false,
      "sidePeek": {
        "image": "side-peek/body.png",
        "baseWidthPt": 144,
        "baseHeightPt": 144,
        "wallAnchorNormalizedX": 0.9375,
        "liveEyesEnabled": false
      }
    }
    """

    public static let guideMarkdown: String = """
    # AgyPulse 窗口大宠物自定义皮肤规范 (`skin.json`)

    将任意自定义角色文件夹放到 `~/.config/agypulse/corner-pets/<skin-id>/`，保存后自动热重载，
    立即出现在「设置 → 窗口大宠物」与桌面宠物右键菜单中。
    `<skin-id>` 仅允许英文字母或数字开头，可包含字母、数字、`-` 与 `_`（最长 64 字符），且不能与内置角色 ID 重名。

    ---

    ## 三档渐进式接入方案

    ### Tier 1 · 极简 1 图版（零门槛，推荐入门）
    仅需放入 1 张透明底 PNG 图片 `body.png`（甚至连 `skin.json` 都可省略，会自动按文件夹名加载！）：
    - 自动保留原画眼睛（`liveEyesEnabled = false`），绝不会叠出错位活眼或错位眼睑；
    - 自动扫描图片底部非透明像素下沿，精准对齐窗沿（`pawAnchorNormalizedY`），不悬空也不半截陷落；
    - 开箱享受呼吸律动、摸头欢呼、打字轻晃、靠近缩回避让、像素级透明穿透与四边停靠。

    ### Tier 2 · 顶沿 + 侧探双形态（2 张图）
    在 Tier 1 基础上增加 `side-peek/body.png`（可在 `skin.json` 声明 `sidePeek`，也可自动识别该路径）：
    - 当大宠物自动或手动停靠在窗口左右外侧时，自动切换为「正立歪头扶框」专属侧探图，不再直接旋转 90°。

    ### Tier 3 · 旗舰 2.5D 可动骨骼（完整分层）
    完整支持 `CornerPetRigSpec` 全部字段（`rig-layers/` + `side-peek/` + `eyes`）：
    - 拆出 `base-head-body.png`（挖空无瞳眼眶底图）、`ear-left.png`、`ear-right.png`、`paw-left.png`、`paw-right.png`；
    - 配置 `eyes.left` / `eyes.right` 归一化中心与半径（支持左右不同 `irisRingColorHex` 异瞳）；
    - 激活 120Hz 球面眼球鼠标追踪、眨眼/眯眼笑、打字双爪交替跟拍与耳尖微颤。

    ---

    ## 贴图设计黄金尺寸

    1. **顶沿主图 (`body.png`)**：
       - 推荐画布：`768 × 512` 透明 RGBA PNG（3:2 横版），人物/动物居中。
       - 双爪底沿压在画布底部约 `92%`（`y ≈ 475 / 512`）的隐形水平窗沿线上。
       - **重要**：务必直接导出带透明 Alpha 通道的 PNG（尤其是白色/浅色毛发角色），避免白底抠图咬掉亮部绒毛。
    2. **侧探主图 (`side-peek/body.png`)**：
       - 推荐画布：`512 × 512` 透明 RGBA PNG，角色头朝左、向左歪头约 `35°`。
       - 右侧躯体切平线紧贴 `x = 480 / 512`（`wallAnchorNormalizedX = 0.9375`），第 `480..511` 列保持全透明；
       - 实体高度占画布约 `360px`（`360 / 512`），左右双爪在右缘一上一下扶住窗框且指尖不越过 `x = 480`。

    ---

    ## 极简 `skin.json` 示例

    ```json
    \(minimalSkinJSONSample)
    ```

    ## 顶沿 + 侧探双形态示例

    ```json
    \(dualModeSkinJSONSample)
    ```
    """

    /// 模式 A：直接粘贴给生图 AI（ChatGPT / Gemini / Midjourney / 即梦等）的贴图生成提示词
    public static func imageGenerationAIPrompt() -> String {
        """
        请帮我生成一套用于桌面悬浮窗边缘陪伴宠物（CornerPet）的 3D 卡通角色透明贴图。
        角色设定：【在这里填写你想要的品种、毛色、配饰与神态，例如：戴圆框眼镜的奶油布偶猫 / 系绿围巾的小柴犬】。

        请分两张生成，并严格遵守以下构图与透明背景规范：

        【图 1 · 窗口顶部趴墙图（`body.png`）】
        - 尺寸比例：`768 × 512`（3:2 横版），纯透明背景（PNG RGBA Transparent Background），绝对不要画桌子、墙面、文字或地面投影。
        - 构图姿态：对称正面半身大头视角，角色居中，可爱圆润的毛绒 3D Pixar / 潮玩盲盒质感，眼神灵动看着屏幕前方。
        - 关键锚点：两只前爪自然搭在画面底部约 92% 高度的一条隐形水平窗沿线上，头部和耳朵完整留在画布内不能被裁切；若角色包含白色/浅色毛发，请确保直接输出透明底而非纯白底。

        【图 2 · 窗口左侧外沿歪头侧探图（`side-peek/body.png`，可选但强烈推荐）】
        - 尺寸比例：`512 × 512`（1:1 正方），纯透明背景（PNG RGBA Transparent Background），无墙体纹理和阴影。
        - 构图姿态：同一个角色头朝左方、向左歪头约 35° 从右侧一条隐形垂直窗框后探出头和半边身子，人物实体高度占画布约 70%。
        - 关键锚点：最右侧边缘必须在靠近右边约 93.75%（x≈480/512）处形成一条齐整的垂直切平线（该线右侧保持全透明），两只前爪一上一下清晰扶住这条隐形垂直窗沿线且指尖不越线。
        """
    }

    /// 模式 B：直接粘贴给 AI 编程助手（Antigravity / Claude Code / Codex）的全自动制作与落盘指令
    public static func agentFullBuildAIPrompt() -> String {
        """
        请帮我为 AgyPulse 窗口大宠物全自动制作一个自定义皮肤包，并直接落盘到：
        `~/.config/agypulse/corner-pets/<skin-id>/`（无需改动任何源码，保存后 App 会自动热重载）。

        我想做的角色是：【在这里描述角色，例如：一只戴着酷炫墨镜、性格慵懒的橘猫】。

        请严格按以下规范生成图片并写入 `skin.json`：
        1. `<skin-id>` 使用小写字母、数字和连字符（正则 `^[A-Za-z0-9][A-Za-z0-9_-]{0,63}$`），不能与内置角色重名
           （已占用：`golden-cat`, `corgi-red-scarf`, `corgi-caramel-bowtie`, `husky-heterochromia`, `samoyed-smile`）。
        2. 准备图片素材（建议直接使用原生透明 RGBA PNG，白毛角色禁止先生成纯白底再硬抠）：
           - 必选顶沿图 `body.png`：`768 × 512` 透明 PNG，角色居中正视，头耳完整不截断，双爪平搭底部 ~92% 水平隐形窗沿；
           - 推荐侧探图 `side-peek/body.png`：`512 × 512` 透明 PNG，同一角色从右侧 `x=480/512` 隐形垂线向左歪头 35° 探出，双爪扶住 `x=480` 不越线（实体高约 360px）；
           - 进阶（可选 Tier 3）：若想开启 120Hz 活眼与打字抬爪，可拆出 `rig-layers/`
             （`base-head-body.png` 挖空眼孔、`ear-left.png`、`ear-right.png`、`paw-left.png`、`paw-right.png`），并填充 `eyes` 与 `layeredRig` 归一化坐标。
        3. 若保留原画自带的精致眼睛（不额外挖眼），务必在 `skin.json` 与 `sidePeek` 中显式设置 `"liveEyesEnabled": false`，避免叠加程序化眼球。
        4. `skin.json` 参考模板（Tier 2 顶沿+侧探）：
        ```json
        \(dualModeSkinJSONSample)
        ```
        请先确定 `<skin-id>` 与视觉风格，生成/处理透明贴图并写入对应目录文件，最后检查尺寸与透明通道确保可用。
        """
    }
}
