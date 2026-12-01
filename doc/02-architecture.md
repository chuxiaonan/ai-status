# 02. 系统架构与模块划分设计（System Architecture）

本文档定义 `AIStatus` 的分层架构、模块职责边界、领域模型契约、Swift 6 并发数据流及核心架构决策记录（ADR）。

---

## 1. 总体分层架构

系统采用经典的**四层单向依赖架构**，配合最外层极薄的 Xcode 宿主壳（App Shell），确保 UI 展示、调度策略、具体工具协议解析与系统底层 I/O 完全解耦。

```mermaid
flowchart TD
    subgraph Shell["宿主壳层 App/ (Xcode Thin App Target)"]
        MainApp["AIStatusApp (@main)<br/>Info.plist (LSUIElement) & Entitlements"]
    end

    subgraph Kit["核心包层 Packages/AIStatusKit/ (Swift Package)"]
        subgraph UILayer["表现层 UI/ (@MainActor)"]
            ViewModel["AppStateStore (@Observable)"]
            MenuLabel["StatusBarLabelRenderer<br/>(MenuBarExtra + ImageRenderer)"]
            Popover["PopoverView & ProviderCardView"]
            Settings["SettingsView & DoctorView"]
        end

        subgraph CoreLayer["领域与编排层 Models/ & Core/"]
            Coordinator["QuotaCoordinator (actor)<br/>并发调度 · 退避 · 睡眠感知"]
            Evaluator["Bottleneck & Pace Evaluator<br/>紧缺度裁决 · 速率计算"]
            AlertEngine["NotificationRuleEngine<br/>阈值去重提醒"]
            ProtocolDef["QuotaProvider Protocol<br/>& Domain Value Models (Sendable)"]
        end

        subgraph ProviderLayer["数据源适配层 Providers/"]
            CodexP["CodexProvider<br/>(Private DTOs -> Snapshot)"]
            AntigP["AntigravityProvider<br/>(Private DTOs -> Snapshot)"]
            GrokP["GrokBotProvider<br/>(Private DTOs -> Snapshot)"]
            MockP["MockQuotaProvider<br/>(Preview & 离线开发)"]
        end

        subgraph InfraLayer["基础设施层 Infrastructure/"]
            ProcRunner["SubprocessRunner<br/>(超时看门狗 · 管道 · 防孤儿进程)"]
            PathRes["BinaryPathResolver<br/>(Login Shell PATH 探测)"]
            LoopbackProbe["LocalProcessInspector<br/>(PID / 命令行参数 / 本地端口探测)"]
            Keychain["KeychainVault<br/>(Security.framework)"]
            DiskCache["SnapshotDiskCache<br/>(0600 权限本地快照持久化)"]
        end
    end

    MainApp --> UILayer
    UILayer --> CoreLayer
    Coordinator --> ProtocolDef
    ProviderLayer -.实现.-> ProtocolDef
    ProviderLayer --> InfraLayer
    CoreLayer --> DiskCache
```

### 各层严格边界约束

1. **宿主壳层（`App/`）**：不包含任何业务逻辑，仅负责声明 `.app` Bundle 元数据、挂载 `MenuBarExtra` 与 `Settings` 场景，并将控制权交由 `AIStatusKit`。
2. **表现层（`UI/`）**：全部运行在 `@MainActor`，只读取 `@Observable AppStateStore` 中的不可变值类型快照（`ProviderSnapshot`），**严禁在 View 中直接调用命令行、读取文件或解析外部原始 JSON**。
3. **领域与编排层（`Models/` & `Core/`）**：只依赖抽象的 `QuotaProvider` 协议，对具体工具（Codex / Antigravity / Grok Bot）的底层通信方式完全无感知。
4. **数据源适配层（`Providers/`）**：每个工具拥有独立子目录（如 `Providers/Codex/`），内部定义 `private` 原始响应 `DTO`，负责将异构的第三方数据归一化为领域标准模型。单点修改互不波及。
5. **基础设施层（`Infrastructure/`）**：封装所有 macOS 平台级非纯函数能力（子进程、网络请求、进程端口扫描、Keychain、磁盘缓存），均通过协议对外暴露以便单元测试注入 Mock。

---

## 2. 核心领域模型与协议契约（Domain Contracts）

> 以下定义描述核心数据结构契约（全部需满足 `Sendable`、`Equatable`、`Codable` 值语义），作为后续编码阶段的统一标准：

