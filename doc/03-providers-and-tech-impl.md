# 03. 三款 AI 工具采集协议与关键技术实现（Providers & Technical Spec）

本文档详细定义 **OpenAI Codex**、**Google Antigravity** 与 **Grok Bot** 的本机数据采集链路，以及 macOS 常驻菜单栏工具必须解决的五大系统级工程问题。

> **重要前置门禁（M0 实机报文核验原则）**
> 由于三款目标工具的本地接口/CLI 状态输出属于客户端内部或伴生接口，不同客户端版本字段可能存在微调。在进入编码阶段编写具体 JSON `Decodable` 结构体前，**必须先在开发机执行一次只读命令采样（见 `04-roadmap-and-handoff.md` M0 阶段）**，将实测脱敏后的 JSON 报文存入 `Fixtures/` 作为单元测试真值基准，严禁脱离实测报文盲写解析器。

---

## 1. 三大数据源适配器采集方案

### 1.1 OpenAI Codex (`CodexProvider`)

- **目标监控维度**：ChatGPT 账号登录态下的 **5 小时滚动窗口（5h Rolling Window）** 与 **每周总配额（Weekly Limit）** 剩余百分比及重置时间。
- **前置登录态探测（只读）**：
  1. 检查环境变量 `$CODEX_HOME/auth.json` 或默认路径 `~/.codex/auth.json` 是否存在且可读（或检查本机 `codex` CLI 登录态）。
  2. 注意：**不需要自行解密或消费刷新 Token**（避免与正在运行的 Codex 会话争抢 Refresh Token 导致客户端掉线！），而是直接复用官方 CLI 内置的本地服务接口。
- **核心采集链路（M0 实测已验证：零子进程直连为主，`codex app-server` 为备选）**：
  1. **首选零子进程直连**：只读读取 `~/.codex/auth.json` 中的 `tokens.access_token` 与 `tokens.account_id`（或 Keychain 手动覆盖凭证），调用只读接口 `GET https://chatgpt.com/backend-api/wham/usage`，直接解析 `plan_type`、`rate_limit.primary_window`（每周限额）、`rate_limit.secondary_window`（5 小时窗口）与 `credits` 附加额度，无子进程冷启动开销。
  2. **备选 CLI 通道**：若直连返回 `401` 且本机安装了 `codex` CLI，通过 `SubprocessRunner` 启动短生命周期 `codex app-server` 发送 `initialize` + `account/rateLimits/read` 回退探测，拿到结果后立即终止子进程。
  3. **口径归一化**：将已消耗比例转换为剩余比例 `remainingPercent = min(100, max(0, 100 - usedPercent))`。
- **异常与兜底处理**：
  - 若找不到 `codex` 可执行文件 → 返回引导态 `未找到 codex 命令，请在设置中指定路径`。
  - 若返回未认证错误 → 返回 `.authRequired("请在终端运行 codex login 完成登录")`。

---

### 1.2 Google Antigravity (`AntigravityProvider`)

- **目标监控维度**：Antigravity IDE 或 Antigravity 2.0 桌面端的 **各模型配额池（Model Quota Pools，如 Claude、Gemini Pro、Gemini Flash 等分组）** 剩余百分比及周期重置时间。
- **宿主本地服务发现（Local Language Server Discovery）**：
  Antigravity 运行时会在本机回环地址（`127.0.0.1`）动态端口启动后台语言服务进程（如 `language_server_macos*`）。探测步骤如下：
  1. 仅枚举**当前登录用户（`$UID`）**名下的进程列表，匹配包含 Antigravity `language_server` 特征的进程 PID 及其启动参数，提取 `--csrf_token <token>`（若存在）。
  2. 查询该 PID 当前处于 `LISTEN` 状态的本地 IPv4 回环端口 `127.0.0.1:<port>`。
  3. **多实例消歧策略**：当用户同时打开多个 Antigravity IDE 窗口或并行运行 IDE 与 Antigravity 2.0 桌面端时，本机可能存在多个候选 `language_server` 进程。按 PID 降序（最新启动优先）依次试探候选回环端口，**取首个成功返回配额响应的实例**并缓存其 `(pid, port, csrfToken)`；若某版本本地服务监听自签名 loopback HTTPS（需在 M0 实测确认），仅对 `127.0.0.1` 回环连接放行局部证书校验，严禁全局禁用 TLS 校验证书。
  4. 缓存 `(pid, port, csrfToken)` 元组：下次轮询时若该 PID 仍存活且快速请求成功，直接复用端口，免去每次扫描开销；仅当连接被拒绝时重新执行端口发现。
