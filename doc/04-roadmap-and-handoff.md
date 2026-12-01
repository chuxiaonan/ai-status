# 04. 分阶段研发路线图、风险预案与项目移交指南（Roadmap & Handoff）

本文档将 `AIStatus` 从当前「设计冻结」推进到「可日常稳定使用」拆解为四个清晰、可独立验收的里程碑（M0 ~ M3），并给出潜在风险预案与项目移交执行清单。

---

## 1. 分阶段研发路线图（Milestones）

```mermaid
flowchart LR
    M0["M0: 实机报文采样<br/>与空工程骨架"] --> M1["M1: 核心引擎<br/>与 Mock UI 全闭环"]
    M1 --> M2["M2: 三大真实数据源<br/>与 Doctor 诊断页"]
    M2 --> M3["M3: 系统级通知、打磨<br/>与打包交付"]
```

### 阶段 M0：本机协议报文核验与工程骨架初始化
> **核心目标**：消除第三方客户端本地接口的所有字段猜测，跑通「薄壳 Xcode + `AIStatusKit`」空壳编译。

- **工作内容**：
  1. 在装有 **Codex**、**Antigravity** 与 **Grok Bot** 的开发机上，手动执行一次只读探测验证（测试 `codex app-server` 的 `account/rateLimits/read` 返回体、Antigravity 本地 `RetrieveUserQuotaSummary` / `GetUserStatus` 返回体、以及 Grok Bot 状态输出）。
  2. 将实测 JSON 彻底抹除个人 Token / 邮箱 / 账号 ID 后，保存为标准测试样本（准备放入 `Packages/AIStatusKit/Tests/AIStatusKitTests/Fixtures/`）。
  3. 初始化 `Packages/AIStatusKit/Package.swift`（Swift 6，macOS 15.0+）与 `App/AIStatus.xcodeproj`（配置 `LSUIElement = YES` 与 `app-sandbox = false`）。
- **M0 本机只读探测核验清单（可直接复制到终端执行采样）**：
  - **OpenAI Codex**：
    1. 检查 CLI 路径与版本：`which codex && codex --version`
    2. 确认只读登录态存在：`ls -la "${CODEX_HOME:-$HOME/.codex}/auth.json"`（仅检查存在与 `auth_mode`，**严禁打印 Token 明文**）
    3. 通过短生命周期 `codex app-server` 发送 `initialize` + `account/rateLimits/read` 记录返回 JSON 结构（核对 `primary` / `secondary` 窗口字段及单次冷启动耗时）。
  - **Google Antigravity**：
    1. 查找当前用户活跃语言服务 PID 与启动参数：`ps -u "$(id -u)" -o pid=,args= | grep language_server`
    2. 查找监听回环端口：`lsof -a -p <PID> -iTCP -sTCP:LISTEN -n -P`
    3. 发送只读 Connect-RPC 探测：`RetrieveUserQuotaSummary`（若不可用则测 `GetUserStatus`），核对 `http` / `https` 协议、CSRF Header 名称及模型池字段名。
  - **Grok Bot**：
    1. 检查 CLI 与桌面端状态目录：`which grokbot || true`、`ls -la "$HOME/Library/Application Support/Grok Bot/"`
    2. 运行只读状态命令（如 `grokbot status` / 检查 `~/.grokbot-usage/latest.json`）确认实际可用的采集通道；若 `sand-secrets.json` 为加密文件则记录结论并锁定 CLI / Keychain 通道。
  - **脱敏入库要求**：采样得到的 JSON 必须抹除所有 JWT / Token / 邮箱 / Account ID / 用户名后，方可保存为 `Fixtures/*.json` 提交入 Git。

- **验收标准（Exit Criteria）**：
  - [ ] 三款工具的真实返回字段已在样本中 100% 确认（若某字段与 `doc/03` 预期存在出入，已先行更新文档并与项目负责人确认）。
  - [ ] `swift test --package-path Packages/AIStatusKit` 与 Xcode `⌘B` 均零警告通过。
  - [ ] 运行空壳 App 时不出现 Dock 图标，仅在菜单栏显示占位图标。

---

### 阶段 M1：核心领域引擎与全状态 Mock UI 闭环
> **核心目标**：在不耦合真实外部进程的前提下，先把菜单栏三模式、Popover 详情面板与全部核心算法做到像素级可用。

- **工作内容**：
  1. 实现 `Models/` 全部值类型模型、`BottleneckEvaluator`（最紧缺项选举）、`PaceEvaluator`（消耗速率评估）及 `SnapshotDiskCache`。
  2. 实现功能完备的 `MockQuotaProvider`（内置正常充裕、低余量琥珀预警、耗尽红警、Antigravity 离线缓存、未登录五种可切换场景）。
  3. 完成 `StatusBarLabelRenderer`（菜单栏聚焦 / 纯图标 / 多指标并排三模式渲染）与 `PopoverView`、`ProviderCardView`。
- **验收标准（Exit Criteria）**：
  - [ ] 单元测试覆盖率覆盖所有边界计算（`0%`、`0.4% -> <1%`、`10.4%` 连续区间归类、`100%`、负数截断、跨重置时间点推算、紧缺度排序平局裁决、5 分钟桶通知去重防抖）。
  - [ ] 在深色与浅色系统外观及切换壁纸时，三种菜单栏显示模式（含冷启动/全离线占位态）一键秒切无延迟、数字变化零抖动、非模板彩色预警图清晰可读。

---

