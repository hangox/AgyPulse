import Foundation

/// 输入框状态条动态化配置模板、Bun 示例脚本与 AI 协议指南文本库
public enum ComposerStatusBarTemplates {
    /// 与内置默认一致的初始声明式 statusline.json 模板
    public static let defaultDeclarativeConfigText: String = """
        {
          "version": 1,
          "enabled": true,
          "style": {
            "rowHeight": 26,
            "cornerRadius": 9,
            "itemSpacing": 7,
            "fontSize": 10.5,
            "showActivityDot": true,
            "showDividers": true
          },
          "options": {
            "quotaDisplay": "remaining",
            "quotaResetFormat": "countdown",
            "quotaModelPriority": "preselectedFirst",
            "contextCapMode": "inherit"
          },
          "rows": [
            {
              "items": [
                { "type": "context", "showDetail": true },
                { "type": "quota_5h", "showDetail": true },
                { "type": "quota_weekly", "showDetail": true },
                { "type": "cache", "minWidth": 450 },
                { "type": "compact", "hideWhenZero": true, "minWidth": 560 },
                { "type": "session", "minWidth": 730 },
                { "type": "speed", "align": "right" }
              ]
            }
          ]
        }
        """

    public static func defaultDeclarativeConfigJSON() -> String {
        defaultDeclarativeConfigText
    }

    /// 供用户直接由 AI 修改或自定义的 Bun/TypeScript 脚本模板（对齐 agy-statusline 协议）
    public static let sampleBunScriptText: String = #"""
        #!/usr/bin/env bun
        /**
         * AgyPulse 输入框顶部状态条自定义脚本示例
         * 标准协议：从 stdin 读取 JSON 快照 -> 向 stdout 输出结构化多行 JSON（或直接打印带 ANSI 颜色文本）
         */
        interface InputSnapshot {
          available_width: number;
          is_dark: boolean;
          active_model: string;
          preselected_model: string | null;
          activity_state: string;
          context: { tokens: number; cap_tokens: number; used_pct: number };
          compact: { count: number; last_duration_sec: number | null };
          cache: { hit_rate_pct: number };
          session: { total_tokens: number; duration_sec: number; step_count: number };
          speed: { latest_tps: number; avg_tps: number; peak_tps: number };
          quotas: Array<{
            id: string;
            group: string;
            window: string;
            remaining_pct: number;
            used_pct: number;
            reset_time: string;
            reset_in_seconds: number | null;
          }>;
        }

        function fmtTok(n: number): string {
          if (n >= 1_000_000) return `${(n / 1_000_000).toFixed(2)}M`;
          if (n >= 1_000) return `${(n / 1_000).toFixed(1)}k`;
          return String(Math.round(n));
        }

        function fmtDur(sec: number | null): string {
          if (!sec || sec <= 0) return "";
          const s = Math.round(sec);
          if (s < 60) return `${s}s`;
          const m = Math.floor(s / 60);
          return m < 60 ? `${m}m` : `${Math.floor(m / 60)}h${m % 60}m`;
        }

        function fmtClock(iso: string, is5h: boolean): string {
          const ts = Date.parse(iso);
          if (!Number.isFinite(ts)) return "";
          const diff = ts - Date.now();
          if (is5h || diff <= 86_400_000) {
            const d = new Date(ts);
            return `${String(d.getHours()).padStart(2, "0")}:${String(d.getMinutes()).padStart(2, "0")}`;
          }
          return `${(diff / 86_400_000).toFixed(1).replace(/\.0$/, "")}d`;
        }

        const raw = await new Response(Bun.stdin.stream()).text();
        const data = JSON.parse(raw || "{}") as InputSnapshot;
        const modelHint = (data.preselected_model || data.active_model || "").toLowerCase();
        const prefersClaude = /claude|gpt|opus|sonnet/.test(modelHint);
        const buckets = data.quotas.filter(q => {
          const g = `${q.group} ${q.id}`.toLowerCase();
          return prefersClaude ? /claude|gpt|3p/.test(g) : /gemini/.test(g);
        });
        const q5h = buckets.find(b => b.window.toLowerCase() === "5h");
        const qWeek = buckets.find(b => b.window.toLowerCase().startsWith("week"));

        const items: Array<Record<string, unknown>> = [
          {
            id: "context",
            label: "上下文",
            value: `${Math.round(data.context.used_pct)}%`,
            detail: `${fmtTok(data.context.tokens)}/${fmtTok(data.context.cap_tokens)}`,
            tone: data.context.used_pct >= 85 ? "critical" : data.context.used_pct >= 70 ? "warning" : "healthy",
          },
        ];

