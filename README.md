# AIStatus

> **macOS 原生菜单栏 AI 工具配额监控小工具** — 实时一眼掌握 **OpenAI Codex**、**Google Antigravity** 与 **Grok Bot** 的剩余额度与重置倒计时。

---

## 当前项目状态

> **阶段：`MVP 已实现（M0 ~ M3 闭环，Swift 6 单元测试全绿）`**
> 本仓库已完成全套设计文档、`Packages/AIStatusKit` 核心库、三大数据源适配器、三模式菜单栏 UI 及一键构建脚本。
>
> **快速运行测试与打包 `.app`（仅需 macOS CommandLineTools 或 Xcode）**：
> ```bash
> # 运行 Swift 6 单元测试
> swift test --package-path Packages/AIStatusKit
>
> # 构建 Release 版菜单栏应用 dist/AIStatus.app
> ./scripts/build-app.sh
> open dist/AIStatus.app
> ```

---

## 核心定位与技术基线

| 维度 | 已确认基线 |
| :--- | :--- |
| **目标平台** | **仅 macOS 15.0 (Sequoia) 及以上**（`LSUIElement` 纯菜单栏常驻应用，无 Dock 图标） |
| **技术栈** | **Swift 6 + SwiftUI**（按需桥接轻量 `AppKit`，零第三方重型运行时） |
| **工程结构** | **薄壳 Xcode App (`App/`) + 本地 Swift Package (`Packages/AIStatusKit/`)** |
| **首批监控对象** | 1. **OpenAI Codex**（ChatGPT 登录态：5 小时滚动窗口 + 每周配额）<br>2. **Google Antigravity**（IDE / App 本地服务：模型配额池百分比 + 重置时间）<br>3. **Grok Bot**（桌面端 / CLI 登录态：每周共享额度池 + 附加 Credits） |
| **数据获取策略** | **混合只读模式**：优先复用本机已有客户端登录态 / 本地 RPC / 官方 CLI，支持在设置中手动填入覆盖 Token（存入系统 Keychain） |
| **分发形态** | **非沙盒本地分发**（`App Sandbox = NO`，支持本地直接构建运行或 Developer ID 公证分发，不上架 Mac App Store） |
| **菜单栏形态** | **三种模式可切换**：默认「图标 + 最紧缺项百分比与状态色」，支持切换「极简纯图标」或「多指标紧凑并排」 |

---

## 文档导航（推荐阅读顺序）

### 1. 工程与协作约束（必读）

- [`AGENTS.md`](./AGENTS.md)：面向 AI 编程助手与开发者的**最高优先级硬性约束**（架构红线、安全边界、并发与子进程规范）。
- [`CONTRIBUTING.md`](./CONTRIBUTING.md)：项目接手指南、Git 分支与提交规范、新增/修改 Provider 标准作业流程（SOP）及验收清单（DoD）。

### 2. 设计文档集（`doc/`）

- [`doc/00-overview.md`](./doc/00-overview.md)：**产品定位与需求总览** — 背景目标、范围边界（Goals / Non-Goals）与统一领域术语表。
- [`doc/01-ui-ux-design.md`](./doc/01-ui-ux-design.md)：**交互与视觉样式设计** — 菜单栏三种常驻形态（适配刘海屏）、Popover 下拉详情面板、异常降级态、Settings 设置窗与色彩规范。
- [`doc/02-architecture.md`](./doc/02-architecture.md)：**系统架构与模块划分** — 分层架构、薄壳 Xcode + SwiftPM 目录蓝图、统一领域数据模型与核心架构决策记录（ADR-001 ~ ADR-005）。
- [`doc/03-providers-and-tech-impl.md`](./doc/03-providers-and-tech-impl.md)：**三款工具采集协议与关键技术实现** — Codex / Antigravity / Grok Bot 探针链路、GUI `$PATH` 注入、防僵尸进程、睡眠唤醒调度与紧缺度算法。
- [`doc/04-roadmap-and-handoff.md`](./doc/04-roadmap-and-handoff.md)：**分阶段研发路线图与移交清单** — M0~M3 里程碑拆分、每阶段可量化验收标准、风险矩阵与接手启动步骤。

---

## 规划中的仓库目录蓝图（进入编码阶段后建立）

```text
ai-status/
├── App/                              # 薄壳宿主层（仅承载 .app Bundle 配置，极少改动）
│   ├── AIStatus.xcodeproj            # 仅引用本地 Packages/AIStatusKit，增删源码不改 pbxproj
│   └── Sources/
│       ├── AIStatusApp.swift         # < 30 行 @main 入口，挂载 MenuBarExtra 与 Settings
│       ├── Info.plist                # LSUIElement = YES（隐藏 Dock 图标）
│       ├── AIStatus.entitlements     # com.apple.security.app-sandbox = false
│       └── Assets.xcassets/          # 应用图标与菜单栏基础符号资源
├── Packages/
│   └── AIStatusKit/                  # 100% 业务、模型、采集器与 SwiftUI 视图所在包
│       ├── Package.swift             # macOS 15.0+, Swift 6 Strict Concurrency
│       ├── Sources/AIStatusKit/
│       │   ├── Models/               # ProviderSnapshot, QuotaMeter, UrgencyLevel 等值类型
│       │   ├── Core/                 # QuotaCoordinator (actor), UrgencyEvaluator, AlertEngine
│       │   ├── Providers/            # CodexProvider, AntigravityProvider, GrokBotProvider, Mock
│       │   ├── Infrastructure/       # SubprocessRunner, LoopbackProbe, KeychainStore, CacheStore
│       │   └── UI/                   # StatusBarRenderer, PopoverView, ProviderCardView, SettingsView
│       └── Tests/AIStatusKitTests/   # 单元测试与脱敏 JSON Fixtures（支持 swift test 命令行直跑）
├── scripts/                          # 辅助打包、环境体检或构建脚本（按需）
├── doc/                              # 架构、UI、协议与演进设计文档
├── AGENTS.md                         # AI 协作与工程强约束（Single Source of Truth）
├── CLAUDE.md                         # 指向 AGENTS.md 的兼容入口
├── CONTRIBUTING.md                   # 开发者移交与协作规范
└── README.md
```
