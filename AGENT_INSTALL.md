# AGENT_INSTALL.md — AI Agent 代装作业书

> **读者**：操作"电脑"的 AI 编码 agent（Claude Code / Cursor / opencode / Cline 等均可）。
> 你将通过 SSH 控制一台 **Android 手机的 Termux**，把
> [termux-agent](https://github.com/jy-peng/termux-agent)（飞书遥控的手机 AI Agent）完整装好。
> **人类用户**在手机和电脑旁边配合，其余都是你的活。
>
> **执行规则**
> 1. 严格按阶段顺序，**每个【验证】通过才准进下一阶段**；
> 2. 失败先查文末「故障对照表」和仓库 docs/06，**禁止跳步、禁止即兴发挥**；
> 3. 所有远程命令格式：`ssh -p 8022 <user>@<ip> '<命令>'`（单引号包命令）；
> 4. **密钥只通过文件传递**（heredoc 写文件），不放进命令行参数、不回显到日志；
> 5. 只动手机 `$HOME` 下的文件，不改仓库脚本内容，不做任何 git 提交。

---

## 阶段 0 · 从用户收集信息

| 信息 | 必须 | 说明 |
|---|---|---|
| 飞书 `App ID`（`cli_` 开头）+ `App Secret` | ✅ | 用户已在飞书开放平台建好应用（没建→让用户按仓库 docs/02 操作，约 15 分钟） |
| 手机 SSH：`<user>@<ip>` | ✅ | 阶段 1 拿到 |
| 自定义模型 API（baseURL/key/模型名） | **强烈建议提供** | 不给则用 opencode 内置免费网关，但 2026-11 起免费模型普遍不可用（用量到限/地区限制，失败还静默），装完可能一句话都回不出 |
| 是否要 `/run` 补丁 | 默认**否** | ⚠️ 安全敏感，除非用户明确要求并知晓风险，否则不打 |

## 阶段 1 · 打通 SSH（需要用户配合 3 条命令）

让用户在**手机 Termux** 里执行：

```bash
pkg install -y openssh
passwd          # 设置一个临时密码（告诉用户别用常用密码，装完可 pkill sshd 关闭）
sshd            # 启动，监听 8022
whoami; ifconfig wlan0 | grep 'inet '    # 把输出里的用户名和 IP 报给你
```

你在**电脑**上：

```bash
ssh-keygen -t ed25519                    # 已有 key 就跳过
ssh-copy-id -p 8022 <user>@<ip>          # 首次输上面设的密码，之后就免密了
```

**【验证 1】** `ssh -p 8022 <user>@<ip> 'echo PHONE_OK'` 输出 `PHONE_OK`。

> 注意：`<user>` 是 `u0_a` 开头的一串，不是 "root"；手机和电脑必须在**同一局域网**。

## 阶段 2 · 下载仓库 + 一键装机

bootstrap 脚本是幂等的，失败可以直接重跑：

```bash
ssh -p 8022 <user>@<ip> 'git clone --depth 1 https://github.com/jy-peng/termux-agent ~/termux-agent 2>/dev/null; bash ~/termux-agent/scripts/bootstrap.sh --yes'
```

- clone 超时 → 手机开代理后加 `USE_PROXY=1` 重跑
- 脚本会自动完成：系统包 → opencode + **seccomp 二进制补丁** → 桥接器 → 配置模板 → 推荐补丁 → 开机自启 → 启动

**【验证 2】** `ssh -p 8022 <user>@<ip> 'bash ~/termux-agent/scripts/doctor.sh'`
第 1、2 节（基础工具 / opencode）全绿，无 `✘ 缺 ~/.opencode/...`。

（可选自定义模型）让用户提供 baseURL/key/模型名，替用户改
`~/.config/opencode/opencode.json` 的 `provider.my-llm` 与 `model` 字段，
并把 key 写进 `~/.config/agent-bridge/credentials/feishu.env` 同目录另建
`model.env`（同样 chmod 600），改完重启链路（阶段 4 的 restart 命令）。

## 阶段 3 · 写入凭证（文件方式，绝不进命令行历史）

```bash
ssh -p 8022 <user>@<ip> 'mkdir -p ~/.config/agent-bridge/credentials && cat > ~/.config/agent-bridge/credentials/feishu.env <<"EOF"
export FEISHU_APP_ID="cli_真实ID"
export FEISHU_APP_SECRET="真实SECRET"
EOF
chmod 700 ~/.config/agent-bridge/credentials && chmod 600 ~/.config/agent-bridge/credentials/feishu.env'
```

（单引号内的值替换成真实的；Secret 请让用户私下提供，别让它出现在你的输出里。）

**【验证 3】** `ssh ... 'grep -c "^export FEISHU_" ~/.config/agent-bridge/credentials/feishu.env'`
输出 `2`，且 `stat -c %a` 为 `600`。

## 阶段 4 · 打推荐补丁 + 重启链路

```bash
ssh -p 8022 <user>@<ip> 'cd ~/termux-agent
  python3 scripts/patch/apply-dedup-window.py
  python3 scripts/patch/apply-trim-command.py
  python3 scripts/patch/apply-upload-dirs.py
  python3 scripts/patch/apply-stream-error-notify.py
  bash scripts/restart-bridge.sh'
```

**【验证 4】**
- `ssh ... 'bash ~/termux-agent/scripts/doctor.sh'` 第 4 节：server ✔ 桥接器 ✔
- `ssh ... 'grep -iE "ws|connect" ~/agent-bridge/lark.log | tail -3'` 有连接成功记录

## 阶段 5 · 飞书后台收尾（只能人类做，转告用户）

> 现在去飞书开放平台：**事件订阅**和**回调订阅**两处都选「使用长连接接收事件」并**保存**
> （桥接器已在跑，这次能保存成功），然后**发布新版本**。
> 两处分区不要漏：漏回调订阅，点按钮会报 200340。

## 阶段 6 · 端到端验收

让用户在飞书私聊 bot 发一句"你好"。

- AI 回复 → **装机完成** ✅（可以顺手让用户发 `pkill sshd` 给手机关掉 SSH，或你执行）
- 不回复 → 按仓库 docs/06-troubleshooting.md 的 7 步检查表逐条来，
  逐条把结果汇报给用户，不要猜。

---

## 故障对照表

| 症状 | 修法 |
|---|---|
| `Bad system call` | seccomp 补丁没打：`python3 ~/termux-agent/scripts/patch/apply_seccomp_patches.py ~/.opencode` |
| server 秒退，日志 `EROFS mkdir '/tmp'` | `export TMPDIR=$PREFIX/tmp`（bootstrap 已处理，手动跑时常见） |
| `Error relocating .../libtagfix.so` | `unset LD_PRELOAD`（bootstrap 已处理） |
| 桥接器日志 `ECONNREFUSED ::1:4096` | `OPENCODE_SERVER_URL` 必须是 `http://127.0.0.1:4096` |
| server 秒退 `V2 permissions are not supported` | opencode.json 用了官网 V2 语法，用仓库示例覆盖 |
| 点卡片按钮 200340 | 用户漏配「回调订阅」（阶段 5） |
| 保存长连接报「应用未建立长连接」 | 桥接器没在跑就去保存了 → 先完成阶段 4 再让用户保存 |
| clone/npm 超时 | 手机上开代理，`USE_PROXY=1 bash ~/termux-agent/scripts/bootstrap.sh` |
| `patch_close_range`/llvm 报缺 | `pkg install -y llvm` 后重跑 bootstrap |

## 红线（违反即停止并询问用户）

- 不打 `/run` 补丁（除非用户明确要求）
- 不向任何第三方地址发送用户的密钥/内容；密钥不回显
- 不修改仓库内脚本；不 push / 不 commit
- 装完后提醒用户：关掉 sshd（`pkill sshd`）、删掉临时密码
