#!/usr/bin/env bun
/**
 * AgyPulse 通用 macOS .app 打包、逐层签名、可选 Apple 公证与 Sparkle appcast 生成脚本
 *
 * 常用用法：
 *   bun scripts/build-app.ts --adhoc --no-install    # 无需付费开发者证书，本地 Ad-hoc 构建 dist/AgyPulse.app
 *   bun scripts/build-app.ts                         # 自动匹配证书构建 Universal (arm64 + x86_64) 并安装
 *   bun scripts/build-app.ts --arch arm64            # 仅构建单架构（支持 universal | arm64 | x86_64）
 *   bun scripts/build-app.ts --sign "<Identity>"     # 显式指定代码签名证书名称或 SHA-1（亦支持 AGYPULSE_SIGN_IDENTITY）
 *   bun scripts/build-app.ts --notarize              # 正式签名后提交 Apple 公证、装订票据并生成 zip + appcast.xml
 *   bun scripts/build-app.ts --no-install            # 仅输出到 dist/，不覆盖 /Applications/AgyPulse.app
 */

import {
  chmodSync,
  copyFileSync,
  existsSync,
  mkdirSync,
  readdirSync,
  readFileSync,
  rmSync,
  statSync,
  writeFileSync,
} from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const __dirname = dirname(fileURLToPath(import.meta.url));
const ROOT_DIR = resolve(__dirname, "..");
const DIST_DIR = join(ROOT_DIR, "dist");
const APP_BUNDLE = join(DIST_DIR, "AgyPulse.app");
const NOTARIZE_SUBMIT_ZIP = join(DIST_DIR, "AgyPulse-notarize.zip");
const DIST_APPCAST_XML = join(DIST_DIR, "appcast.xml");
const CONTENTS_DIR = join(APP_BUNDLE, "Contents");
const MACOS_DIR = join(CONTENTS_DIR, "MacOS");
const FRAMEWORKS_DIR = join(CONTENTS_DIR, "Frameworks");
const RESOURCES_DIR = join(CONTENTS_DIR, "Resources");
const APP_ICON_SRC = join(ROOT_DIR, "Resources", "AppIcon.icon");
const APP_ICON_NAME = "AppIcon";
const INSTALL_TARGET_APP = "/Applications/AgyPulse.app";
const DEFAULT_SPARKLE_ACCOUNT = "agypulse";
const DEFAULT_RELEASE_REPO = "hangox/AgyPulse";
const DEFAULT_ARCH_MODE: TargetArchMode = "universal";
const MIN_MACOS_DEPLOYMENT_TARGET = "14.0";
const REQUIRED_FRAMEWORKS_RPATH = "@executable_path/../Frameworks";
const SPARKLE_ARTIFACT_ROOT = join(ROOT_DIR, ".build", "artifacts", "sparkle", "Sparkle");

type TargetArchMode = "universal" | "arm64" | "x86_64";

interface SigningIdentityChoice {
  identity: string;
  label: string;
  isAdhoc: boolean;
}

interface ParsedCliOptions {
  shouldInstall: boolean;
  forceAdhoc: boolean;
  notarize: boolean;
  notaryProfile?: string;
  preferredTeamId?: string;
  noTimestamp: boolean;
  explicitSign?: string;
  archMode: TargetArchMode;
  sparkleAccount: string;
  releaseRepo: string;
  generateAppcast: boolean;
  downloadUrl?: string;
  releaseNotes?: string;
  releaseNotesFile?: string;
  releaseNotesEn?: string;
  releaseNotesEnFile?: string;
  overrideShortVersion?: string;
  overrideBuild?: string;
  overrideFeedUrl?: string;
}

interface BundleVersionMeta {
  bundleIdentifier: string;
  shortVersion: string;
  buildNumber: string;
  minSystemVersion: string;
}

/** 运行外部命令并在退出码非 0 时终止构建 */
function runStep(label: string, cmd: string[]): void {
  console.log(`[build-app] ${label}...`);
  const result = Bun.spawnSync(cmd, {
    cwd: ROOT_DIR,
    stdout: "inherit",
    stderr: "inherit",
  });
  if (result.exitCode !== 0) {
    console.error(`[build-app] 步骤失败（退出码 ${result.exitCode}）：${label}`);
    process.exit(result.exitCode || 1);
  }
}

/** 执行外部命令并返回标准输出；失败时抛出包含诊断信息的错误 */
function runCapture(cmd: string[], errorMessage: string): string {
  const result = Bun.spawnSync(cmd, { cwd: ROOT_DIR });
  if (result.exitCode !== 0) {
    const stderr = new TextDecoder().decode(result.stderr).trim();
    console.error(`[build-app] ${errorMessage}${stderr ? `：${stderr}` : ""}`);
    process.exit(result.exitCode || 1);
  }
  return new TextDecoder().decode(result.stdout).trim();
}

/** 统一读取 `--flag <value>` 或 `--flag=<value>` 参数值 */
function readCliFlagValue(rawArgs: string[], flagName: string): string | undefined {
  for (let i = 0; i < rawArgs.length; i += 1) {
    const arg = rawArgs[i];
    if (arg === flagName) {
      const nextValue = rawArgs[i + 1];
      if (!nextValue || nextValue.startsWith("--")) {
        console.error(`[build-app] ${flagName} 参数后必须提供有效值`);
        process.exit(1);
      }
      return nextValue.trim();
    }
    if (arg.startsWith(`${flagName}=`)) {
      const value = arg.slice(flagName.length + 1).trim();
      if (!value) {
        console.error(`[build-app] ${flagName}= 后必须提供有效值`);
        process.exit(1);
      }
      return value;
    }
  }
  return undefined;
}

/** 解析并校验目标架构模式 */
function resolveTargetArchMode(rawValue?: string): TargetArchMode {
  const normalized = (rawValue || DEFAULT_ARCH_MODE).trim().toLowerCase();
  if (normalized === "universal" || normalized === "arm64" || normalized === "x86_64") {
    return normalized;
  }
  console.error(`[build-app] 不支持的目标架构 "${rawValue}"，可选值：universal | arm64 | x86_64`);
  process.exit(1);
}

/** 生成传给 swift build 的 --arch 参数序列 */
function resolveSwiftArchFlags(archMode: TargetArchMode): string[] {
  switch (archMode) {
    case "universal":
      return ["--arch", "arm64", "--arch", "x86_64"];
    case "arm64":
      return ["--arch", "arm64"];
    case "x86_64":
      return ["--arch", "x86_64"];
  }
}

