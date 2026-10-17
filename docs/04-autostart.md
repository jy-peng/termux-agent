# 04 · 开机自启、看门狗与 7×24 存活

目标：手机重启、进程崩溃、断网恢复之后，链路**自动**回到工作状态，不需要人守。

现实很骨感：Android 会杀后台、省电机制会冻结 app、WiFi 会断。
这一步的本质是搭一条"自愈链"：**开机自启 → 常驻看门狗 → 幂等启动脚本**。

## 1. 整体结构

```
Termux:Boot（开机触发，只跑一次）
   └─ boot-start-all.sh
        ├─ termux-wake-lock          # 防 CPU 深睡（可选，费电）
        ├─ 等网络就绪（最多 60s）      # 开机瞬间 WiFi 常还没连上
        ├─ start-bridge.sh           # 幂等：server + 桥接器，缺啥补啥
        ├─ watchdog-loop.sh          # 常驻看门狗（flock 单例）
        └─ sshd                      # 可选：留个 SSH 后门方便远程修
```

## 2. 安装自启

1. 装 **Termux:Boot** 应用（与 Termux **同一来源**：都 F-Droid 或都 GitHub，
   签名不一致互相看不见），并至少手动打开一次
2. 放脚本：

```bash
mkdir -p ~/.termux/boot
cp scripts/boot-start-all.sh ~/.termux/boot/start-all.sh
chmod +x ~/.termux/boot/start-all.sh
```

3. 改脚本里的两个路径：`REPO`（本仓库位置）和 `BASE`（桥接器工作目录）
4. 验证：不用真重启，直接跑一遍即可（脚本幂等）：

```bash
bash ~/.termux/boot/start-all.sh && tail -20 ~/agent-bridge/start-all.log
```

> Termux:Boot 的脚本要求：shebang 用绝对路径（`#!/data/data/com.termux/files/usr/bin/bash`）、
> 后台任务用 `setsid nohup ... < /dev/null &` 脱离会话——本仓库脚本已按此写好。

## 3. 看门狗

### 设计要点（都是踩坑换来的）

- **判活不能只看进程**：配置错时进程"存在"零点几秒就秒退；端口也可能有假应答。
  脚本用「扫 `/proc/*/cmdline` 找真实进程 + HTTP 探测」双确认。
- **判活不能只用 pgrep -f**：在 Termux 里它几乎必然匹配到扫描脚本自己，
  把"没在跑"误判成"在跑"。一律手扫 `/proc`。
- **"进程在但端口不通" = 僵尸**，要 kill 重建，且每目标 120s 冷却防抖动。
- **单例锁用 `exec {LOCKFD}>`**：`exec 9>` 的 fd 没有 close-on-exec，会被所有子进程继承——
  看门狗被杀后锁被"孙进程"攥着，永远起不来（表现为"两个看门狗同时跑"或"再也叫不醒"）。
  且**每个启动点都要显式 `{LOCKFD}>&-`**。本仓库脚本已按正确姿势写好。
- 所有拉起动作走 `setsid`，脱离终端进程组——否则你关掉 Termux 窗口的 SIGTERM
  会把 server/桥接器连带带走。

### 跑起来

```bash
setsid nohup bash scripts/watchdog-loop.sh < /dev/null >> ~/agent-bridge/watchdog-loop.log 2>&1 &
```

（boot 脚本里已包含这步。）看状态：

```bash
tail -5 ~/agent-bridge/watchdog.log     # 每轮体检结果/拉起动作
cat ~/agent-bridge/.wd_heartbeat        # 看门狗还活着的心跳时间戳
```

手动测试自愈：`pkill -f "opencode-lark/src/index.ts"` 杀掉桥接器（注意别把终端杀了，
用精确签名），30 秒内看门狗应把它拉起来，lark.log 出现新的连接日志。

## 4. 厂商省电冻结

部分国产 ROM（如 EMUI 的 PowerGenie）会在夜里用 **cgroup freezer 冻结整个 Termux**，
电池优化白名单和 wake lock 都挡不住。冻结本身不可怕（解冻后看门狗自愈链会接上），
需要确认的是**冻结结束后连接能自动恢复**（lark.log 里出现 WS 重连记录）。

缓解手段（按效果排序）：

1. 系统设置里把 Termux 加入电池优化白名单 / 锁定后台（能减少但不根除）
2. Termux 通知栏常驻（`termux-wake-lock`）
3. 接受冻结，靠自愈链兜底（推荐，实践上最省心）

排障时的"冻结取证"：看门狗每轮记录"上轮距今间隔"，异常大的间隔就是冻结时长：

```bash
grep -E "resume|gap" ~/agent-bridge/watchdog.log | tail
```

## 5. 日常观察口

```bash
# 一屏看全部组件死活
bash scripts/doctor.sh

# 实时看桥接器在干嘛
tail -f ~/agent-bridge/lark.log

# 本地直接探 server
curl -s -m3 http://127.0.0.1:4096/config -o /dev/null -w '%{http_code}\n'
```

## 6. 耗电与发热

- 全链路空闲时 CPU 占用很低（个位数百分比）；如果发现异常空转，先查有没有
  重复实例（doctor.sh 会报），再查有没有僵尸 chromium/浏览器进程残留。
- `termux-wake-lock` 代价：灭屏也保持 CPU 可用，一晚大约多耗 10-20% 电。
  不需要秒回的话，可以不开，靠"来消息时系统唤醒 Termux"+看门狗兜底。
