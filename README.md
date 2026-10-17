# termux-feishu-agent 📱🤖

把一台闲置的 Android 手机，变成一个**用飞书（Lark）远程遥控的 AI Agent**——
不用 root、不用服务器、不用电脑，AI 就跑在手机上，能读写手机文件、执行命令、回传文件。

在飞书聊天框里发消息，它就用手机上的算力帮你干活：

- 💬 像聊天一样下任务，AI 在手机上多步执行（读写文件、跑命令、联网查资料）
- 📂 能访问手机存储（`/storage/emulated/0`），查文件、整理照片、读文档
- 📤 把处理结果（文件/图片/代码）直接发回飞书对话
- 🔐 敏感操作（写文件、执行命令）可在飞书里点按钮审批（once / always / reject）
- 🔁 断网、进程崩溃、手机被厂商省电机制冻结后，看门狗自动拉起自愈
- ⏰ 开机自启，重启手机也能自动恢复

## 架构

```
飞书 App（你）
   │  长连接 WebSocket（出站，无需公网 IP / 端口映射）
   ▼
opencode-lark 桥接器（Bun，跑在 Termux）
   │  HTTP + SSE
   ▼
opencode server（127.0.0.1:4096）
   │
   ▼
大模型 API（opencode 免费网关 / 任何 OpenAI 兼容 provider）
```

三个组件全在手机本地，飞书侧只需要一个自建应用做消息通道。
**桥接器不直连模型**，它只是 opencode server 的一个"飞书前端"。

## 这份项目是什么

- 一套**从零到跑通**的分步教程（含每一步的验证方法和踩坑预警）
- 开箱即用的脚本：启动、看门狗、开机自启、体检、常用补丁
- 示例配置（全部脱敏，凭证用环境变量注入）

不包含任何密钥、个人 ID、聊天记录。请在自己的飞书后台创建自己的应用。

## 硬件 / 系统要求