/** 返回目标架构模式预期包含的 Mach-O 切片列表 */
function resolveExpectedArchs(archMode: TargetArchMode): string[] {
  switch (archMode) {
    case "universal":
      return ["arm64", "x86_64"];
    case "arm64":
      return ["arm64"];
    case "x86_64":
      return ["x86_64"];
  }
}

function resolveReleaseZipName(archMode: TargetArchMode): string {
  return `AgyPulse-macOS-${archMode}.zip`;
}

function resolveReleaseZipPath(archMode: TargetArchMode): string {
  return join(DIST_DIR, resolveReleaseZipName(archMode));
}

function resolveArchDisplayLabel(archMode: TargetArchMode): string {
  switch (archMode) {
    case "universal":
      return "universal (arm64 + x86_64)";
    case "arm64":
      return "arm64 (Apple Silicon)";
    case "x86_64":
      return "x86_64 (Intel)";
  }
}

/** 解析命令行参数与环境变量 */
function parseCliOptions(rawArgs: string[]): ParsedCliOptions {
  if (rawArgs.includes("--help") || rawArgs.includes("-h")) {
    console.log(
      "用法：bun scripts/build-app.ts [--arch <universal|arm64|x86_64>] [--adhoc] [--no-install] [--sign <证书/SHA1>] [--team-id <TeamID>] [--notarize --notary-profile <profile>] [--appcast] [--sparkle-account <account>] [--release-repo <owner/repo>] [--download-url <URL>] [--release-notes <中文文本>] [--release-notes-en <英文文本>]"
    );
    console.log(
      `  --arch <模式>：目标架构，可选 universal | arm64 | x86_64（默认 ${DEFAULT_ARCH_MODE}，亦支持 AGYPULSE_ARCH）`
    );
    console.log("  --adhoc：使用临时 Ad-hoc 签名 '-'（无需付费 Apple 开发者证书）");
    console.log("  --no-install：仅生成 dist/AgyPulse.app，不拷贝覆盖 /Applications/AgyPulse.app");
    console.log("  --sign <identity>：显式指定代码签名证书名称或 SHA-1（亦支持 AGYPULSE_SIGN_IDENTITY）");
    console.log("  --team-id <TeamID>：优先匹配指定 Team ID 的证书（亦支持 AGYPULSE_TEAM_ID）");
    console.log("  --notarize：提交 Apple 公证、装订票据、打包 zip 并生成带 EdDSA 签名的 dist/appcast.xml");
    console.log("  --notary-profile <名称>：notarytool 钥匙串 profile（亦支持 AGYPULSE_NOTARY_PROFILE）");
    console.log("  --appcast：仅打包 zip 并生成 dist/appcast.xml（跳过公证，常用于本地回环测试）");
    console.log("  --skip-appcast：即使开启 --notarize 也跳过 appcast.xml 生成");
    console.log(`  --sparkle-account <名称>：Sparkle EdDSA 钥匙串账户（默认 ${DEFAULT_SPARKLE_ACCOUNT}，亦支持 AGYPULSE_SPARKLE_ACCOUNT）`);
    console.log(`  --release-repo <owner/repo>：发布仓库（默认 ${DEFAULT_RELEASE_REPO}，亦支持 AGYPULSE_RELEASE_REPO）`);
    console.log("  --release-notes <文本> / --release-notes-file <路径>：中文更新说明（同时提供英文时生成双语 appcast）");
    console.log("  --release-notes-en <文本> / --release-notes-en-file <路径>：英文更新说明（生成 xml:lang=\"en\" 节点）");
    console.log("  --no-timestamp：离网构建时关闭安全时间戳（开启 --notarize 时禁用）");
    console.log("  环境变量 AGYPULSE_ANALYTICS_HOST / AGYPULSE_POSTHOG_KEY：可选注入包内统计配置（不修改源码 Info.plist）");
    process.exit(0);
  }

  const explicitSign = readCliFlagValue(rawArgs, "--sign");
  const explicitArch = readCliFlagValue(rawArgs, "--arch");
  const explicitTeamId = readCliFlagValue(rawArgs, "--team-id");
  const explicitNotaryProfile = readCliFlagValue(rawArgs, "--notary-profile");
  const explicitSparkleAccount = readCliFlagValue(rawArgs, "--sparkle-account");
  const explicitReleaseRepo = readCliFlagValue(rawArgs, "--release-repo");

  const archMode = resolveTargetArchMode(explicitArch || process.env.AGYPULSE_ARCH);
  const preferredTeamId = explicitTeamId || process.env.AGYPULSE_TEAM_ID?.trim() || undefined;
  const notaryProfile = explicitNotaryProfile || process.env.AGYPULSE_NOTARY_PROFILE?.trim() || undefined;
  const sparkleAccount =
    explicitSparkleAccount || process.env.AGYPULSE_SPARKLE_ACCOUNT?.trim() || DEFAULT_SPARKLE_ACCOUNT;
  const releaseRepo =
    explicitReleaseRepo || process.env.AGYPULSE_RELEASE_REPO?.trim() || DEFAULT_RELEASE_REPO;
  const notarize = rawArgs.includes("--notarize");
  const skipAppcast = rawArgs.includes("--skip-appcast");
  const generateAppcast = !skipAppcast && (notarize || rawArgs.includes("--appcast"));

  return {
    shouldInstall: !rawArgs.includes("--no-install"),
    forceAdhoc: rawArgs.includes("--adhoc"),
    notarize,
    notaryProfile,
    preferredTeamId,
    noTimestamp: rawArgs.includes("--no-timestamp"),
    explicitSign: explicitSign && explicitSign.length > 0 ? explicitSign : undefined,
    archMode,
    sparkleAccount,
    releaseRepo,
    generateAppcast,
    downloadUrl: readCliFlagValue(rawArgs, "--download-url"),
    releaseNotes: readCliFlagValue(rawArgs, "--release-notes"),
    releaseNotesFile: readCliFlagValue(rawArgs, "--release-notes-file"),
    releaseNotesEn: readCliFlagValue(rawArgs, "--release-notes-en"),
    releaseNotesEnFile: readCliFlagValue(rawArgs, "--release-notes-en-file"),
    overrideShortVersion: readCliFlagValue(rawArgs, "--override-short-version"),
    overrideBuild: readCliFlagValue(rawArgs, "--override-build"),
    overrideFeedUrl: readCliFlagValue(rawArgs, "--override-feed-url"),
  };
}

