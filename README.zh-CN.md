# AIStatus

> **macOS 15+ 原生菜单栏 AI 工具配额监控小工具** — 实时一眼掌握 **OpenAI Codex**、**Google Antigravity** 与 **Grok Bot** 的剩余额度与重置倒计时。

[English](./README.md) | 简体中文

<p align="center">
  <img src="./doc/assets/popover-zh.png" alt="AIStatus 下拉面板预览（简体中文）" width="380" />
</p>

---

## 核心特性

- **三款工具零配置本地只读接入**：
  - **OpenAI Codex**：只读解析 `~/.codex/auth.json`，零子进程直连 `wham/usage` 获取 5 小时窗口、每周配额与附加 Credits（同时支持 `codex app-server` 备选）。
  - **Google Antigravity**：自动发现 Antigravity 2.0 守护进程配置（`~/.gemini/antigravity/daemon/*.json`）及本地 Language Server，拉取各模型组配额池；关闭 IDE 时优雅展示缓存态并自动推算周期回满。
  - **Grok Bot**：纯 Swift Base32 解码只读桌面端 `sand-client-persistence/*.weekly-usage.cache` 明文缓存（严守红线，绝不触碰加密的 `sand-secrets.json`），同时兼容 `grokbot` CLI 与本地账本。
- **统一「剩余电量」心智模型**：将各家异构的已用比例与剩余分数统一归一化为 `0%–100%` 剩余百分比，采用保守取整规则（`0 < x < 1` 显 `<1%`，其余向下取整）。
- **三种刘海屏友好菜单栏形态**：
  - **智能聚焦（默认）**：图标 + 当前最紧缺工具短码与百分比，充裕时系统单色静默，跌破阈值自动亮起琥珀/珊瑚红预警色。
  - **极简纯图标**：仅占约 `22pt` 宽度，预警时叠加角标圆点。
  - **多指标紧凑并排**：同屏展示所有已启用工具的微型电量条（`CD` / `AG` / `GR`）。
- **中英双语界面**：默认自动跟随 macOS 系统语言，并支持在「设置 → 通用」中实时切换中文 / English（无需重启）。
- **零外部依赖原生体验**：纯 **Swift 6 + SwiftUI**，无 Dock 图标（`LSUIElement`）、支持开机自启（`SMAppService`）、休眠唤醒与 `NWPathMonitor` 断网感知、5 分钟桶抗抖动通知去重与一键 **Doctor 连接体检**。

---

## 快速构建与运行

环境要求：**macOS 15.0 (Sequoia)+**、**Swift 6.0+**（仅需系统 Command Line Tools 即可构建，无需安装完整 Xcode.app）。

```bash
# 1. 运行全量单元测试
swift test --package-path Packages/AIStatusKit

# 2. 一键构建并签名 Release 版菜单栏应用 dist/AIStatus.app
./scripts/build-app.sh

# 3. 启动运行
open dist/AIStatus.app
```

---

## 文档与工程规范导航

- [`AGENTS.md`](./AGENTS.md)：面向人类开发者与 AI 编程助手的最高优先级工程约束与安全红线。
- [`CONTRIBUTING.md`](./CONTRIBUTING.md)：接手上手清单、Git 分支与提交规范、新增 Provider 开发 SOP。
- [`doc/00-overview.md`](./doc/00-overview.md)：产品定位、范围边界与领域术语表。
- [`doc/01-ui-ux-design.md`](./doc/01-ui-ux-design.md)：菜单栏三模式、Popover 详情面板与色彩体系设计。
- [`doc/02-architecture.md`](./doc/02-architecture.md)：四层架构、持久化契约与架构决策记录（ADR-001 ~ ADR-005）。
- [`doc/03-providers-and-tech-impl.md`](./doc/03-providers-and-tech-impl.md)：三款工具采集协议实测方案与 macOS 底层技术实现。
- [`doc/04-roadmap-and-handoff.md`](./doc/04-roadmap-and-handoff.md)：分阶段研发路线图、风险矩阵与移交指南。

---

## 隐私与免责声明

- **严格只读**：绝不修改任何第三方客户端目录，绝不尝试破解或解密客户端私有加密文件；无任何遥测上报，手动覆盖凭证仅存于 macOS 系统 Keychain。
- **非官方工具**：本项目为独立开源工具，与 OpenAI、Google、xAI 无任何官方关联。

---

## 开源协议

本项目基于 [MIT License](./LICENSE) 开源。