| 项 | 要求 |
|---|---|
| 手机 | Android aarch64（arm64），Android 10+ 建议；**无需 root** |
| 系统 | 任意能装 Termux 的 ROM（部分国产 ROM 的省电冻结见 [04-autostart](docs/04-autostart.md#厂商省电冻结)） |
| 网络 | 能访问模型 API；GitHub 下载可能需要代理（见各文档说明） |

> 本项目在 **Android arm64 + Termux（bionic）** 上实测跑通。
> opencode 官方二进制在 Android 上必须打 seccomp 补丁才能跑（详见 [01-install](docs/01-install-termux.md#安装-opencode)），
> 这是整个项目里最"硬核"的一步，脚本已备好。

## 快速开始（5 步）

1. **装环境**：Termux 基础包 + Bun + Node.js + opencode（含 seccomp 补丁）
   → [docs/01-install-termux.md](docs/01-install-termux.md)
2. **建飞书应用**：开放平台建自建应用、配权限、配两处长连接订阅、发布
   → [docs/02-feishu-app.md](docs/02-feishu-app.md)
3. **装桥接器并跑通**：`npm i -g opencode-lark`、写凭证、启动、发第一条消息
   → [docs/03-bridge.md](docs/03-bridge.md)
4. **自启 + 看门狗**：Termux:Boot 开机自启，看门狗自愈
   → [docs/04-autostart.md](docs/04-autostart.md)
5. **（可选）打补丁**：消息去重、回传文件目录白名单、`/run` 直达命令等增强
   → [docs/05-patches.md](docs/05-patches.md)

出问题了先查 → [docs/06-troubleshooting.md](docs/06-troubleshooting.md)（症状 → 原因 → 修法对照表）。

## 仓库结构

```
termux-feishu-agent/
├── README.md                 ← 你在这里
├── docs/
│   ├── 01-install-termux.md  # 软件安装 + opencode seccomp 补丁（最关键一步）
│   ├── 02-feishu-app.md      # 飞书开放平台建应用（两处订阅，别只配一处）
│   ├── 03-bridge.md          # 桥接器安装配置 + 模型 + 跑通验收
│   ├── 04-autostart.md       # 开机自启 + 看门狗 + 厂商冻结
│   ├── 05-patches.md         # 可选增强补丁（含安全警告）
│   └── 06-troubleshooting.md # 故障排查手册
├── scripts/
│   ├── start-bridge.sh       # 幂等启动（server + 桥接器）
│   ├── watchdog.sh           # 一次性体检：缺什么拉什么
│   ├── watchdog-loop.sh      # 常驻看门狗循环（flock 单例）
│   ├── boot-start-all.sh     # 放进 ~/.termux/boot/ 的开机自启脚本
│   ├── doctor.sh             # 一键体检当前环境
│   ├── opencode-shim.sh      # $PREFIX/bin/opencode 启动壳
│   └── patch/
│       ├── apply_seccomp_patches.py   # opencode 1.19.0 三层 seccomp 补丁
│       ├── patch_close_range.py       # 通用版 close_range 调用点补丁
│       ├── apply-dedup-window.py      # 飞书消息重投去重（强烈建议）
│       ├── apply-trim-command.py      # 斜杠命令前导空白修复（强烈建议）
│       ├── apply-upload-dirs.py       # 回传文件目录白名单可配置
│       └── apply-run-command.py       # /run 斜杠命令（安全敏感，默认不打）
└── config-examples/
    ├── opencode.json         # opencode server 配置示例（V1 权限语法）
    ├── opencode-lark.jsonc   # 桥接器配置示例
    └── feishu.env.example    # 凭证模板（真实凭证绝不入库）
```

## 实测通过的版本

| 组件 | 版本 | 备注 |
|---|---|---|
| Termux | bionic 构建（GitHub/官方源均可） | 非 proot 容器，直接跑 |
| bun | 1.4.3 | `pkg install bun` |
| nodejs | v24.x | 只为 `npm i -g` |
| opencode | 1.19.0（linux-arm64-musl） | 必须 `pkg install llvm` 后打 seccomp 补丁 |
| opencode-lark | 0.2.2（npm） | 飞书桥接器 |
| opencode-termux | 1.19.0-347（npm，第三方打包） | 装机 + musl runtime 的便捷途径 |

其他版本原则上也能跑，但 seccomp 补丁的偏移量与二进制版本绑定
（[01-install](docs/01-install-termux.md#安装-opencode) 有通用补丁方案）。

## 安全须知（必读）

- **凭证即权限**：`FEISHU_APP_ID/SECRET` 泄露 = 别人可以伪装你的 bot。
  放在 `chmod 600` 的文件里，**绝不要提交进 git**（`.gitignore` 已挡）。
- **这台手机对"能给 bot 发消息的人"开放到什么程度，取决于你自己**：
  - 默认权限配置里 `bash: "ask"`——AI 每次要执行命令都会在飞书里弹审批按钮；
  - 打了 `/run` 补丁后，**任何能跟 bot 私聊的人都能直接执行手机上的命令**，
    所以该补丁默认不打，打之前想清楚（见 [05-patches](docs/05-patches.md)）。
- opencode server 只监听 `127.0.0.1`，不对外网开放。
- 本仓库所有示例均已脱敏：不含 App ID/Secret、open_id、chat_id、日志。

## 谁适合用这个项目

- 有闲置 Android 手机 + 想要一个**私人、本地、随身**的 AI agent
- 想在微信/飞书之外，用正经的 IM 开放平台做自动化入口
- 对 "Android seccomp 挡 syscall 怎么二进制补丁" 感兴趣的极客（docs/01 值得一读）

## License

MIT，见 [LICENSE](LICENSE)。

## 致谢

- [opencode](https://github.com/sst/opencode) —— 本体 AI 编码 agent
- [opencode-lark](https://github.com/guazi04/opencode-lark) —— 飞书桥接器（本项目的大多数能力来自它）
- [opencode-termux](https://www.npmjs.com/package/opencode-termux) —— Android 便捷打包