/** 读取当前 Xcode/CLT 活跃 macOS SDK 版本号 */
function detectActiveMacOSSdkVersion(): string {
  const sdkVersion = runCapture(
    ["xcrun", "--show-sdk-version"],
    "无法通过 xcrun 获取当前 macOS SDK 版本"
  );
  if (!/^\d+(?:\.\d+)*$/.test(sdkVersion)) {
    console.error(`[build-app] 非预期的 macOS SDK 版本格式：${sdkVersion}`);
    process.exit(1);
  }
  return sdkVersion;
}

/** 逐架构校验 Mach-O 切片、LC_BUILD_VERSION 与 LC_RPATH，确保兼容双架构并启用原生 Liquid Glass */
function verifyBinarySdkVersion(
  binaryPath: string,
  hostSdkVersion: string,
  expectedArchs: string[]
): void {
  const lipoArchsRaw = runCapture(
    ["lipo", "-archs", binaryPath],
    `无法读取二进制架构切片 (${binaryPath})`
  );
  const actualArchs = lipoArchsRaw.split(/\s+/).filter(Boolean);
  for (const arch of expectedArchs) {
    if (!actualArchs.includes(arch)) {
      console.error(
        `[build-app] 错误：二进制 ${binaryPath} 缺少架构 "${arch}"（实际包含：${actualArchs.join(", ") || "无"}）`
      );
      process.exit(1);
    }
  }
  console.log(`[build-app] Mach-O 架构校验通过：${actualArchs.join(" + ")}`);

  const hostMajor = Number.parseInt(hostSdkVersion.split(".")[0] ?? "0", 10);
  for (const arch of expectedArchs) {
    const otoolOutput = runCapture(
      ["otool", "-arch", arch, "-l", binaryPath],
      `无法检查二进制 Mach-O 头部 (${binaryPath}, arch=${arch})`
    );
    const lines = otoolOutput.split(/\r?\n/);
    let inBuildVersion = false;
    let binarySdk: string | undefined;
    let binaryMinos: string | undefined;

    for (const line of lines) {
      if (line.includes("cmd LC_BUILD_VERSION")) {
        inBuildVersion = true;
        continue;
      }
      if (inBuildVersion && line.includes("Load command")) {
        break;
      }
      if (!inBuildVersion) continue;
      const minosMatch = line.match(/^\s*minos\s+(\S+)/);
      if (minosMatch) binaryMinos = minosMatch[1];
      const sdkMatch = line.match(/^\s*sdk\s+(\S+)/);
      if (sdkMatch) binarySdk = sdkMatch[1];
    }

    if (!binarySdk) {
      console.error(`[build-app] 二进制 (${arch}) 缺少 LC_BUILD_VERSION sdk 字段：${binaryPath}`);
      process.exit(1);
    }

    console.log(
      `[build-app] Mach-O LC_BUILD_VERSION [${arch}]：minos=${binaryMinos ?? "未知"}, sdk=${binarySdk} (宿主 SDK ${hostSdkVersion})`
    );

    const binaryMajor = Number.parseInt(binarySdk.split(".")[0] ?? "0", 10);
    if (hostMajor >= 26 && binaryMajor < 26) {
      console.error(
        `[build-app] 错误：产物 (${arch}) 链接 SDK (${binarySdk}) 低于 26.0，macOS 26+ 将关闭原生 Liquid Glass 渲染！`
      );
      process.exit(1);
    }

    if (!otoolOutput.includes(`path ${REQUIRED_FRAMEWORKS_RPATH}`)) {
      console.error(
        `[build-app] 错误：二进制 (${arch}) 缺少必需的 LC_RPATH (${REQUIRED_FRAMEWORKS_RPATH})，无法加载内嵌 Sparkle.framework！`
      );
      process.exit(1);
    }
  }
  console.log(`[build-app] Mach-O LC_RPATH 全架构校验通过：包含 ${REQUIRED_FRAMEWORKS_RPATH}`);
}

/** 定位已解析的 Sparkle.framework 路径 */
function locateSparkleFramework(binDir: string): string {
  const candidates = [
    join(binDir, "Sparkle.framework"),
    join(SPARKLE_ARTIFACT_ROOT, "Sparkle.xcframework", "macos-arm64_x86_64", "Sparkle.framework"),
  ];
  for (const candidate of candidates) {
    if (existsSync(join(candidate, "Versions", "B", "Sparkle"))) {
      return candidate;
    }
  }
  console.error(`[build-app] 找不到 Sparkle.framework，已检查：\n  - ${candidates.join("\n  - ")}`);
  process.exit(1);
}

/** 安全移除旧产物（优先使用 trash CLI，缺失时回退原生 rmSync） */
function removeExistingPath(targetPath: string): void {
  if (!existsSync(targetPath)) return;
  const trashCheck = Bun.spawnSync(["which", "trash"]);
  if (trashCheck.exitCode === 0) {
    runStep(`将旧产物移入回收站 (${targetPath})`, ["trash", targetPath]);
  } else {
    rmSync(targetPath, { recursive: true, force: true });
  }
}

/** 嵌入 Sparkle.framework 至 Contents/Frameworks */
function embedSparkleFramework(binDir: string, frameworksDir: string): void {
  const sourceFramework = locateSparkleFramework(binDir);
  const targetFramework = join(frameworksDir, "Sparkle.framework");
  mkdirSync(frameworksDir, { recursive: true });
  removeExistingPath(targetFramework);
  runStep(`嵌入 Sparkle.framework (${sourceFramework})`, [
    "/usr/bin/ditto",
    "--norsrc",
    sourceFramework,
    targetFramework,
  ]);
}

/** 安全写入包内 Info.plist 字符串键值（支持对敏感字段脱敏，绝不回显明文） */
function setBundleInfoPlistString(
  plistPath: string,
  key: string,
  value: string,
  redactInLog = false
): void {
  const displayValue = redactInLog ? `[REDACTED, length=${value.length}]` : value;
  console.log(`[build-app] 写入临时 Info.plist 字段 ${key} = ${displayValue}...`);
  const result = Bun.spawnSync(["/usr/bin/plutil", "-replace", key, "-string", value, plistPath], {
    cwd: ROOT_DIR,
    stdout: "pipe",
    stderr: "pipe",
  });
  if (result.exitCode !== 0) {
    const rawStderr = new TextDecoder().decode(result.stderr).trim();
    const safeStderr = redactInLog ? rawStderr.replaceAll(value, "[REDACTED]") : rawStderr;
    console.error(
      `[build-app] 写入 Info.plist 字段 ${key} 失败（退出码 ${result.exitCode}）${safeStderr ? `：${safeStderr}` : ""}`
    );
    process.exit(result.exitCode || 1);
  }
}

