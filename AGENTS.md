# AGENTS.md — 项目硬性工程约束与 AI 协作准则

本文档是 `ai-status` 仓库的**最高优先级工程约束（Single Source of Truth）**。无论是人类开发者还是 AI 编程助手（Codex、Antigravity、Grok Bot、Claude Code、Cursor 等）参与本项目，均必须严格遵守以下规则。

---

## 1. 核心原则：不臆想、不猜测、先对齐后编码

1. **禁止需求臆测**：当遇到未明确的产品交互细节、第三方工具本地数据结构变更、或架构权衡时，**必须停下来向项目负责人提问确认**，严禁自行脑补需求或静默吞掉未知字段。
2. **禁止范围蔓延（Scope Creep）**：MVP 阶段**仅聚焦监控三款工具：`OpenAI Codex`、`Google Antigravity`、`Grok Bot`**。未经明确要求，不得擅自添加其他 AI 平台适配器、云端同步后端、遥测统计或自动更新第三方框架。
3. **设计文档同步**：任何涉及模块边界调整、新增第三方依赖或采集协议变更的修改，必须同步更新 `doc/02-architecture.md`（ADR）或 `doc/03-providers-and-tech-impl.md`。

---

## 2. 技术栈与工程结构红线

1. **系统与语言版本**
   - 最低部署目标：**macOS 15.0 (Sequoia)**（禁止编写面向 macOS 13/14 的历史兼容分支代码）。
   - 语言标准：**Swift 6.0+**，开启 **Strict Concurrency Checking (`complete`)**。
   - 状态管理：统一使用 Swift 原生 Observation 框架（`@Observable`、`@Bindable`），**禁止在新代码中混用旧版 `ObservableObject` / `@Published` / `Combine` 管道**（系统底层通知桥接除外）。
2. **薄壳宿主 + 本地 Swift Package 铁律（Zero-pbxproj-Churn）**
   - `App/` 目录仅保留 `.xcodeproj`、`Info.plist`（`LSUIElement = YES`）、`AIStatus.entitlements`、`Assets.xcassets` 以及不超过 30 行的 `@main AIStatusApp.swift` 装配入口。
   - **所有领域模型、协调器、Provider 采集实现、基础设施封装与 SwiftUI 界面组件，必须 100% 放置在 `Packages/AIStatusKit/` 内**。
   - 日常新增、重命名或删除 `.swift` 源文件时，**严禁触碰 `project.pbxproj`**，确保多人及多 AI 并行协作零工程文件冲突，且所有核心逻辑可直接通过 `swift test --package-path Packages/AIStatusKit` 独立测试。
3. **零外部依赖默认策略（Zero External Dependencies）**
   - 默认仅使用 Apple 官方系统框架：`Foundation`、`SwiftUI`、`AppKit`、`Security`、`ServiceManagement`、`UserNotifications`、`Network`、`OSLog`。
   - **未经项目负责人明确批准，禁止在 `Package.swift` 中引入任何第三方 Swift Package**（如 Alamofire、SwiftyJSON、Sparkle、KeychainAccess 等均可用百行以内现代原生 API 替代）。

---

## 3. 安全、隐私与本地环境边界（最高红线）

本项目在非沙盒模式（`com.apple.security.app-sandbox = false`）下运行以探测本机 AI 工具状态，因此必须遵守最严苛的自约束：

1. **第三方工具目录严格只读（Strictly Read-Only）**
   - 访问 `~/.codex/`、`~/Library/Application Support/Grok Bot/`、`~/.gemini/` 等外部工具目录时，**仅允许只读打开与解析**。
   - **严禁修改、写入、锁定或删除任何第三方客户端的配置文件、SQLite 数据库或凭证文件**。若需读取可能被宿主客户端写入的 SQLite 文件，必须以 `immutable=1` / 只读模式或拷贝临时快照方式读取，防止锁库。
   - 若第三方客户端本地文件采用客户端私有加密格式（如桌面端加密路由凭证），**严禁尝试逆向破解密钥**，应直接回退至官方只读 CLI 输出或由用户手动填入 Keychain 的覆盖凭证。
