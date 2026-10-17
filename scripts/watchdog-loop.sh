#!/data/data/com.termux/files/usr/bin/bash
# watchdog-loop.sh —— 常驻看门狗：每 30 秒跑一次 watchdog.sh（一次性体检）
#
# 单例锁（⚠️ bash flock 两个致命坑，都躲开）：
#   1) 用 exec {LOCKFD}> 而不是 exec 9> —— 固定 fd 没有 close-on-exec，
#      会被 sleep/子进程全部继承，看门狗被杀后锁被"孙进程"攥着再也起不来；
#   2) 绝不 rm 锁文件 —— rm 换 inode，新旧实例锁在不同 inode 上，互斥失效。
#   每个后台启动点显式 {LOCKFD}>&- 关掉继承。
set -u

BASE="${AGENT_BRIDGE_BASE:-$HOME/agent-bridge}"
REPO="$(dirname "$(readlink -f "$0")")"
LOCK="$BASE/.wd_loop.lock"
INTERVAL="${WD_INTERVAL:-30}"
LOG="$BASE/watchdog-loop.log"
mkdir -p "$BASE"

exec {LOCKFD}>"$LOCK"
if ! flock -n "$LOCKFD"; then
  printf '%s 看门狗已在运行，退出\n' "$(date '+%F %T')" >&2
  exit 0
fi

log() { printf '%s %s\n' "$(date '+%F %T')" "$*" >> "$LOG"; }
log "看门狗启动 pid=$$ 间隔=${INTERVAL}s"
trap 'log "看门狗退出 pid=$$"; exit 0' EXIT INT TERM

while :; do
  bash "$REPO/watchdog.sh" {LOCKFD}>&- >> "$LOG" 2>&1
  sleep "$INTERVAL" {LOCKFD}>&-
done