- **核心采集链路（Local Connect-RPC over HTTP+JSON）**：
  - **首选端点**：
    `POST http://127.0.0.1:<port>/exa.language_server_pb.LanguageServerService/RetrieveUserQuotaSummary`
  - **回退端点**（若首选端点在特定客户端版本返回 404/Unimplemented）：
    `POST http://127.0.0.1:<port>/exa.language_server_pb.LanguageServerService/GetUserStatus`
  - **双兼容请求头**（同时兼容 Antigravity IDE 1.x 与 Antigravity 2.0 桌面端）：
    - `Content-Type: application/json`
    - `Connect-Protocol-Version: 1`
    - `x-antigravity-csrf-token: <csrf_token>`
    - `X-Codeium-Csrf-Token: <csrf_token>`
  - **超时设置**：本地回环请求硬超时设为 **`3 秒`**。
  - **口径归一化**：提取各模型组配额信息（`remainingFraction` 范围 `0.0 ~ 1.0`），换算为 `remainingPercent = remainingFraction * 100.0`，提取对应重置时间；将 `remainingPercent` 最低的 2 个核心模型池标记为默认展开项，其余模型池可折叠查看。
- **专属休眠缓存策略**：
  - 当未检测到运行中的 `language_server` 进程时，不记为报错，返回离线标识，由协调器展示上次磁盘缓存快照（`.cachedOffline`），并自动判断缓存中的 `resetsAt` 是否已过时回满。

---

### 1.3 Grok Bot (`GrokBotProvider`)

- **目标监控维度**：Grok Bot 桌面端 / CLI 关联账户的 **每周共享额度池（Weekly Shared Pool）** 剩余百分比、重置倒计时，以及 **附加额度（Additional Credits / On-Demand）** 可用状态。
- **分层只读探测链路（Tiered Read-Only Probe，M0 实测已验证）**：
  按以下优先级依次尝试，兼顾零配置便利性与版本演进韧性：
  1. **优先级 1 — 官方桌面端只读缓存（`sand-client-persistence/*.weekly-usage.cache`）**：
     只读扫描 `~/Library/Application Support/Grok Bot/sand-client-persistence/` 下的 Base32 编码文件名，定位后缀为 `.weekly-usage.cache` 的明文 JSON 缓存，直接提取 `percentUsed`、`nextResetMs`、`unifiedPlanName`、`prepaidBalanceCents` 与 `onDemand` 状态（零子进程、零 CLI 依赖、绝不触碰加密的 `sand-secrets.json`）。
  2. **优先级 2 — 本机 `grokbot-usage-cli` 账本 / `grokbot` CLI 只读调用**：
     若桌面端尚未生成缓存，依次回退检查 `~/.grokbot-usage/latest.json` 与 `grokbot status --json`。
  3. **优先级 3 — 桌面端运行态识别（`desktop-status.json`）**：
     只读检查 `desktop-status.json` 确认登录状态与版本号，在界面和 Doctor 页给出明确刷新提示。
- **严格安全边界**：
  - 对 `~/Library/Application Support/Grok Bot/` 目录内任何文件**只读不写**，绝不修改桌面端加密路由或会话文件。
  - 若 M0 实机核验发现 `sand-secrets.json` 采用桌面端私有加密机制而无法直接只读解析，**严禁尝试逆向破解密钥**，直接将「`grokbot` CLI 只读状态 / Keychain 手动凭证」锁定为唯一正式采集链路。
  - 若会话过期返回 `401 Unauthorized`，提示用户在 Grok Bot 桌面端或通过 `grokbot login` 刷新登录态。

---

## 2. 五大关键系统工程实现细节

### 2.1 GUI 应用启动时的 `$PATH` 环境水合（PATH Hydration）

**问题根因**：用户双击 `AIStatus.app` 或开机自启动时，macOS `launchd` 赋予的默认 `$PATH` 仅有 `/usr/bin:/bin:/usr/sbin:/sbin`，导致无法找到安装在 Homebrew (`/opt/homebrew/bin`)、Cargo (`~/.cargo/bin`)、npm/Volta/mise/fnm 或 `~/.local/bin` 下的 `codex` 与 `grokbot`。

**标准解决方案（`BinaryPathResolver`）**：
1. **第一优先级**：用户在「设置 -> 数据源」中为该工具手动指定的绝对路径。
2. **第二优先级（启动时一次性异步探测缓存）**：应用启动时通过受控子进程执行一次 `$SHELL -ilc 'printf "__PATH_START__%s__PATH_END__" "$PATH"'`（超时 `2 秒`，使用起止定界符过滤 `.zshrc` 中可能打印的欢迎语干扰），提取用户真实的终端 `$PATH` 并缓存于内存。
3. **第三优先级（兜底静态路径表）**：若 Shell 探测超时，回退拼接标准常见目录列表：
   - `/opt/homebrew/bin`、`/usr/local/bin`
   - `~/.local/bin`、`~/.cargo/bin`
   - `~/.volta/bin`、`~/.nvm/...`、`~/.local/share/mise/shims`

---

### 2.2 子进程防泄漏与防卡死容器（`SubprocessRunner`）

**工程约束**：频繁定时执行的菜单栏应用一旦出现子进程未回收，几小时内就会耗尽系统进程句柄或占满内存。