/** 从环境变量注入包内匿名统计端点与 Key（绝不修改源码 Resources/Info.plist，也绝不打印明文 Key） */
function applyAnalyticsInfoPlistIfNeeded(plistPath: string): void {
  const analyticsHost = process.env.AGYPULSE_ANALYTICS_HOST?.trim();
  const posthogKey = process.env.AGYPULSE_POSTHOG_KEY?.trim();

  if (analyticsHost) {
    setBundleInfoPlistString(plistPath, "AgyPulseAnalyticsHost", analyticsHost, false);
  }
  if (posthogKey) {
    setBundleInfoPlistString(plistPath, "AgyPulsePostHogAPIKey", posthogKey, true);
  }
}

/** 可选覆盖临时 dist 应用包 Info.plist 字段（绝不修改源码 Resources/Info.plist） */
function applyInfoPlistOverridesIfNeeded(plistPath: string, options: ParsedCliOptions): void {
  const overrides: Array<[string, string | undefined]> = [
    ["CFBundleShortVersionString", options.overrideShortVersion],
    ["CFBundleVersion", options.overrideBuild],
    ["SUFeedURL", options.overrideFeedUrl],
  ];
  for (const [key, value] of overrides) {
    if (!value) continue;
    runStep(`覆盖临时 Info.plist 字段 ${key} = ${value}`, [
      "/usr/libexec/PlistBuddy",
      "-c",
      `Set :${key} ${value}`,
      plistPath,
    ]);
  }
  applyAnalyticsInfoPlistIfNeeded(plistPath);
}

/** 读取最终 Info.plist 的 Bundle ID 与版本元数据 */
function readBundleVersionMeta(plistPath: string): BundleVersionMeta {
  const readKey = (key: string): string =>
    runCapture(
      ["/usr/libexec/PlistBuddy", "-c", `Print :${key}`, plistPath],
      `读取 Info.plist 字段 ${key} 失败`
    ).trim();
  return {
    bundleIdentifier: readKey("CFBundleIdentifier"),
    shortVersion: readKey("CFBundleShortVersionString"),
    buildNumber: readKey("CFBundleVersion"),
    minSystemVersion: readKey("LSMinimumSystemVersion"),
  };
}

/** 自动解析稳定代码签名身份；若本机无正式证书则优雅回退 Ad-hoc */
function resolveSigningIdentity(options: ParsedCliOptions): SigningIdentityChoice {
  if (options.forceAdhoc) {
    console.warn("[build-app] 提示：已启用 --adhoc 临时签名（每次重编后 TCC 辅助功能权限可能需要重新授权）。");
    return { identity: "-", label: "Ad-hoc (-)", isAdhoc: true };
  }

  const manualIdentity = options.explicitSign ?? process.env.AGYPULSE_SIGN_IDENTITY?.trim();
  if (manualIdentity) {
    if (manualIdentity === "-") {
      return { identity: "-", label: "Ad-hoc (-)", isAdhoc: true };
    }
    return { identity: manualIdentity, label: manualIdentity, isAdhoc: false };
  }

  const securityOutput = runCapture(
    ["security", "find-identity", "-v", "-p", "codesigning"],
    "查询本地钥匙串代码签名证书失败"
  );
  const candidates: Array<{ sha1: string; name: string }> = [];
  for (const line of securityOutput.split(/\r?\n/)) {
    const match = line.match(/^\s*\d+\)\s+([0-9A-Fa-f]{40})\s+"([^"]+)"/);
    if (match) {
      candidates.push({ sha1: match[1], name: match[2] });
    }
  }

  if (options.preferredTeamId) {
    const teamDevId = candidates.find(
      (item) =>
        item.name.includes("Developer ID Application") && item.name.includes(options.preferredTeamId!)
    );
    if (teamDevId) {
      return {
        identity: teamDevId.sha1,
        label: `${teamDevId.name} [${teamDevId.sha1.slice(0, 8)}]`,
        isAdhoc: false,
      };
    }
  }

  const anyDevId = candidates.find((item) => item.name.includes("Developer ID Application:"));
  if (anyDevId) {
    return {
      identity: anyDevId.sha1,
      label: `${anyDevId.name} [${anyDevId.sha1.slice(0, 8)}]`,
      isAdhoc: false,
    };
  }

  if (options.preferredTeamId) {
    const teamAppleDev = candidates.find(
      (item) => item.name.includes("Apple Development:") && item.name.includes(options.preferredTeamId!)
    );
    if (teamAppleDev) {
      return {
        identity: teamAppleDev.sha1,
        label: `${teamAppleDev.name} [${teamAppleDev.sha1.slice(0, 8)}]`,
        isAdhoc: false,
      };
    }
  }

  const anyAppleDev = candidates.find((item) => item.name.includes("Apple Development:"));
  if (anyAppleDev) {
    return {
      identity: anyAppleDev.sha1,
      label: `${anyAppleDev.name} [${anyAppleDev.sha1.slice(0, 8)}]`,
      isAdhoc: false,
    };
  }

  console.warn(
    "[build-app] 提示：本地钥匙串未找到可用代码签名证书，将自动回退至 Ad-hoc '-' 签名。"
  );
  return { identity: "-", label: "Ad-hoc fallback (-)", isAdhoc: true };
}

/** 调用 Xcode actool 编译原生 Liquid Glass AppIcon.icon，生成 Assets.car 与回退 .icns */
function compileAppIcon(resourcesDir: string): void {
  if (!existsSync(APP_ICON_SRC)) {
    console.error(`[build-app] 缺少原生图标资源包：${APP_ICON_SRC}`);
    process.exit(1);
  }

  const tmpDir = join(DIST_DIR, ".actool-build");
  removeExistingPath(tmpDir);
  mkdirSync(tmpDir, { recursive: true });

  const partialPlistPath = join(tmpDir, "partial.plist");
  runStep(`编译原生 App Icon (${APP_ICON_SRC})`, [
    "xcrun",
    "actool",
    APP_ICON_SRC,
    "--compile",
    tmpDir,
    "--output-format",
    "human-readable-text",
    "--notices",
    "--warnings",
    "--errors",
    "--output-partial-info-plist",
    partialPlistPath,
    "--app-icon",
    APP_ICON_NAME,
    "--include-all-app-icons",
    "--enable-on-demand-resources",
    "NO",
    "--development-region",
    "zh_CN",
    "--target-device",
    "mac",
    "--minimum-deployment-target",
    MIN_MACOS_DEPLOYMENT_TARGET,
    "--platform",
    "macosx",
  ]);

  const compiledAssetsCar = join(tmpDir, "Assets.car");
  const compiledIcns = join(tmpDir, `${APP_ICON_NAME}.icns`);
  for (const artifact of [compiledAssetsCar, compiledIcns]) {
    if (!existsSync(artifact) || statSync(artifact).size <= 0) {
      console.error(`[build-app] actool 编译缺失或输出为空：${artifact}`);
      process.exit(1);
    }
  }

  copyFileSync(compiledAssetsCar, join(resourcesDir, "Assets.car"));
  copyFileSync(compiledIcns, join(resourcesDir, `${APP_ICON_NAME}.icns`));
  removeExistingPath(tmpDir);
}

