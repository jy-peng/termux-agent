#!/data/data/com.termux/files/usr/bin/bash
# ============================================================================
# boot-start-all.sh —— 放进 ~/.termux/boot/ 的开机自启脚本（幂等，可手动重跑）
#
# 需要 Termux:Boot 应用（与 Termux 同来源安装，且手动打开过一次）。
# 安装：
#   cp boot-start-all.sh ~/.termux/boot/start-all.sh && chmod +x ~/.termux/boot/start-all.sh
# 记得改下面 REPO / BASE 两个路径。
# ============================================================================
set -u

REPO="$HOME/termux-feishu-agent"        # ← 本仓库位置
BASE="$HOME/agent-bridge"               # ← 桥接器工作目录

PREFIX=/data/data/com.termux/files/usr
LOG="$BASE/start-all.log"
mkdir -p "$BASE" "$(dirname "$LOG")"

# musl 二进制怕 LD_PRELOAD；boot 干净环境里 TMPDIR 缺失会让 bun 撞只读的 /tmp
unset LD_PRELOAD
export TMPDIR="$PREFIX/tmp"
mkdir -p "$TMPDIR"
export PATH="$PREFIX/bin:$HOME/.opencode:$PATH"
export TERM="${TERM:-xterm-256color}"

log() { printf '%s %s\n' "$(date '+%F %T')" "$*" >> "$LOG"; }

proc_alive() {
  local pat="$1" p c
  for p in /proc/[0-9]*; do
    [ -r "$p/cmdline" ] || continue
    c=$(tr '\0' ' ' < "$p/cmdline" 2>/dev/null) || continue
    case "$c" in $pat) return 0 ;; esac
  done
  return 1
}

log "=== boot start-all 开始 ==="

# wake lock：防 CPU 深睡（灭屏也能收消息）。代价：一晚多耗 10-20% 电，不需要就注释掉
termux-wake-lock >/dev/null 2>&1 && log "wake lock 已持有" || log "wake lock 获取失败（装 termux-api + Termux:API 应用）"

# 等网络：开机瞬间 WiFi 常还没连上（实测可达 20~40s），白拉一次桥接器白白失败
net_ok=0
for _ in $(seq 1 30); do
  if ping -c 1 -W 1 223.5.5.5 >/dev/null 2>&1; then net_ok=1; break; fi   # 探测地址可按地区改
  sleep 2
done
[ "$net_ok" -eq 1 ] && log "网络就绪" || log "警告: 60s 内没等到网络，仍继续启动"

# 1) 飞书链路（server + 桥接器幂等拉起，逻辑都在 start-bridge.sh）
bash "$REPO/scripts/start-bridge.sh" >> "$LOG" 2>&1

# 2) 常驻看门狗（幂等：已在跑时它自己会因 flock 退出）
setsid nohup bash "$REPO/scripts/watchdog-loop.sh" \
  < /dev/null >> "$BASE/watchdog-loop.log" 2>&1 &
log "看门狗已拉起"

# 3) sshd（可选：留个远程 SSH 通道方便修手机；不需要就删掉这段）
for PORT in 8022; do
  if proc_alive "*sshd -p $PORT*"; then continue; fi
  "$PREFIX/bin/sshd" -p "$PORT" >> "$LOG" 2>&1 && log "sshd :$PORT 已启动" || log "sshd :$PORT 启动失败"
done

# 4) 一行结论
{
  printf '%s ' "$(date '+%T')"
  proc_alive "*opencode*serve*4096*"       && printf 'server:UP '   || printf 'server:DOWN '
  proc_alive "*opencode-lark/src/index.ts*" && printf 'bridge:UP '   || printf 'bridge:DOWN '
  proc_alive "*watchdog-loop.sh*"           && printf 'watchdog:UP'  || printf 'watchdog:DOWN'
  printf '\n'
} >> "$LOG"
log "=== boot start-all 结束 ==="