### 2.1 `ProviderID`（工具枚举标识）
- 固定枚举：`codex`、`antigravity`、`grokBot`。
- 内置元数据属性：显示全称（如 `"OpenAI Codex"`）、菜单栏三字短码（`"Cdx"` / `"AGY"` / `"Grk"`）、默认排序权重。

### 2.2 `QuotaMeter`（单项配额计量器）
代表某工具下的一个独立限额条（一个工具可包含 1~N 个 `QuotaMeter`）：

| 字段名 | 类型说明 | 业务约束与口径说明 |
| :--- | :--- | :--- |
| `id` | `String` | 稳定标识，如 `"codex.5h"`、`"codex.weekly"`、`"agy.claude_pool"` |
| `title` | `String` | 界面展示名，如 `"5 小时窗口"`、`"每周配额"`、`"Claude / Pro 模型池"` |
| `remainingPercent` | `Double` | **必填，严格归一化至 `0.0 ... 100.0`**（若上游返回已用比例 `used`，在此处做 `100 - used` 转换并截断边界） |
| `resetsAt` | `Date?` | 当前窗口下次满血重置的绝对时间点（UTC 存储，展示时转本地时区） |
| `windowDuration` | `TimeInterval?` | 周期总跨度（如 `5 * 3600` 秒或 `7 * 86400` 秒），用于计算消耗速率 `PaceStatus` |
| `isPrimary` | `Bool` | 是否为卡片主展示项（默认展开展示；非主项支持折叠收纳） |
| `urgency` | `UrgencyLevel` | 计算属性（连续区间）：`== 0` 为 `.exhausted`，`(0, 10]` 为 `.critical`，`(10, 30]` 为 `.caution`，`(30, 100]` 为 `.normal` |

### 2.3 `AuxiliaryCreditInfo`（附加余额/额度副信息）
针对像 Grok Bot 这类除周期百分比池外还带有附加 Credits 或按需账单上限的场景：
- `label: String`（如 `"附加 Credits"`）
- `formattedBalance: String`（如 `"$18.50 可用"`）
- `isOnDemandEnabled: Bool?`（是否已开启超额按需抵扣）

### 2.4 `ProviderSnapshot`（单个工具完整快照）
- `provider: ProviderID`
- `freshness: FreshnessState`（`.live` / `.cachedOffline(reason: String)` / `.authRequired(hint: String)` / `.error(message: String)`）
- `planLabel: String?`（套餐/状态副标题，如 `"ChatGPT Plus"`、`"Pro"`）
- `meters: [QuotaMeter]`（配额列表）
- `auxiliaryCredit: AuxiliaryCreditInfo?`（可选附加 Credits 信息）
- `capturedAt: Date`（本次有效数据采集时间）

### 2.5 `QuotaProvider`（适配器统一协议）
每个适配器只需实现两个异步无副作用方法：
1. `fetchSnapshot(context: ProviderExecutionContext) async -> ProviderFetchResult`
   - 返回最新快照，或结构化的离线/未登录原因（供协调器决定如何叠加本地历史缓存）。
2. `diagnose(context: ProviderExecutionContext) async -> ProviderDoctorReport`
   - 供设置页「一键体检（Doctor）」调用，返回分步骤探测检查项（二进制是否存在、配置文件是否可读、服务端口是否可达、鉴权是否有效）。

---

## 3. 应用标识符、配置项与本地存储契约（Identifiers & Persistence）

为确保项目移交后不同环境与版本之间不发生配置冲突或旧缓存崩溃，统一冻结以下标识与存储规范：

### 3.1 系统与存储标识符
| 项目 | 标准取值 | 说明 |
| :--- | :--- | :--- |
| **Bundle Identifier** | `com.aistatus.app` | Debug / Release 一致（或 Debug 附加 `.dev` 隔离） |
| **OSLog Subsystem** | `com.aistatus.app` | 分类 `category`：`coordinator`、`codex`、`antigravity`、`grokbot`、`infra`、`ui` |
| **Keychain Service** | `com.aistatus.credentials` | `kSecAttrAccount` 为 `<providerID>.overrideToken` |
| **快照缓存路径** | `~/Library/Application Support/AIStatus/snapshots.json` | 原子写入（`.atomic`），文件 POSIX 权限强制 `0600` |

### 3.2 快照缓存文件 Schema 版本治理
`snapshots.json` 顶层必须封装 `schemaVersion: Int`（初始值 `1`）与 `snapshots: [ProviderID: ProviderSnapshot]`：
- 读取缓存时若 `schemaVersion` 不匹配或 JSON 解码失败，**严禁崩溃**，应记录 `.warning` 日志、丢弃旧缓存文件并立即触发一次全量探测重建缓存。

