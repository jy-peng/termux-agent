# 06 · 故障排查手册

按症状查。通用三件套先跑一遍再往下看：

```bash
bash scripts/doctor.sh                 # 各组件死活
tail -30 ~/agent-bridge/lark.log       # 桥接器日志
tail -30 ~/agent-bridge/oc-serve.log   # server 日志
```

## 「机器人不回」

按顺序查（上一项过了才查下一项）：

| # | 查什么 | 命令 | 过了是什么样 |
|---|---|---|---|
| 1 | 飞书服务端收到消息没 | 02 文档第 8 节 API 读历史 | 你的消息在列表里 |
| 2 | server 活着没 | `curl -sm3 127.0.0.1:4096/config` | 200 + JSON |
| 3 | server 进程真的在（防假应答） | `/proc` 扫描（doctor.sh 已含） | 有 PID |
| 4 | 桥接器进程在 | `/proc` 扫描 `opencode-lark/src/index.ts` | 恰好 1 个 PID |
| 5 | WS 连上了没 | `grep -i "ws\|connect" ~/agent-bridge/lark.log` | 有 established/重连成功 |
| 6 | 消息进桥接器没 | `grep "Gateway received" ~/agent-bridge/lark.log` | 能看到你的消息 id（om_ 开头） |
| 7 | 权限/版本没发布 | 飞书后台检查权限已开通 + 已发布新版 | — |

**1 过 2-7 不过** → 手机侧问题；**1 都不过** → 飞书客户端/网络问题，别白查手机。

## 症状 → 原因 → 修法 速查表

| 症状 | 原因 | 修法 |
|---|---|---|
| `Bad system call` | seccomp 挡 syscall（未打补丁） | [01](01-install-termux.md#4-打-seccomp-补丁必做) |
| bash 工具永远 running，整个 server 拖死（`/config` 000） | seccomp 补丁不全（spawn 路径） | 重跑三层补丁，确认 loader 跳板打上 |
| `Error relocating libtagfix.so` | LD_PRELOAD 毒死 musl 进程 | `unset LD_PRELOAD` |
| server 起来又秒退：`EROFS mkdir '/tmp'` | 干净环境没 TMPDIR | `export TMPDIR=$PREFIX/tmp` |
| server 秒退：`V2 permissions are not supported` | opencode.json 用了官网 V2 权限语法 | 改 V1（[03](03-bridge.md#权限⚠️-v1-语法别抄官网-v2)） |
| 桥接器秒退：`ZodError path:["feishu"] Required` | jsonc 存在但缺 feishu 块 | 补全 feishu 块（[03](03-bridge.md#4-桥接器配置可选)） |
| 日志 `ECONNREFUSED ::1:4096` | localhost 解析成 IPv6，server 只听 IPv4 | `OPENCODE_SERVER_URL=http://127.0.0.1:4096` |
| 保存长连接报「应用未建立长连接」 | 保存时桥接器还没跑（飞书实时检查活跃 WS） | 先跑桥接器再保存（[02](02-feishu-app.md) 第 5 节） |
| 点卡片按钮报 **200340** | 回调订阅漏配 `card.action.trigger` | [02](02-feishu-app.md) 第 4 节 + 发新版本 |
| 权限审批卡片从不弹 | 配置里没有 `ask` 规则；或回调订阅漏配 | 前者查 opencode.json，后者同上 |
| 打字"同意"没反应，按钮可以 | 审批只认按钮（once/always/reject），不认文字 | 设计如此 |
| 发 `/model` 没反应，AI 当聊天回嘴 | 命令分发没匹配上（前导空白）或命令不存在 | 打 [trim 补丁](05-patches.md#补丁-2斜杠命令前导空白强烈建议-) |
| 一条消息回了两三遍 | 飞书长连接重投 + 60s 去重窗口太短 | 打 [dedup 补丁](05-patches.md#补丁-1消息去重窗口强烈建议-) |
| 发消息**彻底没反应**，日志里有 `Free usage limit reached` / `not available in your country` | 模型（尤其 opencode 内置免费网关）用量到限/地区限制，错误只进 server 日志 | 换可用模型；`"disabled_providers": ["opencode"]` 下架免费网关；打 [模型报错提示补丁](05-patches.md) 至少以后能看见报错 |
| `/models` 里显示正常的模型一用就挂 | 探针是单次抽样，限流是动态的；单发 `hi` 挤得过限流窗口 | 以切换前活探针+实际使用为准，别信列表静态标注 |
| 插话后收到两张卡片 | 排队机制，不是 bug（插话≠打断） | 想打断发 `/abort` |
| 文件回不来 | 路径在代码块里 / 不在白名单 / 扩展名不符 / >20MB | [05](05-patches.md#补丁-3回传文件目录白名单) + AGENTS.md 写明"裸路径" |
| agent 说"无法访问任何文件" | OPENCODE_CWD 没设，或资料不在 cwd 里 | 设 `OPENCODE_CWD=$HOME` + 写 AGENTS.md 资料地图 |
| AI 说切了模型但没切 | 「未知命令」会落到聊天路径，模型口头承诺≠执行 | grep 命令表确认命令真的存在（上游无 /model，需自己加） |
| 请求卡 90s+ 才回 | SSE 假死/模型慢 | 分层定位：裸 curl 直发 server 计时 vs 经桥接器 |
| 凌晨机器人集体失联，早上又活 | 厂商省电冻结 Termux（cgroup freezer） | [04](04-autostart.md#4-厂商省电冻结)，靠看门狗自愈兜底 |
| 升级 npm 后斜杠命令/白名单失效 | 补丁被冲掉 | [05](05-patches.md#重放清单npm-升级后) 重放 |

## 两个通用排查心法（值回票价）

### 1. HTTP 200 ≠ 成功

opencode server 对**不认识的路径一律返回前端 HTML 页 + HTTP 200**。
只看状态码判断成败 100% 误判（比如 `DELETE /session/`（URL 为空）也回 200，
实际什么都没删）。**必须回读确认**：操作完再 GET 一遍，grep 你预期的字段。

### 2. 分清"能力缺失"和"环境故障"

工具层大面积卡死时（bash 一直 running、子进程一个都没有），先怀疑
**环境问题**（seccomp/补丁丢失/权限配置），别急着下"这个 agent 不行"的结论。
验证"模型是否真的执行了工具"：查会话历史里 tool part 的 `state.status`，
别只看最终回复文本（流式返回里工具 part 常在中间消息里，模型也可能在正文里
**口头伪造**工具调用——特征是 parts 里只有 text 没有 tool）。

## 终极重置

全部乱了想重来（不删数据）：

```bash
bash scripts/restart-bridge.sh   # kill 旧实例后按序拉起：
                                        # kill 旧 server/bridge → 按序拉起 → 双重探活
```

想彻底清空会话历史：停掉进程后删 `~/agent-bridge/data/`（会话映射与去重库都在这，
删了等于失忆重来，凭证不受影响）。
