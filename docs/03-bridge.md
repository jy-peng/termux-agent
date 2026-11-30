# 03 · 安装桥接器并跑通

目标：装 `opencode-lark`，写好配置，从飞书发出第一条消息并收到 AI 回复。

前置：[01](01-install-termux.md) 的 opencode server 能跑、[02](02-feishu-app.md) 的应用已建好
（**先别保存"长连接"配置**——顺序见 02 第 5 节）。

## 1. 安装

```bash
npm i -g opencode-lark
```

它是个 npm 包，源码落在 `$PREFIX/lib/node_modules/opencode-lark/`，
入口是 `src/index.ts`（由 bun 直接跑 TS）。

> 为什么必须 bun：它用 `bun:sqlite` 存会话映射（`data/sessions.db`），node 跑不了。

## 2. 凭证文件

```bash
mkdir -p ~/agent-bridge ~/.config/agent-bridge/credentials
cat > ~/.config/agent-bridge/credentials/feishu.env <<'EOF'
export FEISHU_APP_ID="cli_你的AppID"
export FEISHU_APP_SECRET="你的AppSecret"
EOF
chmod 700 ~/.config/agent-bridge/credentials
chmod 600 ~/.config/agent-bridge/credentials/feishu.env
```

> 目录约定：本仓库脚本默认从 `~/.config/agent-bridge/credentials/feishu.env` 读凭证，
> 工作目录是 `~/agent-bridge/`（日志、数据、卡片都落在这）。想换位置，
> 改 `scripts/start-bridge.sh` 顶部的 `BASE` 和 `CRED` 两个变量即可。

规则：**凭证只进这个文件，绝不写进任何会被 git 跟踪的文件。**

## 3. opencode 配置（V1 权限语法）

```bash
mkdir -p ~/.config/opencode
cp config-examples/opencode.json ~/.config/opencode/opencode.json
```

示例里最重要的三块：

### 模型

```jsonc
"model": "my-llm/model-id-from-provider"   // 指向下面自定义 provider 的模板
```

⚠️ 以前默认给 `opencode/space-bunny-free`（内置免费网关，零配置起步）。**2026-11 起别再用它起步**：
免费模型普遍用量到限或地区限制，而且失败时**静默无回复**（错误只进 server 日志，飞书端毫无提示）。
示例配置已用 `disabled_providers: ["opencode"]` 把整条免费网关下架，想试自行删掉。

换成自己的 provider（任何 OpenAI 兼容服务都行）：

```jsonc
"provider": {
  "my-llm": {
    "npm": "@ai-sdk/openai-compatible",
    "options": {
      "baseURL": "https://api.example.com/v1",
      "apiKey": "{env:MY_LLM_API_KEY}"    // 从环境变量注入，密钥不落盘
    },
    "models": { "模型ID": { "name": "显示名" } }
  }
},
"model": "my-llm/模型ID"
```

或者 `opencode auth login` 交互式登录官方支持的 provider（凭证进 auth.json，同样不进 git）。

改完模型配置后**必须重启 server**（它只在启动时读配置）。
顺序：先停桥接器 → 再停 server → 再启动（反过来会读到旧配置）。

### 权限（⚠️ V1 语法，别抄官网 V2）

本教程针对的 opencode 1.19.0 是 **V1 权限 schema**，`permission` 是对象、工具名做 key；
官网最新的 V2 数组语法（`permissions: [{action, resource, effect}]`）写进去
**server 直接起不来**：

```
Error: Configuration is invalid at ~/.config/opencode/opencode.json
↳ V2 permissions are not supported by OpenCode V1.
```

```jsonc
"permission": {
  "read": "allow", "edit": "ask", "bash": "ask",
  "glob": "allow", "grep": "allow", "list": "allow",
  "task": "allow", "todowrite": "allow", "question": "allow",
  "webfetch": "allow", "websearch": "allow", "skill": "allow"
}
```

- 取值只有 `allow / deny / ask`
- `ask` = 每次在飞书里弹审批按钮（Once / Always / Reject，**必须点按钮，打字"同意"无效**）
- 完全不写 `permission` 段 = 全放行、不弹审批（方便但危险，自行权衡）

**安全建议**：私人手机 + 只有自己能跟 bot 聊 → `bash: "allow"` 体验最顺；
群聊使用或 bot 对外 → 保持 `bash: "ask"`。

## 4. 桥接器配置（可选）

桥接器支持环境变量直跑（`FEISHU_APP_ID/SECRET` + `OPENCODE_SERVER_URL`），
也支持 `opencode-lark.jsonc`（放在**启动时的工作目录**下）。
若该文件存在，schema **严格要求 `feishu` 块**，只写 `defaultAgent` 会启动失败
`ZodError path:["feishu"] Required`：

```bash
cp config-examples/opencode-lark.jsonc ~/agent-bridge/opencode-lark.jsonc
```

```jsonc
{
  "feishu": {
    "appId": "${FEISHU_APP_ID}",        // 支持环境变量占位符
    "appSecret": "${FEISHU_APP_SECRET}",
    "webhookPort": 3001
  },
  "defaultAgent": "lark",
  "dataDir": "./data",
  "progress": { "debounceMs": 500, "maxDebounceMs": 3000 }
}
```

## 5. 启动！

