# 05 · 可选补丁（强烈建议前两个）

`opencode-lark` 是上游 npm 包，以下补丁是实测踩坑后加的本地增强。
**npm 升级会冲掉所有补丁**——所以每个补丁都有幂等的重放脚本，
升级后依次重跑一遍 `scripts/patch/*.py` 即可（或自己写个 repatch 脚本串起来）。

所有脚本自动定位源码（可用环境变量 `OPENCODE_LARK_SRC` 覆盖），
重复执行安全（先检查是否已打过）。

## 补丁 1：消息去重窗口（强烈建议 ⭐）

**症状**：一条飞书消息，AI 收到/回复了两三遍。

**根因**：飞书长连接在未及时 ack / 断线重连后会**重投同一个事件**，实测间隔 2~11 分钟；
而桥接器内置去重窗口只有 60 秒，挡不住。另外流式链路失败后的同步兜底会把
同一份请求再 POST 一次，也造成重复注入。

```bash
python3 scripts/patch/apply-dedup-window.py
bash scripts/restart-bridge.sh   # 或手动重启桥接器
```

改动：去重窗口 60s → 6h（可用 `LARK_DEDUP_TTL_MS` 覆盖）；`event_id` 与
`message_id` 双键去重（重投时 event_id 可能变、message_id 不变）；已成功 POST
的消息绝不再 POST。

**注意区分**：插话时收到**两张卡片不是 bug**——同一会话排队执行，两条回复各一张卡。
去重补丁修的是"同一条消息进多次"。

## 补丁 2：斜杠命令前导空白（强烈建议 ⭐）

**症状**：发 `/model` 没反应，AI 却回了句"收到你的 /model"（把命令当聊天了）。

**根因**：命令分发用 `userText.startsWith("/")` 前缀敏感判断，飞书粘贴/富文本
偶尔带前导 `\n` 或空格就整条漏判，掉进"当普通聊天"的路径。

```bash
python3 scripts/patch/apply-trim-command.py
```

一行改动：`startsWith("/")` → `trim().startsWith("/")`。

## 补丁 3：回传文件目录白名单

**症状**：AI 说"文件写好了"，但文件没被发回飞书，日志一行
`Blocked upload: ... is outside allowed directories`。

**根因**：上传白名单硬编码为附件目录。打了这个补丁后，白名单读环境变量：

```bash
python3 scripts/patch/apply-upload-dirs.py
# 然后在启动脚本里（本仓库 start-bridge.sh 已含）：
export LARK_EXTRA_UPLOAD_DIRS="/storage/emulated/0"   # 冒号分隔多个目录
```

**与代码无关的另一半**：AI 回复文本里的**裸绝对路径**才会触发上传——
路径包在代码块里扫不到。给 agent 的 `AGENTS.md` 里写明
"发文件时回复里写裸绝对路径"。

扩展名白名单（上游定死）：png jpg jpeg gif webp pdf svg doc docx xls xlsx csv
zip tar gz mp3 mp4 wav mov avi txt md json yaml yml html css js ts py；上限 20MB。

## 补丁 4：`/run` 直达命令（⚠️ 安全敏感，默认不打）

给桥接器加一个 `/run [秒数] <命令>` 斜杠命令：在**桥接器进程里**直接 exec，
不经过模型、不弹审批，毫秒级返回 stdout/stderr/退出码。

```bash
python3 scripts/patch/apply-run-command.py   # 自愿承担风险再打
```

**适用场景**：自己的私人手机 + bot 只跟自己聊，"确定性操作不想等模型"。

**必须知道的风险**：**任何能给这个 bot 发消息的人（群成员、私聊者）都能在你手机上
执行任意命令。** 群聊使用 / bot 对外开放时，**不要打这个补丁**。

## 补丁 5：模型调用失败飞书提示（默认打）

背景：模型用量到限/地区限制时，opencode 只在 server 日志记 stream error，飞书端**彻底静默**
（有时返回空流连错误都没有）。这个补丁让 `session.error` 事件进桥接器：本轮无正文时
回一条「⚠️ 本轮模型调用失败：具体原因」。

```bash
python3 scripts/patch/apply-stream-error-notify.py   # 幂等
```

2026-11-29 加：本机踩过免费模型「列表还在、一调就死、死也不吭声」，根因就是它。

## 重放清单（npm 升级后）

```bash
for p in scripts/patch/apply-*.py; do python3 "$p"; done
# seccomp 补丁不在其中——它是给 opencode 二进制打的，升级 opencode 才需要重打：
python3 scripts/patch/apply_seccomp_patches.py ~/.opencode
```

验证补丁是否还在（也可以包进自己的 repatch 脚本）：

```bash
SRC="${OPENCODE_LARK_SRC:-$PREFIX/lib/node_modules/opencode-lark/src}"
grep -q "LARK_DEDUP_TTL_MS"        "$SRC/index.ts"                    && echo ✓ 去重
grep -q 'trim().startsWith("/")'   "$SRC/handler/message-handler.ts"  && echo ✓ trim
grep -q "LARK_EXTRA_UPLOAD_DIRS"   "$SRC/handler/outbound-media.ts"   && echo ✓ 上传白名单
grep -q "handleRun"                "$SRC/handler/command-handler.ts"  && echo ✓ /run
grep -q "stream-error-notify"      "$SRC/streaming/event-processor.ts" && echo ✓ 模型报错提示
```

## 打补丁的通用方法论（想自己加功能时）

1. 桥接器是 ESM + TS，bun 直接跑源码，改 `src/` 下文件重启即生效；
2. 写死锚点的幂等补丁（先 `grep` 再 `replace`，锚点找不到就报错退出——
   宁可失败也别模糊替换）；
3. 改完**构造假对象单测**（不真发飞书），比如假 feishuClient 收到的文本断言；
4. 每个补丁一个重放脚本，进版本库；
5. ⚠️ 排障时先分清"命令没实现"和"命令没被分发"（见 06 排障表）。
