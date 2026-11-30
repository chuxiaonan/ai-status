# CONTRIBUTING.md — 项目移交与研发协作规范

本文档面向后续接手或参与 `ai-status` 开发的工程师与协作者，定义快速上手流程、分支提交规范、开发 SOP 及交付验收标准。

---

## 1. 接手项目第一步（Onboarding Checklist）

如果你刚刚接手本仓库，请按以下顺序在 15 分钟内完成上下文对齐：

1. **阅读全局约束**：通读 [`AGENTS.md`](./AGENTS.md)，明确非沙盒只读安全边界与「薄壳 App + `AIStatusKit` 本地包」结构铁律。
2. **阅读设计基线**：
   - 读 [`doc/00-overview.md`](./doc/00-overview.md) 与 [`doc/01-ui-ux-design.md`](./doc/01-ui-ux-design.md) 明确界面交互与三种菜单栏形态。
   - 读 [`doc/02-architecture.md`](./doc/02-architecture.md) 与 [`doc/03-providers-and-tech-impl.md`](./doc/03-providers-and-tech-impl.md) 明确分层架构与三款工具的数据协议。
3. **对照里程碑启动**：打开 [`doc/04-roadmap-and-handoff.md`](./doc/04-roadmap-and-handoff.md)，查看当前所处里程碑（若 `Packages/` 尚未创建，从 **M0 本机协议报文核验与骨架搭建** 开始）。

---

## 2. Git 工作流与提交规范

### 2.1 分支策略

- `main`：稳定主干分支，随时保持可编译与测试全绿。
- 功能与修复使用短生命周期特性分支：
  - `feat/<topic>`：新功能或里程碑模块（如 `feat/m1-core-models`、`feat/provider-codex`）
  - `fix/<topic>`：缺陷修复或协议字段兼容调整（如 `fix/antigravity-csrf-header`）
  - `docs/<topic>`：设计文档、ADR 或注释更新
  - `refactor/<topic>`：不改变外部行为的代码重构
  - `chore/<topic>`：构建脚本、工程配置维护

### 2.2 Commit Message 规范（Conventional Commits）

采用祈使句格式，中文或英文均可（建议同一阶段保持一致），标题不超过 72 字符：

```text
<type>(<scope>): <summary>

[可选正文：说明为什么要做此修改、关键权衡或兼容注意点]
```

- **常用 `type`**：`feat`、`fix`、`docs`、`refactor`、`test`、`perf`、`chore`
- **推荐 `scope`**：`core`、`ui`、`menubar`、`codex`、`antigravity`、`grokbot`、`infra`、`app`、`docs`
- **示例**：
  - `feat(codex): implement app-server rateLimits JSON-RPC probe`
  - `fix(antigravity): fallback to cached snapshot when language server is offline`
  - `docs(adr): record decision on ImageRenderer non-template menu bar icon`

---

## 3. 代码组织与修改边界规范

1. **严控 `.xcodeproj` 变更**
   - 除首次初始化 `App/AIStatus.xcodeproj`、修改 `Info.plist` / `Entitlements` / 应用图标外，其余 PR **不应包含 `project.pbxproj` 改动**。
   - 所有新增源码文件直接放入 `Packages/AIStatusKit/Sources/AIStatusKit/<Subfolder>/`，SwiftPM 会自动发现并编译。
2. **新增或修改 Provider 标准作业流程（SOP）**
   1. **报文采样与脱敏**：先在开发机用命令行验证目标工具的真实返回结构，去除敏感信息后存入 `Packages/AIStatusKit/Tests/AIStatusKitTests/Fixtures/<provider>/`。
   2. **独立 DTO 解码**：在 `Providers/<Name>/DTOs.swift` 中定义外部原始协议结构体（字段尽量使用 `Optional` 容忍上游小版本微调），**严禁把外部协议 DTO 直接暴露给 UI 层**。
   3. **映射统一领域模型**：将 DTO 转换为统一的 `ProviderSnapshot` 与 `[QuotaMeter]`。
   4. **补齐三态单测**：编写正常解析、高危余量计算、离线/未授权降级测试。
   5. **接入 Mock 预览**：在 `MockQuotaProvider` 中补充对应示例数据，确保未安装该工具的开发者也能在 Xcode Preview 中调试 UI。

---

## 4. 交付验收清单（Definition of Done）

每次完成一个阶段或准备合并到 `main` 前，请逐项自检：

- [ ] **编译与测试全通**：`swift test --package-path Packages/AIStatusKit` 零失败、Swift 6 并发零警告。
- [ ] **隐私安全自检**：`git diff` 中无任何硬编码 Token、真实邮箱、个人目录绝对路径（如 `/Users/xxx`）或未脱敏样本文件。
- [ ] **进程干净度检查**：运行应用触发刷新及退出应用后，`ps aux` 中无残留的孤儿 `codex app-server` 或其他探测子进程。
- [ ] **视觉与深浅色校验**：在 macOS 浅色与深色壁纸/外观下分别检查菜单栏三种显示模式与 Popover 面板，确认无文字截断、对比度异常或数字跳动。
- [ ] **文档同步更新**：若实现细节与 `doc/` 初始设计存在实测差异（例如客户端升级了本地接口路径），已将实测结论回写至 `doc/03-providers-and-tech-impl.md`。