```bash
cd ~/agent-bridge
bash /path/to/termux-agent/scripts/start-bridge.sh
```

脚本会（全部幂等，可反复跑）：

1. 清理 `LD_PRELOAD`、补 `TMPDIR`（musl 二进制 + bun 的两个环境坑）
2. server 没起 → `setsid nohup opencode serve --port 4096 --hostname 127.0.0.1` 拉起，
   并用"进程 + HTTP 双重探活"等它就绪（只看进程会误判：配置错时进程秒退）
3. 桥接器没起 → source 凭证后拉起 `bun .../src/index.ts`
4. 关键环境变量（都写在脚本里，含注释）：

| 变量 | 为什么必须 |
|---|---|
| `OPENCODE_SERVER_URL=http://127.0.0.1:4096` | 桥接器默认 `localhost`，在本机会解析到 `[::1]`，而 server 只听 IPv4 → ECONNREFUSED。**绝不用 localhost** |
| `OPENCODE_CWD=$HOME` | agent 的工作目录。默认只认 attachments 目录，设成 $HOME 才能访问手机文件 |
| `LARK_EXTRA_UPLOAD_DIRS=/storage/emulated/0` | 回传文件白名单（需 05 的 upload-dirs 补丁） |
| `LARK_SKILL_DISTILL=0/1` | 预留开关：自动技能沉淀属本项目的进阶玩法，未打对应补丁时无效 |

日志：`~/agent-bridge/lark.log`（桥接器）、`~/agent-bridge/oc-serve.log`（server）。

## 6. ⚠️ 现在，回到飞书后台保存"长连接"

桥接器起来的瞬间，它就和飞书建立了 WebSocket 长连接。
**这时**去 [02 第 3/4 节](02-feishu-app.md) 把"事件订阅"和"回调订阅"两处的
「使用长连接接收事件」**保存**掉（第一次配都过不了校验，现在能过了）。
记得**发布新版本**。

## 7. 验收清单

日志确认：

```bash
tail -30 ~/agent-bridge/lark.log
# 应能看到：
#   WS / 长连接 established / connected 之类字样
#   Opencode server ready 或绑定会话的信息
```

确认只有一个桥接器实例（不多不少）：

```bash
for p in /proc/[0-9]*; do
  c=$(tr '\0' ' ' < $p/cmdline 2>/dev/null) || continue
  case "$c" in *opencode-lark/src/index.ts*) echo "bridge: ${p#/proc/}";; esac
done
```

飞书实测：

1. 私聊 bot 发一句"你好" → AI 回复（第一次可能弹权限审批，点 Always）
2. 发"列出你工作目录下的文件" → 能回列表（agent 能碰到 $HOME）
3. 发"写一个 hello.txt 到 ~/agent-bridge/attachments" → 收到后问"文件在哪"
   → **回复里出现绝对路径会被桥接器自动上传成文件消息**（扩展名白名单内、≤20MB）
4. 发一条需要跑命令的（如"看看 whoami"）→ 弹审批卡片 → 点按钮不报 200340 = 回调订阅配对了

## 8. 给 agent 写一份"家规"（AGENTS.md）

opencode 的 agent 每个会话自动读 cwd 下的 `AGENTS.md`。往 `$HOME/AGENTS.md`
写清楚资料地图和行为约定，能少 90% 的"它说找不到文件"：

```markdown
## 手机资料在哪
| 文档/PDF | /storage/emulated/0/Documents/ |
| 下载     | /storage/emulated/0/Download/   |
| 照片     | /storage/emulated/0/DCIM/、Pictures/ |
| 视频     | /storage/emulated/0/Movies/      |

## 发文件回飞书
成品一律写进 ~/agent-bridge/attachments/，并在回复里写出完整绝对路径
（路径别包在代码块里，否则上传扫描器认不出）。

## 行为
- 找不到就说不确定，不要回答"我无法访问任何文件"。
- 中文回复，结论先行。
```

## 9. 本步常见死法速查

| 症状 | 原因 | 修法 |
|---|---|---|
| 桥接器秒退，日志 ZodError `path:["feishu"] Required` | jsonc 缺 `feishu` 块 | 见第 4 节 |
| 日志 `ECONNREFUSED ::1:4096` | `localhost` 解析成 IPv6 | `OPENCODE_SERVER_URL=http://127.0.0.1:4096` |
| bot 不回，lark.log 无 "Gateway received message" | 事件订阅没保存/没发布版本 | 02 第 3、6 节 |
| 点按钮 200340 | 回调订阅漏配 | 02 第 4 节 |
| 卡片报"处理请求时出错了" | server 挂了/配置错秒退 | `curl 127.0.0.1:4096/config` + oc-serve.log |
| agent 说无法访问文件 | `OPENCODE_CWD` 没设/资料在 cwd 之外 | 第 5 节 + 第 8 节 |
| 发文件回不来 | 路径包在代码块里 / 目录不在白名单 / 扩展名不在白名单 | 第 8 节 + [05-patches](05-patches.md) |
| 一条消息 bot 回了两遍 | 飞书长连接重投 + 去重窗口太短 | [05-patches](05-patches.md) 的 dedup 补丁 |

跑通了？下一步 → [04-autostart.md](04-autostart.md) 让它 7×24 活着。