### 阶段 M2：三大真实数据源接入与连接诊断（Doctor）
> **核心目标**：打通本机真实 AI 工具实时数据链路，完成容错隔离与设置页诊断工具。

- **工作内容**：
  1. 实现基础设施层：`BinaryPathResolver`（Login Shell `$PATH` 水合）、`SubprocessRunner`（超时看门狗 + 进程清理）、`LocalProcessInspector`、`KeychainVault`。
  2. 依次实现并通过 Fixture 单测：`AntigravityProvider`、`CodexProvider`、`GrokBotProvider`。
  3. 实现 `QuotaCoordinator` 增量并发轮询与离线缓存合成。
  4. 实现 `SettingsView` 中的数据源开关排序、手动覆盖凭证（Keychain）与「一键连接体检（Doctor）」面板。
- **验收标准（Exit Criteria）**：
  - [ ] 在真实环境下准确展示三款工具当前剩余百分比与重置时间，与各工具自身后台显示的数值一致。
  - [ ] 关闭 Antigravity IDE 后刷新，卡片平滑切换为「IDE 未运行 · 缓存于 HH:mm」且不清空历史进度条。
  - [ ] 连续手动刷新 10 次并退出 App 后，`ps aux` 检查确认零残留子进程。

---

### 阶段 M3：系统级体验打磨、通知提醒与构建归档
> **核心目标**：达到长期开机常驻的稳定性、低功耗与分发标准。

- **工作内容**：
  1. 接入 `SMAppService.mainApp` 开机自启开关。
  2. 接入 `NSWorkspace` 睡眠/唤醒监听、`Network.NWPathMonitor` 断网暂停/联网补刷与指数退避调度。
  3. 接入 `UNUserNotificationCenter` 低余量去重通知引擎。
  4. 编写 `scripts/build-release.sh` 一键构建 Release `.app` 归档脚本，并执行常驻内存/CPU 验证。
- **验收标准（Exit Criteria）**：
  - [ ] Activity Monitor 实测后台静默常驻内存 `< 35 MB`，空闲 CPU `< 0.1%`。
  - [ ] Mac 合盖休眠唤醒后 5 秒内自动完成数据静默刷新。
  - [ ] 同一重置周期内低余量通知严格只触发一次。

---

## 2. 风险登记册与应对预案（Risk Matrix）

| 风险项 | 发生概率 | 影响程度 | 架构级应对预案 |
| :--- | :---: | :---: | :--- |
| **上游工具升级微调本地 RPC / CLI 输出字段** | 中~高 | 中 | 每个 Provider 独立维护私有 `DTO`，所有非关键字段声明为 `Optional`；解析失败时在 Doctor 页给出明确协议版本不匹配提示，接手者只需改单个 `DTOs.swift` 文件即可修复。 |
| **macOS TCC 目录权限拦截**<br>*(首次访问 `~/Library/Application Support/` 弹窗)* | 低~中 | 低 | 严格只读访问目标工具专属子目录，绝不全盘扫描 `~/Library`；若遇权限拒绝（`EPERM`），在卡片与 Doctor 页给出清晰的系统设置授权指引。 |
| **MacBook 刘海屏菜单栏图标过多被系统挤占隐藏** | 中 | 中 | 默认采用仅 ~64pt 宽的「智能聚焦模式」，并提供「隐藏缩写」与仅 ~22pt 的「极简纯图标模式」，最大化降低被刘海吞没的概率。 |
| **用户在 nvm / fnm / mise 等复杂环境安装 CLI 导致找不到二进制** | 高 | 中 | 内置「Login Shell `$PATH` 启动探测 + 常见目录静态兜底 + 设置页手动指定路径」三级路径解析器，并在 Doctor 页直接展示解析出的完整路径。 |

---

## 3. 项目移交启动指南（Handoff Playbook）

当本项目移交给新开发者或新的 AI 编程代理会话开始编码时，可直接发送以下标准启动指令：

> **推荐移交启动 Prompt 示例**：
> ```text
> 请先完整阅读仓库根目录的 README.md、AGENTS.md、CONTRIBUTING.md 以及 doc/ 目录下的 00~04 全部设计文档。
> 严格遵守 AGENTS.md 中的约束（不要猜测、不要引入外部依赖、严格保持薄壳 App + Packages/AIStatusKit 结构）。
> 请先开始执行 doc/04-roadmap-and-handoff.md 中的【阶段 M0】，在动作前向我汇报你的执行步骤，有任何实测报文差异或疑问立刻停下来向我确认。
> ```

### 移交物完整性自检表（当前设计交付基线）

- [x] Git 仓库已初始化在 `main` 分支，配备 `.gitignore`、`.gitattributes`、`.editorconfig`
- [x] 人类与 AI 双重工程强约束已建立（`AGENTS.md`、`CLAUDE.md`、`CONTRIBUTING.md`、`README.md`）
- [x] 产品范围、术语与「剩余量」统一口径已冻结（`doc/00-overview.md`）
- [x] 菜单栏三模式、Popover 详情与异常降级交互已冻结（`doc/01-ui-ux-design.md`）
- [x] Swift 6 分层架构、领域模型契约与五大 ADR 已冻结（`doc/02-architecture.md`）
- [x] Codex / Antigravity / Grok Bot 采集链路与 macOS 底层技术方案已冻结（`doc/03-providers-and-tech-impl.md`）
- [x] M0~M3 分阶段验收路线图与移交启动手册已就绪（`doc/04-roadmap-and-handoff.md`）
