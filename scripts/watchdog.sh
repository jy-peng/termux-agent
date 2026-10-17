#!/data/data/com.termux/files/usr/bin/bash
# ============================================================================
# watchdog.sh —— 一次性体检：缺什么拉什么（由 watchdog-loop.sh 每 30s 调一次）
#
# 设计要点（实测坑）：
# · 判活 = /proc 扫真实进程 + HTTP 探测（只看进程会被秒退骗过，只看 HTTP 会被假应答骗过）
# · "进程在但端口不通"= 僵尸 → kill 重建；每目标 120s 冷却防抖动
# · 所有拉起走 setsid 脱离终端进程组
# ============================================================================
set -u

BASE="${AGENT_BRIDGE_BASE:-$HOME/agent-bridge}"
REPO="$(dirname "$(readlink -f "$0")")"
PORT="${AGENT_BRIDGE_PORT:-4096}"
COOLDOWN=120
LOG="$BASE/watchdog.log"
mkdir -p "$BASE"

log() { printf '%s %s\n' "$(date '+%F %T')" "$*" >> "$LOG"; }
trim_log() {  # 日志超过 500 行砍到 200
  [ -f "$LOG" ] || return 0
  [ "$(wc -l < "$LOG")" -gt 500 ] && tail -n 200 "$LOG" > "$LOG.tmp" && mv "$LOG.tmp" "$LOG"
}

proc_alive() {
  local pat="$1" p c
  for p in /proc/[0-9]*; do
    [ "$p" = "/proc/$$" ] && continue
    [ -r "$p/cmdline" ] || continue
    c=$(tr '\0' ' ' < "$p/cmdline" 2>/dev/null) || continue
    case "$c" in *bash*|*sh*) continue ;; esac
    case "$c" in $pat) return 0 ;; esac
  done
  return 1
}

proc_pids() {
  local pat="$1" p c
  for p in /proc/[0-9]*; do
    [ "$p" = "/proc/$$" ] && continue
    [ -r "$p/cmdline" ] || continue
    c=$(tr '\0' ' ' < "$p/cmdline" 2>/dev/null) || continue
    case "$c" in *bash*|*sh*) continue ;; esac
    case "$c" in $pat) echo "${p#/proc/}" ;; esac
  done
}

# 冷却：同一目标 120s 内只处理一次（防反复杀建抖动）
in_cooldown() {
  local name="$1" now last f="$BASE/.wd_cool_$name"
  now=$(date +%s)
  last=$(cat "$f" 2>/dev/null || echo 0)
  [ $((now - last)) -lt "$COOLDOWN" ] && return 0
  echo "$now" > "$f"
  return 1
}

# 心跳（供外部判断看门狗自己死没死）
date +%s > "$BASE/.wd_heartbeat"

# ── 网络预检：断网时不杀任何进程（杀了也连不上，白折腾还抖动）───────────
if ! ping -c 1 -W 2 223.5.5.5 >/dev/null 2>&1; then
  log "断网，本轮跳过（不杀不建）"
  trim_log; exit 0
fi

# ── 1) opencode server：僵尸检测（进程在但端口不通 → 冷却后 kill 重建）────
if proc_alive "*opencode*serve*$PORT*"; then
  if ! curl -s -m 3 -o /dev/null "http://127.0.0.1:$PORT/config"; then
    if in_cooldown server; then
      log "server 端口无应答（冷却中，不处理）"
    else
      log "server 僵死（进程在，: $PORT 不通）→ kill 重建"
      for pid in $(proc_pids "*opencode*serve*$PORT*"); do kill "$pid" 2>/dev/null; done
      sleep 2
    fi
  fi
fi

# ── 2) 桥接器 + server：缺谁补谁（start-bridge.sh 幂等，顺便全补）─────────
if ! proc_alive "*opencode-lark/src/index.ts*" || ! proc_alive "*opencode*serve*$PORT*"; then
  if in_cooldown bridge; then
    log "组件缺失（冷却中，不处理）"
  else
    log "组件缺失 → 拉起"
    bash "$REPO/start-bridge.sh" >> "$LOG" 2>&1
  fi
fi

trim_log
exit 0