**实现要点**：
1. **并发互斥**：同一 `ProviderID` 同一时刻最多只允许 **1 个在途探测任务**（若上一轮尚未返回，新触发直接复用在途 `Task` 结果，防止并发风暴）。
2. **双管道防死锁**：并发异步读取 `stdout` 与 `stderr`（上限截断如 `1 MB`），避免因管道缓冲区（64KB）写满导致子进程挂起死锁。
3. **超时看门狗与退出清理**：
   - 使用结构化并发任务取消回调 `withTaskCancellationHandler`：一旦超时或父任务取消，先调 `process.terminate()` (`SIGTERM`)，延迟 `300ms` 若 `process.isRunning` 仍为真则发送 `kill(pid, SIGKILL)`。
   - 监听 `NSApplication.willTerminateNotification`，退出前清理所有活跃子进程。

---

### 2.3 全局紧缺度（Bottleneck）与消耗速率（Burn Pace）算法

#### (1) 消耗速率评估（`PaceStatus`）
当某计量器同时具备 `remainingPercent`、下次重置时间 $T_{\text{reset}}$ 与窗口总时长 $D$（例如每周窗口 $D = 7\text{d}$）时，记当前时间为 $T_{\text{now}}$：

$$\text{elapsedRatio} = \operatorname{clamp}\left(1 - \frac{T_{\text{reset}} - T_{\text{now}}}{D},\ 0,\ 1\right)$$

$$\text{usedRatio} = 1 - \frac{\text{remainingPercent}}{100}$$

- 若 $\text{usedRatio} - \text{elapsedRatio} \ge 0.25$ 且 $\text{remainingPercent} \le 40\%$ → 判定为 **`.fastBurn`（消耗偏快，按当前速度将在重置前提前耗尽）**。
- 否则判定为 **`.healthy`（节奏可控）**，界面保持安静不展示额外提示文字。

#### (2) 菜单栏默认聚焦项裁决（`BottleneckMeter`）
从所有已启用工具的有效计量器中选出唯一聚焦项：
1. 排除已过重置时间的离线缓存项。
2. 按 `remainingPercent` **升序**排序（剩余最少者排第一）。
3. 若两个计量器 `remainingPercent` 差值 `< 1%`，优先选择 **`resetsAt` 距离现在更远**的一项（因为等待恢复的时间成本更高）。

---

### 2.4 睡眠唤醒感知与自适应轮询调度

1. **常规后台轮询**：默认每 `180 秒`（3 分钟，用户可设 1 / 3 / 5 / 15 分钟）触发一次，附带 `±5 秒` 随机抖动。
2. **面板展开即时刷新**：用户点击菜单栏打开 Popover 时，若距上次成功刷新超过 `30 秒`，立即触发后台静默刷新。
3. **系统休眠与网络连通性联动（`NWPathMonitor`）**：
   - 收到 `NSWorkspace.screensDidSleepNotification` / `willSleepNotification`：立即暂停轮询计时器，零功耗休眠。
   - 收到 `NSWorkspace.didWakeNotification`：延迟 `2 秒`（等待 Wi-Fi 恢复连接）后自动触发一次全局刷新。
   - 接入原生 `Network.NWPathMonitor` 监听网络状态：当处于无网络态（`.unsatisfied`）时，**跳过依赖外网的探测（Codex / Grok Bot）**避免无意义冷启动子进程与误报超时（Antigravity 本地回环探测仍可按需检测）；当网络恢复 `.satisfied` 后延迟 `2 秒` 防抖自动补刷一次。
4. **单源指数退避**：若某工具连续探测失败（非「宿主未运行」类的异常错误），对其单独执行退避（跳过 1 -> 2 -> 4 个周期），手动点击刷新按钮或打开面板时立即重置退避计数。

---

### 2.5 低余量系统通知幂等去重状态机

为防止菜单栏工具每次轮询都弹出重复通知骚扰用户（并规避滚动窗口 `resetsAt` 返回时间戳存在 `1~5 秒` 服务端动态抖动的问题），`NotificationRuleEngine` 维护持久化轻量状态字典：
- **抗抖动周期键（Jitter-Safe Deduplication Key）**：
  - 当 `resetsAt != nil`：先将时间戳按 **5 分钟（`300 秒`）时间桶向下取整对齐**（`bucket = Int(resetsAt.timeIntervalSince1970) / 300`），且仅当新周期时间相较上次记录推进超过 **`10 分钟（600 秒）`** 时，才认定进入新重置周期，生成键 `"\(providerID).\(meterID).\(bucket)"`。
  - 当 `resetsAt == nil`（少数不返回精确重置时间的指标）：降级使用固定键 `"\(providerID).\(meterID).no_reset"`，锁定触发状态直到该指标 `remainingPercent` 回升至 **`> 30%`** 时自动解锁。
- **状态跃迁规则**：
  - 在**同一个重置周期内**：
    - 首次跌破 `20%` → 发送一次「余量预警」通知，记录该周期已触发 `warn20`。
    - 首次跌破 `5%`（若直接从 25% 跌到 3%，只发这一条紧急通知，不连发两条！）→ 发送一次「即将耗尽」通知，记录已触发 `warn5`。
  - 当进入**下一个新重置周期**（新 `resetsAt` 推进超过 10 分钟，或 `remainingPercent` 回升超过 `80%`）：
    - 自动清空旧周期的通知触发标记；若用户在设置中开启了「满血恢复通知」且上一周期曾触发过 `< 5%` 告警，则发送一条温和的「配额已重置恢复」通知。