/** 校验并拷贝 Resources/*.lproj 本地化目录至应用包 Contents/Resources */
function copyLocalizationResources(resourcesDir: string): void {
  const sourceResourcesDir = join(ROOT_DIR, "Resources");
  const lprojEntries = readdirSync(sourceResourcesDir)
    .filter((entry) => entry.endsWith(".lproj"))
    .filter((entry) => statSync(join(sourceResourcesDir, entry)).isDirectory())
    .sort();

  for (const entry of lprojEntries) {
    const srcDir = join(sourceResourcesDir, entry);
    const dstDir = join(resourcesDir, entry);
    const stringsPath = join(srcDir, "InfoPlist.strings");
    if (existsSync(stringsPath)) {
      runStep(`校验本地化字符串语法 (${entry}/InfoPlist.strings)`, ["plutil", "-lint", stringsPath]);
    }
    runStep(`拷贝本地化资源 (${entry})`, ["/usr/bin/ditto", "--norsrc", srcDir, dstDir]);
  }
}

/** 若存在 Resources/CornerPet，将其完整拷贝至应用包 Contents/Resources/CornerPet */
function copyCornerPetResources(resourcesDir: string): void {
  const cornerPetSrcDir = join(ROOT_DIR, "Resources", "CornerPet");
  if (!existsSync(cornerPetSrcDir) || !statSync(cornerPetSrcDir).isDirectory()) {
    return;
  }
  const cornerPetDstDir = join(resourcesDir, "CornerPet");
  runStep("拷贝窗口边缘萌宠纹理与骨骼资源 (CornerPet)", [
    "/usr/bin/ditto",
    "--norsrc",
    cornerPetSrcDir,
    cornerPetDstDir,
  ]);
}

/** 若存在 Resources/SwarmDragonBoat，将其完整拷贝至应用包 Contents/Resources/SwarmDragonBoat */
function copySwarmDragonBoatResources(resourcesDir: string): void {
  const dragonBoatSrcDir = join(ROOT_DIR, "Resources", "SwarmDragonBoat");
  if (!existsSync(dragonBoatSrcDir) || !statSync(dragonBoatSrcDir).isDirectory()) {
    return;
  }
  const dragonBoatDstDir = join(resourcesDir, "SwarmDragonBoat");
  runStep("拷贝 Swarm 龙舟 2.5D 拆件纹理资源 (SwarmDragonBoat)", [
    "/usr/bin/ditto",
    "--norsrc",
    dragonBoatSrcDir,
    dragonBoatDstDir,
  ]);
}

/** 校验已签名应用包的完整性与 Designated Requirement 稳定性 */
function verifySignedBundle(
  bundlePath: string,
  choice: SigningIdentityChoice,
  bundleIdentifier: string
): void {
  const plistPath = join(bundlePath, "Contents", "Info.plist");
  runStep(`校验 Info.plist 语法 (${plistPath})`, ["plutil", "-lint", plistPath]);
  runStep(`校验应用包签名完整性 (${bundlePath})`, [
    "codesign",
    "--verify",
    "--deep",
    "--strict",
    bundlePath,
  ]);

  const requirementOutput = runCapture(
    ["codesign", "-d", "-r", "-", bundlePath],
    `读取 Designated Requirement 失败 (${bundlePath})`
  );
  console.log(`[build-app] Designated Requirement: ${requirementOutput}`);

  if (!choice.isAdhoc) {
    const hasExpectedIdentifier = requirementOutput.includes(`identifier "${bundleIdentifier}"`);
    const leaksCdHash = /\bcdhash\b/i.test(requirementOutput);
    if (!hasExpectedIdentifier || leaksCdHash) {
      console.error(
        `[build-app] 错误：正式签名生成的 Designated Requirement 不稳定，无法保证 TCC 权限跨更新保留：${requirementOutput}`
      );
      process.exit(1);
    }
  }
}

/** 执行单个二进制或嵌套包的代码签名（不加 --deep，满足 Apple 公证由内向外精确签名规范） */
function codesignSingleTarget(
  targetPath: string,
  choice: SigningIdentityChoice,
  options: ParsedCliOptions,
  labelSuffix: string
): void {
  const timestampArg = options.noTimestamp ? "--timestamp=none" : "--timestamp";
  const signArgs = choice.isAdhoc
    ? ["codesign", "--force", "--sign", "-", targetPath]
    : [
        "codesign",
        "--force",
        "--options",
        "runtime",
        timestampArg,
        "--sign",
        choice.identity,
        targetPath,
      ];
  runStep(`签名 ${labelSuffix} [${choice.label}]`, signArgs);
}

/** 清除扩展属性，避免归档混入 AppleDouble ._* 隐藏文件 */
function stripExtendedAttributes(targetPath: string): void {
  runStep(`清除扩展属性 (${targetPath})`, ["/usr/bin/xattr", "-cr", targetPath]);
}

/** 由内向外逐层签名 Sparkle 嵌套组件、主二进制与应用包 */
function signAndVerifyBundle(
  bundlePath: string,
  choice: SigningIdentityChoice,
  options: ParsedCliOptions,
  bundleIdentifier: string
): void {
  stripExtendedAttributes(bundlePath);
  const sparkleRoot = join(bundlePath, "Contents", "Frameworks", "Sparkle.framework");
  const sparkleVersionB = join(sparkleRoot, "Versions", "B");
  const nestedTargets: Array<{ path: string; label: string }> = [
    { path: join(sparkleVersionB, "XPCServices", "Installer.xpc"), label: "Sparkle Installer.xpc" },
    { path: join(sparkleVersionB, "XPCServices", "Downloader.xpc"), label: "Sparkle Downloader.xpc" },
    { path: join(sparkleVersionB, "Autoupdate"), label: "Sparkle Autoupdate" },
    { path: join(sparkleVersionB, "Updater.app"), label: "Sparkle Updater.app" },
    { path: sparkleRoot, label: "Sparkle.framework" },
    { path: join(bundlePath, "Contents", "MacOS", "AgyPulse"), label: "AgyPulse 主二进制" },
    { path: bundlePath, label: "AgyPulse.app 主包" },
  ];

  for (const target of nestedTargets) {
    if (!existsSync(target.path)) {
      console.error(`[build-app] 缺少待签名目标：${target.path}`);
      process.exit(1);
    }
    codesignSingleTarget(target.path, choice, options, target.label);
  }
  verifySignedBundle(bundlePath, choice, bundleIdentifier);
}