2. **敏感凭证绝不落明文、绝不进日志**
   - 用户在「设置」中手动填写的任何 Token / API Key / Cookie，**必须且只能存储在 macOS 系统 `Keychain`（`Security.framework`）中**，严禁存入 `UserDefaults`、JSON 配置文件或剪贴板历史。
   - 使用 `os.Logger` 记录日志时，所有涉及 Token、JWT、`csrf_token`、请求头、账户邮箱或原始响应体的字段必须标记 `privacy: .private` 或在入日志前脱敏。
   - 测试夹具（`Tests/**/Fixtures/*.json`）提交进 Git 前，必须彻底抹除真实 Token、Account ID、邮箱与路径用户名。
3. **禁止高频轮询与越界请求**
   - 严禁以低于 `30 秒` 的间隔自动轮询远端服务（避免触发服务商风控封号或消耗配额）。
   - 严禁调用任何会实际触发大模型推理计费（消耗 Token）的接口来“试探”配额，**只允许调用零计费的元数据/状态/限额只读接口**。

---

## 4. 子进程、网络与资源占用约束

1. **GUI 应用 `$PATH` 显式注入**
   - 从 Finder / 登录项启动的 `.app` 不会继承终端的 `.zshrc` `$PATH`。调用 `codex`、`grokbot` 等命令行工具前，必须通过统一的二进制解析器按优先级查找：用户设置覆盖路径 → 登录 Shell 探测缓存路径 → 常见路径（`/opt/homebrew/bin`、`/usr/local/bin`、`~/.local/bin`、`~/.cargo/bin`、Volta/mise/nvm 路径）。
2. **子进程超时与零僵尸进程（Zero Orphan Processes）**
   - 所有通过 `Foundation.Process` 启动的子进程（尤其是 `codex app-server` 这类常驻型 stdio 服务或 CLI 命令），必须纳入统一的 `SubprocessRunner` 生命周期管理：
     - 强制设置硬超时（本地探针 `≤ 3s`，CLI / 网络探针 `≤ 8s`）。
     - 请求完成后立即关闭管道并终止短生命周期进程；若采用受控连接复用，必须在 App 退出（`willTerminateNotification`）或系统休眠前确保清理，绝不在用户后台遗留孤儿进程。
3. **性能与电量预算**
   - 静默后台常驻时：CPU 占用趋近 `0%`（`< 0.1%`），常驻内存（Footprint）控制在 **`< 35 MB`**。
   - 必须监听 `NSWorkspace` 睡眠/唤醒通知：合盖休眠期间暂停一切定时器与探针，唤醒后防抖刷新。

---

## 5. UI 与代码质量规范

1. **菜单栏防抖动与刘海屏友好**
   - 菜单栏数值必须使用等宽数字字体（`.monospacedDigit()`），避免数字变化引起图标左右跳动。
   - 菜单栏彩色圆点/进度条通过 SwiftUI `ImageRenderer` 生成 `NSImage` 时，必须显式设置 `isTemplate = false`（纯图标单色态设置 `isTemplate = true` 以自适应系统深浅色壁纸）。
2. **优雅降级（Stale-While-Revalidate）**
   - 当某个本地宿主工具未启动（如 Antigravity IDE 当前关闭）或网络短暂超时，UI **不得清空已有数据直接报错崩溃**，应展示最近一次有效快照并标注「IDE 未运行 · 缓存于 HH:mm」（若缓存中的重置时间已过，提示预计已恢复满额）。
3. **可测试性要求**
   - 每个 `QuotaProvider` 必须基于协议解耦外部 I/O（注入 HTTP Client / Subprocess Executor / File Reader），并配备至少 3 组单元测试（正常响应、部分字段缺失/超限预警、未登录或进程离线态）。
