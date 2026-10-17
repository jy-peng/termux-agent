#!/data/data/com.termux/files/usr/bin/bash
# restart-bridge.sh —— 干净重启整条链路（先杀后启，然后交给 start-bridge.sh 的幂等逻辑）
# 用途：改了 opencode.json / 打了补丁 / 链路疑似僵死。
# 顺序：先停桥接器 → 再停 server → 再按 start-bridge.sh 顺序拉起
#      （反过来会读到旧配置：opencode 只在启动时读配置）。
set -u
BASE="${AGENT_BRIDGE_BASE:-$HOME/agent-bridge}"
mkdir -p "$BASE"; cd "$BASE" || exit 1
log() { printf '%s %s\n' "$(date '+%F %T')" "$*"; }

kill_pat() {  # kill_pat <pattern>
  local p c pid
  for p in /proc/[0-9]*; do
    [ "$p" = "/proc/$$" ] && continue
    [ -r "$p/cmdline" ] || continue
    c=$(tr '\0' ' ' < "$p/cmdline" 2>/dev/null) || continue
    case "$c" in *bash*|*sh*) continue ;; esac
    case "$c" in $pat)
      pid="${p#/proc/}"; log "kill $pid"; kill "$pid" 2>/dev/null;; esac
  done
}

kill_pat "*opencode-lark/src/index.ts*"
sleep 2
kill_pat "*opencode*serve*4096*"
sleep 3

exec bash "$(dirname "$(readlink -f "$0")")/start-bridge.sh" "$@"