/** 校验分发 zip 零 AppleDouble 污染并模拟 unzip 解压复核 */
function verifyReleaseZipArchive(
  zipPath: string,
  choice: SigningIdentityChoice,
  requireNotarized: boolean,
  bundleIdentifier: string
): void {
  const zipEntriesRaw = runCapture(
    ["/usr/bin/zipinfo", "-1", zipPath],
    `读取发布归档文件列表失败 (${zipPath})`
  );
  const pollutedEntries = zipEntriesRaw
    .split(/\r?\n/)
    .map((entry) => entry.trim())
    .filter((entry) => Boolean(entry) && /(^|\/)\._|(^|\/)__MACOSX(\/|$)|(^|\/)\.DS_Store$/.test(entry));
  if (pollutedEntries.length > 0) {
    console.error(
      `[build-app] 错误：发布归档包含 ${pollutedEntries.length} 个 macOS 元数据文件：\n  - ${pollutedEntries.slice(0, 10).join("\n  - ")}`
    );
    process.exit(1);
  }
  console.log("[build-app] 归档元数据检查通过：0 个 AppleDouble (._*) / __MACOSX / .DS_Store 条目");

  const verifyRoot = join(DIST_DIR, ".zip-verify");
  removeExistingPath(verifyRoot);
  mkdirSync(verifyRoot, { recursive: true });

  try {
    runStep(`模拟标准 unzip 解压校验 (${zipPath})`, ["/usr/bin/unzip", "-q", zipPath, "-d", verifyRoot]);
    const unzippedApp = join(verifyRoot, "AgyPulse.app");
    if (!existsSync(unzippedApp)) {
      console.error(`[build-app] 错误：unzip 解压后缺少 AgyPulse.app (${unzippedApp})`);
      process.exit(1);
    }
    verifySignedBundle(unzippedApp, choice, bundleIdentifier);
    if (!choice.isAdhoc && requireNotarized) {
      runStep(`校验 unzip 解压后公证票据 (${unzippedApp})`, ["xcrun", "stapler", "validate", unzippedApp]);
      runStep(`校验分发策略 syspolicy_check (${unzippedApp})`, [
        "syspolicy_check",
        "distribution",
        unzippedApp,
      ]);
    }
  } finally {
    removeExistingPath(verifyRoot);
  }
}

/** 打包可对外分发的 zip 归档 */
function packageReleaseZip(
  bundlePath: string,
  releaseZipPath: string,
  choice: SigningIdentityChoice,
  requireNotarized: boolean,
  bundleIdentifier: string
): void {
  stripExtendedAttributes(bundlePath);
  removeExistingPath(releaseZipPath);
  runStep(`打包可分发归档 (${releaseZipPath})`, [
    "/usr/bin/ditto",
    "-c",
    "-k",
    "--norsrc",
    "--keepParent",
    bundlePath,
    releaseZipPath,
  ]);
  console.log(`[build-app] 可分发归档已生成：${releaseZipPath}`);
  verifyReleaseZipArchive(releaseZipPath, choice, requireNotarized, bundleIdentifier);
}

function escapeXml(value: string): string {
  return value
    .replaceAll("&", "&amp;")
    .replaceAll("<", "&lt;")
    .replaceAll(">", "&gt;")
    .replaceAll('"', "&quot;")
    .replaceAll("'", "&apos;");
}

function readNotesText(inlineText?: string, filePath?: string): string | undefined {
  const trimmedInline = inlineText?.trim();
  if (trimmedInline) {
    return trimmedInline;
  }
  if (!filePath) {
    return undefined;
  }
  if (!existsSync(filePath)) {
    console.error(`[build-app] 找不到更新日志文件：${filePath}`);
    process.exit(1);
  }
  const fileText = readFileSync(filePath, "utf-8").trim();
  return fileText || undefined;
}

function renderNotesListHtml(rawText: string): string {
  const lines = rawText
    .split(/\r?\n/)
    .map((line) => line.replace(/^\s*[-*•]\s*/, "").trim())
    .filter(Boolean);
  if (lines.length === 0) {
    return `<p>${escapeXml(rawText)}</p>`;
  }
  return `<ul>${lines.map((line) => `<li>${escapeXml(line)}</li>`).join("")}</ul>`;
}

function escapeCdata(content: string): string {
  return content.replaceAll("]]>", "]]]]><![CDATA[>");
}

function resolvePlatformDescriptionPair(archMode: TargetArchMode): { en: string; zh: string } {
  switch (archMode) {
    case "universal":
      return { en: "Apple Silicon & Intel", zh: "Apple Silicon 与 Intel 通用版" };
    case "arm64":
      return { en: "Apple Silicon", zh: "Apple Silicon" };
    case "x86_64":
      return { en: "Intel (x86_64)", zh: "Intel (x86_64)" };
  }
}

function buildDescriptionXmlBlock(meta: BundleVersionMeta, options: ParsedCliOptions): string {
  const zhRaw = readNotesText(options.releaseNotes, options.releaseNotesFile);
  const enRaw = readNotesText(options.releaseNotesEn, options.releaseNotesEnFile);

  if (zhRaw && enRaw) {
    const enHtml = escapeCdata(renderNotesListHtml(enRaw));
    const zhHtml = escapeCdata(renderNotesListHtml(zhRaw));
    return [
      `      <description xml:lang="en"><![CDATA[${enHtml}]]></description>`,
      `      <description xml:lang="zh-Hans"><![CDATA[${zhHtml}]]></description>`,
      `      <description xml:lang="zh"><![CDATA[${zhHtml}]]></description>`,
    ].join("\n");
  }

  if (zhRaw || enRaw) {
    const html = escapeCdata(renderNotesListHtml((zhRaw ?? enRaw)!));
    return `      <description><![CDATA[${html}]]></description>`;
  }

  const platformCopy = resolvePlatformDescriptionPair(options.archMode);
  const defaultEnHtml = escapeCdata(
    `<ul><li>AgyPulse v${escapeXml(meta.shortVersion)} (Build ${escapeXml(meta.buildNumber)}) release update</li><li>Supports macOS ${escapeXml(meta.minSystemVersion)}+ (${platformCopy.en})</li></ul>`
  );
  const defaultZhHtml = escapeCdata(
    `<ul><li>AgyPulse v${escapeXml(meta.shortVersion)} (Build ${escapeXml(meta.buildNumber)}) 正式版更新</li><li>支持 macOS ${escapeXml(meta.minSystemVersion)}+（${platformCopy.zh}）</li></ul>`
  );
  return [
    `      <description xml:lang="en"><![CDATA[${defaultEnHtml}]]></description>`,
    `      <description xml:lang="zh-Hans"><![CDATA[${defaultZhHtml}]]></description>`,
    `      <description xml:lang="zh"><![CDATA[${defaultZhHtml}]]></description>`,
  ].join("\n");
}