        if (q5h) {
          const used = Math.round(q5h.used_pct);
          items.push({
            id: "quota_5h",
            label: prefersClaude ? "Claude 5h" : "Gemini 5h",
            value: `用${used}%`,
            detail: fmtClock(q5h.reset_time, true),
            tone: used >= 90 ? "critical" : used >= 75 ? "warning" : "healthy",
          });
        }
        if (qWeek) {
          const used = Math.round(qWeek.used_pct);
          items.push({
            id: "quota_weekly",
            label: "周",
            value: `用${used}%`,
            detail: fmtClock(qWeek.reset_time, false),
            tone: used >= 90 ? "critical" : used >= 75 ? "warning" : "healthy",
          });
        }
        if (data.compact.count > 0) {
          const d = fmtDur(data.compact.last_duration_sec);
          items.push({
            id: "compact",
            label: "压缩",
            value: d ? `${data.compact.count}(${d})` : `${data.compact.count}次`,
            tone: "compacting",
          });
        }
        items.push({
          id: "cache",
          label: "缓存",
          value: `${Math.round(data.cache.hit_rate_pct)}%`,
          tone: data.cache.hit_rate_pct >= 70 ? "healthy" : "neutral",
        });
        if (data.available_width >= 660) {
          items.push({
            id: "session",
            label: "会话",
            value: fmtTok(data.session.total_tokens),
            tone: "neutral",
          });
        }
        items.push({
          id: "speed",
          value: data.speed.latest_tps > 0 ? `${Math.round(data.speed.latest_tps)} t/s` : "– t/s",
          tone: "accent",
          align: "right",
        });

        console.log(JSON.stringify({ rows: [{ items }] }));
        """#

    public static func sampleBunScriptTS() -> String {
        sampleBunScriptText
    }

    /// 供 AI 阅读的协议手册（STATUSLINE_GUIDE.md）
    public static let aiGuideMarkdownText: String = """
        # AgyPulse 输入框顶部状态条自定义指南

        配置文件路径：`~/.config/agypulse/statusline.json`（修改保存后自动热重载，无需重启 AgyPulse）。
        将 `"enabled": false` 或删除配置文件即可恢复内置默认样式。

        ## 模式一：声明式 JSON（无需编写脚本）
        - `options`:
          - `quotaDisplay`: `"remaining"`（剩93%）或 `"used"`（用7%）
          - `quotaResetFormat`: `"countdown"`（3h39m / 4d18h）或 `"clock"`（01:38 / 4.8d）
          - `quotaModelPriority`: `"sessionFirst"` 或 `"preselectedFirst"`（下拉框切模型即时切配额）
          - `contextCapMode`: `"inherit"` | `"practical500k"` | `"practical512k"` | `"modelWindow"`
        - `style`:
          - `rowHeight` (20~36), `rowSpacing` (0~8), `cornerRadius` (4~16)
          - `horizontalPadding`, `itemSpacing`, `fontSize`, `labelFontSize`, `detailFontSize`
          - `showActivityDot`, `showDividers`, `maxWidth` (260~2400，默认自动匹配输入框宽度), `backgroundTintHex`, `borderTintHex`
        - `rows`（最多 3 行）里的 `items` 支持 `type`：
          `context`, `quota_5h`, `quota_weekly`, `quota_gemini_5h`, `quota_gemini_weekly`,
          `quota_claude_5h`, `quota_claude_weekly`, `cache`, `compact`, `session`, `duration`, `model`, `speed`, `text`
        - 单项可选字段：
          - `label`, `text`（支持 `{{model}}`、`{{context_pct}}`、`{{compact_count}}`、`{{compact_duration}}`、`{{speed}}` 等）
          - `detail`, `showDetail`, `hideWhenZero`, `minWidth`, `align` (`"left" | "right"`)
          - `tone` (`neutral|accent|healthy|warning|critical|compacting`)
          - `color`, `labelColor`, `detailColor`（支持 `"#RRGGBB"` 或 `{"light":"#...","dark":"#..."}`）

