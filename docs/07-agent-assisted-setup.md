# 07 · 让 AI 替你装（零命令行路线）

> 懒人版：**你只需要在手机上敲 3 条命令 + 在电脑上粘贴一段话**，
> 剩下的（装环境、打 seccomp 补丁、装桥接器、配自启、启动）全部由
> 电脑上的 AI agent 通过 SSH 替你完成。

## 前提

| 需要 | 说明 |
|---|---|
| 一台电脑 | 装有任意 AI 编码 agent：Claude Code / Cursor / opencode / Cline… |
| 同一 WiFi | 手机和电脑连同一个局域网 |
| 飞书应用已建好 | App ID + App Secret 在手（[docs/02](02-feishu-app.md)，约 15 分钟） |

## 第 1 步：手机上开 SSH（3 条命令）

Termux 里执行：

```bash
pkg install -y openssh
passwd     # 设个临时密码（装完会关掉 SSH，别用常用密码）
sshd       # 启动，监听 8022
whoami; ifconfig wlan0 | grep 'inet '   # 记下用户名（u0_a 开头）和 IP
```

## 第 2 步：电脑上先免密（一次性）

```bash
ssh-copy-id -p 8022 u0_aXXX@手机IP     # 输一次刚才的密码
ssh -p 8022 u0_aXXX@手机IP 'echo ok'   # 输出 ok 就通了
```

## 第 3 步：把这段话发给电脑上的 AI agent

```
请阅读 https://raw.githubusercontent.com/jy-peng/termux-agent/main/AGENT_INSTALL.md，
严格按它操作，把 termux-agent 装到我的手机上。
我的手机 SSH: ssh -p 8022 u0_aXXX@手机IP
飞书 App ID: cli_xxxx（Secret 我私发给你，别回显）
模型别用默认免费网关（2026-11 起已不可靠，失败还静默），给我一个 OpenAI 兼容的 baseURL/key/模型名。装完告诉我怎么验收。
```

之后 AI 会按作业书执行 6 个阶段：收集信息 → 打通 SSH → 一键装机 →
写凭证 → 打补丁重启 → 让你去飞书后台保存配置 → 端到端验收。
**中途只需要你做两件事**：私发 App Secret；在飞书开放平台保存两处
「长连接」+ 发布版本（[为什么顺序不能反](02-feishu-app.md#5-⚠️-保存长连接的顺序坑)）。

## 装完之后

- 验收标准：飞书私聊 bot 发"你好"，AI 回复
- **关掉 SSH**（推荐）：手机 Termux 里 `pkill sshd`（或让 AI 替你执行）
- 临时密码作废：`passwd` 设的是临时的，不在乎可不管

## 手动装 vs AI 代装

| | 手动（docs 01-05） | AI 代装（本篇） |
|---|---|---|
| 你要敲的命令 | 全程几十条 | 手机 3 条 + 电脑 2 条 |
| 耗时 | 1-2 小时 | 15-30 分钟 |
| 适合 | 想搞懂原理 | 想直接用 |

出问题随时切回手动路线：AI 卡住的地方，基本都能在
[docs/06 排障手册](06-troubleshooting.md)里对号入座。