/** 生成并校验带 EdDSA 签名的 Sparkle appcast.xml */
function generateSignedAppcast(
  zipPath: string,
  meta: BundleVersionMeta,
  options: ParsedCliOptions
): void {
  const signUpdateBin = join(SPARKLE_ARTIFACT_ROOT, "bin", "sign_update");
  if (!existsSync(signUpdateBin)) {
    console.error(`[build-app] 找不到 Sparkle sign_update 工具：${signUpdateBin}`);
    process.exit(1);
  }

  const edSignature = runCapture(
    [signUpdateBin, "--account", options.sparkleAccount, "-p", zipPath],
    `Sparkle EdDSA 签名失败（请确认钥匙串已存在账户 "${options.sparkleAccount}" 的签名私钥）`
  );
  if (!edSignature || edSignature.length < 32) {
    console.error(`[build-app] sign_update 返回了异常的 EdDSA 签名：${edSignature}`);
    process.exit(1);
  }

  runStep(`反向校验 EdDSA 签名完整性 [account: ${options.sparkleAccount}]`, [
    signUpdateBin,
    "--account",
    options.sparkleAccount,
    "--verify",
    zipPath,
    edSignature,
  ]);

  const archiveLength = statSync(zipPath).size;
  const tagName = `v${meta.shortVersion}`;
  const releaseZipName = resolveReleaseZipName(options.archMode);
  const downloadUrl =
    options.downloadUrl ||
    `https://github.com/${options.releaseRepo}/releases/download/${tagName}/${releaseZipName}`;
  const releasePageUrl = `https://github.com/${options.releaseRepo}/releases/tag/${tagName}`;
  const pubDate = new Date().toUTCString();
  const descriptionBlock = buildDescriptionXmlBlock(meta, options);
  const hardwareRequirementsLine =
    options.archMode === "universal"
      ? ""
      : `\n      <sparkle:hardwareRequirements>${escapeXml(options.archMode)}</sparkle:hardwareRequirements>`;

  const xml = `<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle" xmlns:dc="http://purl.org/dc/elements/1.1/">
  <channel>
    <title>AgyPulse Updates</title>
    <link>${escapeXml(`https://github.com/${options.releaseRepo}`)}</link>
    <description>AgyPulse macOS Stable Updates / 正式版自动更新订阅源</description>
    <language>en</language>
    <item>
      <title>AgyPulse v${escapeXml(meta.shortVersion)}</title>
      <pubDate>${escapeXml(pubDate)}</pubDate>
      <sparkle:version>${escapeXml(meta.buildNumber)}</sparkle:version>
      <sparkle:shortVersionString>${escapeXml(meta.shortVersion)}</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>${escapeXml(meta.minSystemVersion)}</sparkle:minimumSystemVersion>${hardwareRequirementsLine}
      <sparkle:fullReleaseNotesLink>${escapeXml(releasePageUrl)}</sparkle:fullReleaseNotesLink>
${descriptionBlock}
      <enclosure
        url="${escapeXml(downloadUrl)}"
        sparkle:edSignature="${escapeXml(edSignature)}"
        length="${archiveLength}"
        type="application/octet-stream" />
    </item>
  </channel>
</rss>
`;

  writeFileSync(DIST_APPCAST_XML, xml, "utf-8");
  runStep(`校验 appcast.xml 语法 (${DIST_APPCAST_XML})`, ["xmllint", "--noout", DIST_APPCAST_XML]);
  console.log(
    `[build-app] 已生成 appcast.xml：v${meta.shortVersion} (Build ${meta.buildNumber}), length=${archiveLength}`
  );
  console.log(`[build-app] appcast 下载地址：${downloadUrl}`);
}

/** 执行 Apple 公证、装订票据、Gatekeeper 核验并产出对外分发 zip */
function notarizeAndStapleBundle(
  bundlePath: string,
  releaseZipPath: string,
  choice: SigningIdentityChoice,
  options: ParsedCliOptions,
  bundleIdentifier: string
): void {
  if (!options.notaryProfile) {
    console.error(
      "[build-app] 错误：启用 --notarize 时必须通过 --notary-profile 或 AGYPULSE_NOTARY_PROFILE 指定 notarytool 钥匙串配置名。"
    );
    process.exit(1);
  }
  if (choice.isAdhoc) {
    console.error("[build-app] 错误：Ad-hoc 签名不支持 Apple 公证，请使用 Developer ID Application 证书。");
    process.exit(1);
  }
  if (options.noTimestamp) {
    console.error("[build-app] 错误：Apple 公证强制要求开启安全时间戳，请勿传入 --no-timestamp。");
    process.exit(1);
  }

  stripExtendedAttributes(bundlePath);
  removeExistingPath(NOTARIZE_SUBMIT_ZIP);
  runStep(`打包临时公证归档 (${NOTARIZE_SUBMIT_ZIP})`, [
    "/usr/bin/ditto",
    "-c",
    "-k",
    "--norsrc",
    "--keepParent",
    bundlePath,
    NOTARIZE_SUBMIT_ZIP,
  ]);

  runStep(`提交 Apple 公证并等待结果 [profile: ${options.notaryProfile}]`, [
    "xcrun",
    "notarytool",
    "submit",
    NOTARIZE_SUBMIT_ZIP,
    "--keychain-profile",
    options.notaryProfile,
    "--wait",
  ]);
  removeExistingPath(NOTARIZE_SUBMIT_ZIP);

  runStep(`装订 Apple 公证票据 (${bundlePath})`, ["xcrun", "stapler", "staple", bundlePath]);
  runStep(`校验装订票据完整性 (${bundlePath})`, ["xcrun", "stapler", "validate", bundlePath]);

  const spctlResult = Bun.spawnSync(["spctl", "-a", "-vvv", "-t", "exec", bundlePath], {
    cwd: ROOT_DIR,
  });
  const spctlOut = [
    new TextDecoder().decode(spctlResult.stdout).trim(),
    new TextDecoder().decode(spctlResult.stderr).trim(),
  ]
    .filter(Boolean)
    .join("\n");
  console.log(`[build-app] Gatekeeper 评估 (${bundlePath}):\n${spctlOut}`);
  if (spctlResult.exitCode !== 0 || !spctlOut.includes("Notarized Developer ID")) {
    console.error("[build-app] 错误：Gatekeeper 未确认为 Notarized Developer ID！");
    process.exit(1);
  }

  packageReleaseZip(bundlePath, releaseZipPath, choice, true, bundleIdentifier);
}

function main(): void {
  const options = parseCliOptions(process.argv.slice(2));
  const sdkVersion = detectActiveMacOSSdkVersion();
  const signingChoice = resolveSigningIdentity(options);
  const archFlags = resolveSwiftArchFlags(options.archMode);
  const expectedArchs = resolveExpectedArchs(options.archMode);
  const releaseZipPath = resolveReleaseZipPath(options.archMode);

  if (options.notarize) {
    if (!options.notaryProfile) {
      console.error(
        "[build-app] 错误：--notarize 需要通过 --notary-profile 或 AGYPULSE_NOTARY_PROFILE 指定 notarytool 配置。"
      );
      process.exit(1);
    }
    if (signingChoice.isAdhoc) {
      console.error("[build-app] 错误：--notarize 要求正式 Developer ID Application 证书。");
      process.exit(1);
    }
    if (options.noTimestamp) {
      console.error("[build-app] 错误：--notarize 不能与 --no-timestamp 同时使用。");
      process.exit(1);
    }
  }

  console.log(`[build-app] 目标架构: ${resolveArchDisplayLabel(options.archMode)}`);
  console.log(`[build-app] 目标链接 SDK: macOS ${sdkVersion} (minos ${MIN_MACOS_DEPLOYMENT_TARGET})`);
  console.log(`[build-app] 代码签名身份: ${signingChoice.label}`);

  // 1. 编译 Release 二进制（链接宿主新版 SDK 以启用原生 Liquid Glass，并注入 Frameworks rpath）
  runStep(`编译 Swift Release 二进制 (${resolveArchDisplayLabel(options.archMode)})`, [
    "swift",
    "build",
    "-c",
    "release",
    ...archFlags,
    "-Xlinker",
    "-platform_version",
    "-Xlinker",
    "macos",
    "-Xlinker",
    MIN_MACOS_DEPLOYMENT_TARGET,
    "-Xlinker",
    sdkVersion,
    "-Xlinker",
    "-rpath",
    "-Xlinker",
    REQUIRED_FRAMEWORKS_RPATH,
  ]);

  const binDir = runCapture(
    ["swift", "build", "-c", "release", ...archFlags, "--show-bin-path"],
    "无法定位 Swift Release 产物目录"
  );
  const binarySrc = join(binDir, "AgyPulse");
  if (!existsSync(binarySrc)) {
    console.error(`[build-app] 找不到可执行文件：${binarySrc}`);
    process.exit(1);
  }
  verifyBinarySdkVersion(binarySrc, sdkVersion, expectedArchs);

  // 2. 组装标准 macOS .app 目录结构（含原生编译图标与内嵌 Sparkle.framework）
  mkdirSync(DIST_DIR, { recursive: true });
  removeExistingPath(APP_BUNDLE);

  console.log(`[build-app] 组装应用包：${APP_BUNDLE}`);
  mkdirSync(MACOS_DIR, { recursive: true });
  mkdirSync(FRAMEWORKS_DIR, { recursive: true });
  mkdirSync(RESOURCES_DIR, { recursive: true });

  const binaryDst = join(MACOS_DIR, "AgyPulse");
  copyFileSync(binarySrc, binaryDst);
  chmodSync(binaryDst, 0o755);

  const infoPlistSrc = join(ROOT_DIR, "Resources", "Info.plist");
  if (!existsSync(infoPlistSrc)) {
    console.error(`[build-app] 缺少 Info.plist：${infoPlistSrc}`);
    process.exit(1);
  }
  const infoPlistDst = join(CONTENTS_DIR, "Info.plist");
  copyFileSync(infoPlistSrc, infoPlistDst);
  applyInfoPlistOverridesIfNeeded(infoPlistDst, options);
  const bundleMeta = readBundleVersionMeta(infoPlistDst);
  console.log(
    `[build-app] 应用版本元数据：${bundleMeta.bundleIdentifier} v${bundleMeta.shortVersion} (Build ${bundleMeta.buildNumber}, minOS ${bundleMeta.minSystemVersion})`
  );

  writeFileSync(join(CONTENTS_DIR, "PkgInfo"), "APPL????", "utf-8");
  compileAppIcon(RESOURCES_DIR);
  copyLocalizationResources(RESOURCES_DIR);
  copyCornerPetResources(RESOURCES_DIR);
  copySwarmDragonBoatResources(RESOURCES_DIR);
  embedSparkleFramework(binDir, FRAMEWORKS_DIR);

  // 3. 由内向外逐层签名与校验，按需公证装订与生成 appcast.xml
  signAndVerifyBundle(APP_BUNDLE, signingChoice, options, bundleMeta.bundleIdentifier);
  console.log(`[build-app] 打包与签名校验完成：${APP_BUNDLE}`);
  if (options.notarize) {
    notarizeAndStapleBundle(APP_BUNDLE, releaseZipPath, signingChoice, options, bundleMeta.bundleIdentifier);
  } else if (options.generateAppcast) {
    packageReleaseZip(APP_BUNDLE, releaseZipPath, signingChoice, false, bundleMeta.bundleIdentifier);
  }
  if (options.generateAppcast) {
    generateSignedAppcast(releaseZipPath, bundleMeta, options);
  }

  // 4. 按需拷贝安装至 /Applications/AgyPulse.app 并原样校验（绝不重签）
  if (options.shouldInstall) {
    removeExistingPath(INSTALL_TARGET_APP);
    runStep(`拷贝应用包至 ${INSTALL_TARGET_APP}`, ["/usr/bin/ditto", APP_BUNDLE, INSTALL_TARGET_APP]);
    verifySignedBundle(INSTALL_TARGET_APP, signingChoice, bundleMeta.bundleIdentifier);
    if (options.notarize) {
      runStep(`校验已安装应用的公证票据 (${INSTALL_TARGET_APP})`, [
        "xcrun",
        "stapler",
        "validate",
        INSTALL_TARGET_APP,
      ]);
    }
    console.log(`[build-app] 已成功安装至：${INSTALL_TARGET_APP}`);
  }
}

main();