### 3.3 用户偏好设置契约（`UserDefaults` / `@AppStorage`）
| Key 命名 | 类型 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- |
| `aistatus.menuBarMode` | `String` | `"smartFocus"` | `"smartFocus"` / `"iconOnly"` / `"compactMulti"` |
| `aistatus.showShortCodeInFocus` | `Bool` | `true` | 智能聚焦模式下是否显示 `Cdx`/`AGY`/`Grk` |
| `aistatus.refreshIntervalSeconds` | `Int` | `180` | 允许值：`60` / `180` / `300` / `900`（硬下限 `>= 30`） |
| `aistatus.enabledProviders` | `[String]` | `["codex", "antigravity", "grokBot"]` | 兼顾启用状态与卡片/并排栏显示顺序 |
| `aistatus.notifyBelow20` | `Bool` | `true` | 余量跌破 20% 预警开关 |
| `aistatus.notifyBelow5` | `Bool` | `true` | 余量跌破 5% / 耗尽紧急提醒开关 |
| `aistatus.notifyOnReset` | `Bool` | `false` | 耗尽周期回满恢复通知开关 |
| `aistatus.customBinaryPaths` | `[String: String]` | `[:]` | 各 Provider 可选手动指定 CLI 路径（非敏感） |

---

## 4. 并发刷新与容错数据流（Incremental & Stale-While-Revalidate）

为保证打开应用瞬间「零白屏等待」，且单个慢速工具（如冷启动 CLI 子进程耗时 `600ms`）绝不拖慢本地快速工具（如本地 HTTP `15ms` 返回），`QuotaCoordinator` 采用**流式增量并发更新**：

```mermaid
sequenceDiagram
    autonumber
    participant App as AppStateStore (@MainActor)
    participant Coord as QuotaCoordinator (actor)
    participant Cache as SnapshotDiskCache
    participant AGY as AntigravityProvider
    participant CDX as CodexProvider
    participant GRK as GrokBotProvider

    App->>Coord: start() 应用启动
    Coord->>Cache: 读取上次持久化快照 (< 10ms)
    Cache-->>Coord: 返回历史快照 (标记为初始缓存态)
    Coord-->>App: 立即首屏渲染（零空白等待）

    par 并发独立探测 (withTaskGroup + 独立超时隔离)
        Coord->>AGY: fetchSnapshot (Timeout: 3s)
        AGY-->>Coord: 15ms 返回本地 RPC 结果 (或 IDE 未启动)
        Coord-->>App: 增量刷新 Antigravity 卡片与菜单栏
    and
        Coord->>CDX: fetchSnapshot (Timeout: 8s)
        CDX-->>Coord: 450ms 返回 5h & Weekly 限额
        Coord-->>App: 增量刷新 Codex 卡片与菜单栏
    and
        Coord->>GRK: fetchSnapshot (Timeout: 8s)
        GRK-->>Coord: 380ms 返回 Weekly Pool & Credits
        Coord-->>App: 增量刷新 Grok Bot 卡片与菜单栏
    end

    Coord->>Coord: 汇总重算 BottleneckMeter & 检查低余量通知阈值
    Coord->>Cache: 原子写入最新有效快照 (权限 0600)
```

---

## 5. 核心架构决策记录（Architecture Decision Records）

### ADR-001：采用 macOS 15.0+ 原生 Swift 6 + SwiftUI 技术栈
- **背景**：项目仅运行于 macOS，需常驻菜单栏且可能转交他人与 AI 编程助手协作维护。
- **决策**：选用 **macOS 15.0 (Sequoia) + Swift 6 + SwiftUI** 原生开发，不采用 Electron 或 Tauri。
- **理由**：
  1. 常驻菜单栏工具对内存与唤醒功耗极度敏感，Swift 原生可轻松将内存控制在 `< 35 MB`（Electron 通常 `> 150 MB`）。
  2. 锁定 macOS 15.0+ 后可直接使用 `@Observable` 宏、`MenuBarExtra`、现代 `Swift Testing` 框架与 Swift 6 编译期并发数据竞争检查，代码量极少且类型安全性最高。

### ADR-002：采用非沙盒（`App Sandbox = NO`）本地直发与严格只读自约束
- **背景**：三款目标工具（Codex、Antigravity、Grok Bot）均依赖本机 CLI 执行、用户目录凭证文件读取（`~/.codex/`、`~/Library/Application Support/Grok Bot/`）以及本地动态端口探测。
- **决策**：关闭 macOS App Sandbox（`com.apple.security.app-sandbox = false`），面向本地自用或 Developer ID 签名公证（Notarized `.dmg` / `.zip`）分发，不上架 Mac App Store。
- **补偿约束**：在 `AGENTS.md` 中设立最高红线——所有第三方客户端目录访问必须 100% 只读，手动填写的覆盖凭证强制入系统 Keychain，本地缓存文件强制设置 `0600`（仅当前用户可读写）权限。

