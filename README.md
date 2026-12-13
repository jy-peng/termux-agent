<div align="center">

# 📱 termux-agent

### 把闲置的 Android 手机，变成飞书里随叫随到的 AI Agent

**不 root · 不用服务器 · 不开电脑** —— AI 就跑在手机上，飞书聊天框里下任务

[![License: MIT](https://img.shields.io/badge/License-MIT-22c55e.svg)](LICENSE)
[![Platform](https://img.shields.io/badge/platform-Android_×_Termux-3DDC84?logo=android&logoColor=white)](https://termux.dev)
[![powered by](https://img.shields.io/badge/agent-opencode-2563eb)](https://opencode.ai)
[![bridge](https://img.shields.io/badge/bridge-opencode--lark-f59e0b)](https://github.com/guazi04/opencode-lark)

</div>

---

## ✨ 它能干什么

在飞书里像聊天一样发消息，手机上的 AI 就开始干活：

| | 能力 |
|---|---|
| 💬 | 多步智能任务：读写文件、写代码、跑命令、联网查资料 |
| 📂 | 直达手机存储：翻文档、整理照片、读 `/storage/emulated/0` 下的一切 |
| 📤 | 结果直接发回来：处理好的文件/图片出现在对话里 |
| 🔐 | 敏感操作飞书里点按钮审批（一次放行 / 永久放行 / 拒绝） |
| 🔁 | 全链路自愈：崩溃、断网、被系统冻结后，看门狗自动拉起 |
| ⏰ | 开机自启：手机重启也照常上岗 |

典型用法：*「把 DCIM 里上周的截图挑出来拼成长图发我」「读一下这个 PDF 里的价格表整理成表格」「写个脚本每天 8 点把天气推给我」*——在地铁上、在电脑前、在任何地方。

## 🏗️ 架构

```
 飞书 App（你）
    │  WebSocket 长连接（出站，无需公网 IP / 端口映射）
    ▼
 opencode-lark 桥接器（Bun，跑在 Termux）
    │  HTTP + SSE
    ▼
 opencode server（127.0.0.1:4096）
    │
    ▼
 大模型（任意 OpenAI 兼容 API / opencode 免费网关⚠️已不可靠）
```

三个组件全部运行在手机本地，飞书侧只需一个自建应用做消息通道。
**桥接器不直连模型**——它只是 opencode server 的一个"飞书前端"。

### 完整架构：记忆、沉淀、自愈与待办（进阶）

上面是跑通所需的最小链路。实际在用的版本在这之上继续扩展，成了一套常驻的个人 Agent——
有长期记忆、会自动总结经验、会主动提醒待办，并在手机上无人值守自愈。一句话概括：

> 飞书是入口，opencode 是大脑，文件是记忆，看门狗是免疫系统，做梦是淋巴系统。

```text
飞书（手机 / 电脑聊天框）
  │  飞书长连接 WebSocket（出站，无需公网 IP）
  ▼
入口  opencode-lark 桥接器 ── 消息去重 · 卡片渲染 · /model、/effort 等命令
  │  HTTP + SSE
  ▼
大脑  opencode server ── 会话引擎 · 文件/命令工具 · 主 Agent / 只读 Agent / 子 Agent · 免费模型接入
  │  每轮只带行为规则和技能清单，其余内容按需读取
  ▼
记忆（文件即记忆） 常驻规则 → 技能正文（懒加载）→ 事实与原文 → 检索索引（FTS5 + BM25）
  ▲  写入：沉淀器（每轮对话后自动归类）     整理：做梦（定期整理，先快照，验收不过就回滚）

秘书  待办账本 → 定时规则粗筛 → 模型判断是否打扰 → 飞书卡片提醒（每天 ≤5 条、夜间静默）
免疫  看门狗 30s 巡检 · 定时守护 · 模型探针 + 熔断 · 每日备份 · 每天 08:30 日报
```

**哪些在本仓库里**：

| 模块 | 状态 | 位置 |
|---|:---:|---|
| 一键装机、体检、安装与排障教程 | ✅ 已开源 | `scripts/bootstrap.sh`、`scripts/doctor.sh`、`docs/01–07` |
| opencode 安装与 seccomp 二进制补丁 | ✅ 已开源 | `scripts/patch/` |
| 飞书桥接器增强补丁（消息去重、模型报错提示等） | ✅ 已开源 | `scripts/patch/` |
| 开机自启 + 看门狗 | ✅ 已开源 | `scripts/boot-start-all.sh`、`scripts/watchdog*.sh` |
| 四层记忆 + 全文检索 | 📄 仅公开设计 | [docs/08](docs/08-architecture.md) |
| 沉淀器 / 做梦（影子模式） | 📄 仅公开设计 | [docs/08](docs/08-architecture.md) |
| 待办秘书（主动提醒） | 📄 仅公开设计 | [docs/08](docs/08-architecture.md) |
| 模型探针 + 熔断、每日备份、日报 | 📄 仅公开设计 | [docs/08](docs/08-architecture.md) |

各层的完整设计图与取舍（四层记忆、沉淀器、做梦、免疫层、故障恢复矩阵、待办秘书）
见 [docs/08 · 系统架构全貌](docs/08-architecture.md)。

## 🤖 推荐路线：让 AI 替你装

不想敲几十条命令？只要电脑上装了任意 AI 编码 agent（Claude Code / Cursor / opencode…）：

1. **手机**（Termux 里 3 条命令）：开 SSH
2. **电脑**：把一段话 + 本仓库链接发给你的 AI agent
3. AI 通过 SSH 接管手机，自动完成：装环境 → 打 seccomp 补丁 → 装桥接器 → 配自启 → 启动 → 引导你在飞书后台收尾

```text
请阅读 https://raw.githubusercontent.com/jy-peng/termux-agent/main/AGENT_INSTALL.md，
严格按它操作，把 termux-agent 装到我的手机上。
我的手机 SSH: ssh -p 8022 u0_aXXX@手机IP
```

完整说明与安全边界 → [docs/07 · AI Agent 代装指南](docs/07-agent-assisted-setup.md)，
作业书本体 → [AGENT_INSTALL.md](AGENT_INSTALL.md)。

## 🚀 快速开始

| 步骤 | 内容 | 教程 |
|:---:|---|---|
| 1️⃣ | 装环境：Termux 基础包 + Bun + opencode（**含 seccomp 二进制补丁**） | [docs/01](docs/01-install-termux.md) |
| 2️⃣ | 飞书开放平台建应用：权限、两处长连接订阅、发布 | [docs/02](docs/02-feishu-app.md) |
| 3️⃣ | 装桥接器、写凭证、发第一条消息 | [docs/03](docs/03-bridge.md) |
| 4️⃣ | 开机自启 + 看门狗，7×24 存活 | [docs/04](docs/04-autostart.md) |
| 5️⃣ | 可选增强：消息去重、文件白名单、`/run` 直达命令 | [docs/05](docs/05-patches.md) |

> 卡住了 → [docs/06 排障手册](docs/06-troubleshooting.md)：20+ 条「症状 → 原因 → 修法」速查。

一键体检装到什么程度了：

```bash
bash scripts/doctor.sh
```

## 🧨 这个项目最难的一步（已替你踩平）

opencode 官方二进制在 Android 上**裸装必死**（`Bad system call`）：
Android 的 app 级 seccomp 白名单在 API 34 前不含 `close_range` syscall，
而内核对白名单外的 syscall 是**直接杀进程**，libc 的降级逻辑永远走不到。

解法是给二进制打补丁——三层拦截、机器码由汇编器生成、幂等可重放：

```bash
python3 scripts/patch/apply_seccomp_patches.py ~/.opencode
```

原理、验证方法、换版本怎么办，全在 [docs/01](docs/01-install-termux.md#4-打-seccomp-补丁必做)。

## 📦 实测通过的版本

| 组件 | 版本 |
|---|---|
| Android | arm64（aarch64），无需 root |
| Termux | bionic 构建 |
| bun | 1.4.x |
| opencode | 1.19.0（linux-arm64-musl + seccomp 补丁） |
| opencode-lark | 0.2.2（npm） |

## 📂 仓库结构

```
termux-agent/
├── AGENT_INSTALL.md        ← 给 AI agent 的代装作业书（配合 docs/07）
├── docs/
│   ├── 01-install-termux.md  # 软件安装 + opencode seccomp 补丁（最关键一步）
│   ├── 02-feishu-app.md      # 飞书开放平台建应用（两处订阅，别只配一处）
│   ├── 03-bridge.md          # 桥接器安装配置 + 模型 + 跑通验收
│   ├── 04-autostart.md       # 开机自启 + 看门狗 + 厂商冻结
│   ├── 05-patches.md         # 可选增强补丁（含安全警告）
│   ├── 06-troubleshooting.md # 故障排查手册
│   ├── 07-agent-assisted-setup.md # 零命令行：AI 代装路线
│   └── 08-architecture.md    # 完整系统架构：记忆 / 沉淀 / 做梦 / 自愈 / 待办（设计文档）
├── scripts/
│   ├── bootstrap.sh         ← 一键装机（幂等，AI 代装的核心）
│   ├── start-bridge.sh      # 幂等启动（server + 桥接器）
│   ├── restart-bridge.sh    # 干净重启（改配置后用）
│   ├── watchdog.sh          # 一次性体检：缺什么拉什么
│   ├── watchdog-loop.sh     # 常驻看门狗（flock 单例）
│   ├── boot-start-all.sh    # 放进 ~/.termux/boot/ 的开机自启脚本
│   ├── doctor.sh            # 一键体检
│   ├── opencode-shim.sh     # opencode 启动壳
│   └── patch/
│       ├── apply_seccomp_patches.py   # opencode 1.19.0 三层 seccomp 补丁
│       ├── patch_close_range.py       # 通用版 close_range 调用点补丁
│       ├── apply-dedup-window.py      # 飞书消息重投去重（强烈建议）
│       ├── apply-trim-command.py      # 斜杠命令前导空白修复（强烈建议）
│       ├── apply-upload-dirs.py       # 回传文件目录白名单可配置
│       ├── apply-stream-error-notify.py # 模型调用失败回飞书提示（不再静默）
│       └── apply-run-command.py       # /run 斜杠命令（安全敏感，默认不打）
└── config-examples/
    ├── opencode.json         # opencode server 配置示例（V1 权限语法）
    ├── opencode-lark.jsonc   # 桥接器配置示例
    └── feishu.env.example    # 凭证模板（真实凭证绝不入库）
```

## 🔐 安全须知

- **凭证即权限**：`App Secret` 泄露 = 别人能伪装你的 bot。放 `chmod 600` 的文件里，永不入库。
- **开放程度自己定**：默认 `bash: "ask"`，AI 每次要执行命令都在飞书弹审批；
  私人手机只有自己聊可以改 `allow`。
- `/run` 补丁等于「能给 bot 发消息的人就能在你手机上执行命令」——默认不打，想清楚再开。
- opencode server 只监听 `127.0.0.1`，不对外网开放。
- 本仓库不含任何密钥、个人 ID、日志；`data/`、`*.log`、`*.env` 已被 `.gitignore` 挡住。

## 🙏 致谢

- [opencode](https://github.com/sst/opencode) — 本体 AI agent
- [opencode-lark](https://github.com/guazi04/opencode-lark) — 飞书桥接器（大多数能力来自它）
- [opencode-termux](https://www.npmjs.com/package/opencode-termux) — Android 便捷打包

## 📄 License

[MIT](LICENSE) · 如果这个项目帮到了你，欢迎点个 ⭐
