// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AgyPulse",
    defaultLocalization: "zh-Hans",
    platforms: [
        .macOS(.v14),
    ],
    products: [
        .library(
            name: "AgyPulseCore",
            targets: ["AgyPulseCore"]
        ),
        .executable(
            name: "AgyPulse",
            targets: ["AgyPulse"]
        ),
    ],
    dependencies: [
        // macOS 原生独立应用自动更新框架（MIT 协议，支持 EdDSA 验签与无缝替换重启）
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.10.0"),
    ],
    targets: [
        // 核心引擎与模型层（支持脱离 App 运行纯 Swift 单元测试）
        .target(
            name: "AgyPulseCore",
            path: "Sources/AgyPulseCore",
            linkerSettings: [
                .linkedLibrary("sqlite3"),
            ]
        ),
        // 原生 macOS 浮窗与菜单栏可执行目标
        .executableTarget(
            name: "AgyPulse",
            dependencies: [
                "AgyPulseCore",
                .product(name: "Sparkle", package: "Sparkle"),
            ],
            path: "Sources/AgyPulse"
        ),
        // 单元测试目标
        .testTarget(
            name: "AgyPulseCoreTests",
            dependencies: ["AgyPulseCore"],
            path: "Tests/AgyPulseCoreTests"
        ),
        // 应用层面板与多窗控制器回归测试目标
        .testTarget(
            name: "AgyPulseAppTests",
            dependencies: ["AgyPulse", "AgyPulseCore"],
            path: "Tests/AgyPulseAppTests"
        ),
    ]
)