### ADR-003：采用「薄壳 Xcode 工程 + 单一本地 Swift Package (`AIStatusKit`)」结构
- **背景**：传统 Xcode 工程在多人或 AI 助手增删文件时极易弄坏 `project.pbxproj`；而纯 `Package.swift` 缺少标准 `.app` Bundle（无法优雅配置 `LSUIElement`、Keychain Entitlements 与系统通知签名）；若引入 `XcodeGen` / `Tuist` 则要求接手方额外安装第三方工具。
- **决策**：
  1. 仓库保留一个极薄的 `App/AIStatus.xcodeproj`（仅含入口文件、`Info.plist`、`Entitlements`、`Assets`），克隆后直接用 Xcode 打开即可 `⌘R` 编译运行，零额外工具依赖。
  2. 全部代码放入 `Packages/AIStatusKit` 的**单一 Library Target（`AIStatusKit`）+ 测试 Target（`AIStatusKitTests`）**中，内部以目录（`Models` / `Core` / `Providers` / `Infrastructure` / `UI`）划分逻辑模块。
- **理由**：既彻底消除日常开发的 `pbxproj` 改动冲突、支持命令行 `swift test` 秒级单测，又避免了将小型项目拆成 4~5 个 SwiftPM 子 Target 所带来的跨模块海量冗余 `public` 声明负担。

### ADR-004：菜单栏彩色状态渲染采用 `MenuBarExtra(.window)` + `ImageRenderer` 动态位图方案
- **背景**：SwiftUI 原生 `MenuBarExtra` 的 `label` 闭包默认会将内部视图强制作为单色模板图像（Template Image）渲染，导致低余量时的琥珀黄/珊瑚红色圆点或微型彩色进度条在菜单栏中丢失颜色变为黑白。
- **决策**：
  - 下拉弹窗继续使用 `MenuBarExtra(..., style: .window)` 以获得原生系统级窗口管理与 SwiftUI 响应式体验。
  - 菜单栏顶部 Label 通过独立封装的 `StatusBarLabelRenderer`（使用 `@MainActor ImageRenderer` 结合当前屏幕 `scale` 离屏渲染为 `NSImage`）输出：
    - 当全局处于 `normal` 健康态时，标记 `nsImage.isTemplate = true`，完美跟随 macOS 深浅壁纸自动反色；
    - 当进入 `caution / critical / exhausted` 预警态或「多指标彩色并排模式」时，标记 `nsImage.isTemplate = false`，精准呈现琥珀黄与珊瑚红预警色。
  - **深浅外观与窗口焦点防坑约束**：
    - 非模板位图（`isTemplate = false`）不会被系统自动反色，因此 `StatusBarLabelRenderer` 必须监听系统 `effectiveAppearance`（Light / Dark）变化并重新渲染，确保浅色壁纸下使用深色字、深色壁纸下使用浅色字，始终满足高对比度。
    - 由于应用配置了 `LSUIElement = YES`，从 Popover 内点击打开 `Settings` 窗口时，必须显式调用 `NSApp.activate()` 激活应用前台焦点并关闭 Popover，防止设置窗口被压在其他应用窗口之后。
  - **演进退路**：由于 UI 视图与菜单栏挂载点解耦，若未来需要实现「左键弹面板、右键弹快捷菜单」等高级交互，只需在 `App/` 壳层替换为 `NSStatusItem + NSPopover`，`AIStatusKit` 内 99% 代码无需变动。

### ADR-005：宿主离线优雅降级（Stale-While-Revalidate + 重置时间推算）
- **背景**：与云端 REST API 不同，Google Antigravity 的配额接口由本机 IDE / App 内部的 `language_server` 提供；当用户关闭 Antigravity 时，本地端口自然消失。
- **决策**：本地磁盘持久化最近一次成功采集的 `ProviderSnapshot`。当探测到宿主进程未运行时，**严禁将其视为错误或清空进度条**，而是将状态标记为 `.cachedOffline`，展示上次快照数值与采集时间；同时对比当前时间与上次记录的 `resetsAt`——若当前时间已跨过重置点，界面智能提示「周期已过重置时间，预计已恢复满额」。