        ## 模式二：外部 `command` 脚本（对齐 agy-statusline）
        在 `statusline.json` 配置 `"command": "bun ~/.config/agypulse/statusline.ts"`、`timeoutMs`（1500）、`minIntervalMs`（350）。
        - **stdin JSON 字段**：
          `schema_version`, `timestamp_ms`, `available_width`, `is_dark`, `active_model`, `preselected_model`,
          `activity_state`, `context { tokens, cap_tokens, used_pct }`, `compact { count, last_duration_sec }`,
          `cache { hit_rate_pct }`, `session { total_tokens, input_tokens, cached_tokens, output_tokens, duration_sec }`,
          `speed { latest_tps, avg_tps, peak_tps }`, `quotas [{ id, group, window, remaining_pct, used_pct, reset_time }]`
        - **stdout 输出**：
          推荐输出 `{ "rows": [{ "items": [...] }], "tooltip": "...", "style": {...} }`；
          若输出普通文本/ANSI 24-bit 彩色多行文本，AgyPulse 也会自动按 `|` / `｜` 与换行解析渲染。
        """

    public static func aiGuideMarkdown() -> String {
        aiGuideMarkdownText
    }

    /// 供用户一键复制发给 AI 的提示词
    public static func copyableAIPrompt(
        configDirPath: String = ComposerStatusBarConfigPaths.defaultDirectoryURL().path
    ) -> String {
        if L10n.isEnglish {
            return """
                Please read \(configDirPath)/STATUSLINE_GUIDE.md and \(configDirPath)/statusline.json first, \
                then help me customize the AgyPulse composer status bar config or \(configDirPath)/statusline.ts script: \
                (Add your requirements here, e.g., two-row layout, show used quota percentage \
                and reset clock, show compact count and duration, etc.)
                """
        }
        return """
            请先阅读 \(configDirPath)/STATUSLINE_GUIDE.md 和 \(configDirPath)/statusline.json，\
            然后帮我修改 AgyPulse 输入框顶部状态条配置或 \(configDirPath)/statusline.ts 脚本：\
            （在这里补充你的样式要求，例如：双行显示、配额显示已用百分比和重置时刻、展示完整压缩次数与耗时等）
            """
    }
}

/// 配置文件按需初始化与安全回退工具
public enum ComposerStatusBarConfigBootstrap {
    /// 仅当配置文件或指南尚不存在时写入默认模板（绝不覆盖已有配置）
    @discardableResult
    public static func ensureConfigAndGuideExist(
        homeDir: URL = FileManager.default.homeDirectoryForCurrentUser,
        fileManager: FileManager = .default
    ) throws -> URL {
        let dirURL = ComposerStatusBarConfigPaths.defaultDirectoryURL(homeDir: homeDir)
        let configURL = ComposerStatusBarConfigPaths.configFileURL(homeDir: homeDir)
        let guideURL = ComposerStatusBarConfigPaths.guideFileURL(homeDir: homeDir)

        try fileManager.createDirectory(at: dirURL, withIntermediateDirectories: true)
        if !fileManager.fileExists(atPath: guideURL.path) {
            try ComposerStatusBarTemplates.aiGuideMarkdown()
                .write(to: guideURL, atomically: true, encoding: .utf8)
        }
        if !fileManager.fileExists(atPath: configURL.path) {
            try ComposerStatusBarTemplates.defaultDeclarativeConfigJSON()
                .write(to: configURL, atomically: true, encoding: .utf8)
        }
        return configURL
    }

    /// 生成 Bun 脚本示例并在 statusline.json 中启用该 command（保留其余已有样式选项）
    @discardableResult
    public static func ensureSampleScriptAndEnable(
        homeDir: URL = FileManager.default.homeDirectoryForCurrentUser,
        fileManager: FileManager = .default
    ) throws -> URL {
        let configURL = try ensureConfigAndGuideExist(homeDir: homeDir, fileManager: fileManager)
        let scriptURL = ComposerStatusBarConfigPaths.sampleScriptURL(homeDir: homeDir)
        if !fileManager.fileExists(atPath: scriptURL.path) {
            try ComposerStatusBarTemplates.sampleBunScriptTS()
                .write(to: scriptURL, atomically: true, encoding: .utf8)
        }

        var config: ComposerStatusBarConfig
        if let existingData = try? Data(contentsOf: configURL),
           let decoded = try? ComposerStatusBarConfig.decode(from: existingData) {
            config = decoded
        } else {
            config = ComposerStatusBarConfig()
        }
        config.version = config.version ?? 1
        config.enabled = true
        config.command = "bun \"\(scriptURL.path)\""
        try writeConfigAtomically(config, to: configURL)
        return scriptURL
    }

    /// 停用自定义配置切回内置默认：可解析配置设 `enabled: false`，损坏文件移入系统废纸篓备份
    public static func disableCustomConfig(
        homeDir: URL = FileManager.default.homeDirectoryForCurrentUser,
        fileManager: FileManager = .default
    ) throws {
        let configURL = ComposerStatusBarConfigPaths.configFileURL(homeDir: homeDir)
        guard fileManager.fileExists(atPath: configURL.path) else { return }

        if let data = try? Data(contentsOf: configURL),
           var decoded = try? ComposerStatusBarConfig.decode(from: data) {
            decoded.enabled = false
            try writeConfigAtomically(decoded, to: configURL)
        } else {
            try fileManager.trashItem(at: configURL, resultingItemURL: nil)
        }
    }

    private static func writeConfigAtomically(_ config: ComposerStatusBarConfig, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let encoded = try encoder.encode(config)
        try encoded.write(to: url, options: .atomic)
    }
}
