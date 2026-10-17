#!/data/data/com.termux/files/usr/bin/bash
# doctor.sh —— 一键体检：所有组件逐项报 UP/DOWN + 常见配置检查
set -u
BASE="${AGENT_BRIDGE_BASE:-$HOME/agent-bridge}"
CRED="${AGENT_BRIDGE_CRED:-$HOME/.config/agent-bridge/credentials/feishu.env}"
LARK_SRC="${OPENCODE_LARK_SRC:-$PREFIX/lib/node_modules/opencode-lark/src/index.ts}"
PORT="${AGENT_BRIDGE_PORT:-4096}"

ok()   { printf '  \033[32m✔\033[0m %s\n' "$1"; }
bad()  { printf '  \033[31m✘\033[0m %s\n' "$1"; }
info() { printf '  · %s\n' "$1"; }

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

echo "== 1. 基础工具 =="
for cmd in bun node npm curl python3; do
  command -v $cmd >/dev/null 2>&1 && ok "$cmd $($cmd --version 2>&1 | head -1)" || bad "$cmd 未安装"
done

echo "== 2. opencode =="
unset LD_PRELOAD
if command -v opencode >/dev/null 2>&1; then
  ok "opencode $(opencode --version 2>&1 | head -1)"
else
  bad "opencode 不在 PATH（启动壳没装？）"
fi
for f in ~/.opencode/opencode ~/.opencode/ld-musl-aarch64.so.1; do
  [ -f "$f" ] && ok "$f" || bad "缺 $f"
done
# seccomp 补丁痕迹：loader .orig 备份存在 = 打过补丁
[ -f ~/.opencode/ld-musl-aarch64.so.1.orig ] \
  && ok "seccomp 补丁备份存在（打过补丁）" \
  || bad "未见补丁备份 —— 跑 apply_seccomp_patches.py"

echo "== 3. 配置 =="
OCJ="$HOME/.config/opencode/opencode.json"
if [ -f "$OCJ" ]; then
  ok "$OCJ 存在"
  python3 -c "import json;json.load(open('$OCJ'))" 2>/dev/null \
    && ok "JSON 语法合法" || bad "JSON 语法错误"
  grep -q '"permissions"' "$OCJ" 2>/dev/null && \
    bad "检测到 V2 权限语法(permissions 数组)——这个版本 server 起不来，改 V1"
else
  bad "缺 $OCJ"
fi
[ -f "$CRED" ] && ok "凭证文件存在（$CRED）" || bad "缺凭证文件 $CRED"
[ -f "$LARK_SRC" ] && ok "opencode-lark 已安装" || bad "opencode-lark 未安装（npm i -g opencode-lark）"

echo "== 4. 运行状态 =="
proc_alive "*opencode*serve*$PORT*" && ok "server 进程" || bad "server 进程不在"
if curl -s -m 3 -o /dev/null "http://127.0.0.1:$PORT/config"; then
  ok "server HTTP 应答（: $PORT）"
else
  bad "server HTTP 无应答（进程在但端口死=僵尸）"
fi
proc_alive "*opencode-lark/src/index.ts*" && ok "桥接器进程" || bad "桥接器进程不在"

echo "== 5. 模型（server 活着才有）=="
if curl -s -m 3 "http://127.0.0.1:$PORT/config" 2>/dev/null | python3 -c '
import sys,json
try:
  d=json.load(sys.stdin); print("  · 当前默认模型:", d.get("model"))
except Exception: sys.exit(1)
' 2>/dev/null; then :; else info "server 未运行，跳过"; fi

echo "== 6. 日志尾巴 =="
for lf in "$BASE/lark.log" "$BASE/oc-serve.log" "$BASE/watchdog.log"; do
  [ -f "$lf" ] && info "$(basename "$lf"): $(tail -1 "$lf" 2>/dev/null | cut -c1-100)"
done
echo "体检完。细节排查见 docs/06-troubleshooting.md"
