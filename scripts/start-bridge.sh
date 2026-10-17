#!/data/data/com.termux/files/usr/bin/bash
# ============================================================================
# start-bridge.sh —— 幂等启动整条链路（opencode server + 飞书桥接器）
#
# 架构: 飞书长连接(WS) → opencode-lark(bridge) → opencode server(:4096) → 模型
#
# 可反复执行：组件活着就跳过，死了才拉起。看门狗每轮也调它。
# 自定义路径：改下面 BASE / CRED，或用环境变量覆盖。
# ============================================================================
set -u

BASE="${AGENT_BRIDGE_BASE:-$HOME/agent-bridge}"          # 工作目录：日志/数据/卡片
CRED="${AGENT_BRIDGE_CRED:-$HOME/.config/agent-bridge/credentials/feishu.env}"
LARK_SRC="${OPENCODE_LARK_SRC:-$PREFIX/lib/node_modules/opencode-lark/src/index.ts}"
PORT="${AGENT_BRIDGE_PORT:-4096}"

mkdir -p "$BASE"
cd "$BASE" || exit 1

log() { printf '%s %s\n' "$(date '+%F %T')" "$*"; }

# ── 环境坑（顺序勿动）────────────────────────────────────────────────────
# 1) Termux 的 LD_PRELOAD 是 bionic 库，会毒死 musl 链接的 opencode
unset LD_PRELOAD
# 2) 干净环境（boot/无终端）里 TMPDIR 缺失，bun 会去写 /tmp → EROFS 秒退
export TMPDIR="${TMPDIR:-${PREFIX:-/data/data/com.termux/files/usr}/tmp}"
mkdir -p "$TMPDIR"

# ── 判活：手扫 /proc（不用 pgrep -f，它几乎必然匹配到扫描脚本自己）───────
proc_alive() {  # proc_alive <pattern>
  local pat="$1" p c
  for p in /proc/[0-9]*; do
    [ "$p" = "/proc/$$" ] && continue
    [ -r "$p/cmdline" ] || continue          # 进程可能刚好退出
    c=$(tr '\0' ' ' < "$p/cmdline" 2>/dev/null) || continue
    case "$c" in *bash*|*sh*) continue ;; esac   # 防其他 shell 扫描进程自匹配
    case "$c" in $pat) return 0 ;; esac
  done
  return 1
}

proc_pids() {   # proc_pids <pattern>  → 打印 PID 列表
  local pat="$1" p c
  for p in /proc/[0-9]*; do
    [ "$p" = "/proc/$$" ] && continue
    [ -r "$p/cmdline" ] || continue
    c=$(tr '\0' ' ' < "$p/cmdline" 2>/dev/null) || continue
    case "$c" in *bash*|*sh*) continue ;; esac
    case "$c" in $pat) echo "${p#/proc/}" ;; esac
  done
}

# server 健康 = 进程在 **且** 端口真应答。
# 只看进程不够：配置写错时 opencode 先起来再秒退，"进程存在"只维持零点几秒。
server_ready() {
  proc_alive "*opencode*serve*$PORT*" || return 1
  curl -s -m 3 -o /dev/null "http://127.0.0.1:$PORT/config"
}

bridge_alive() { proc_alive "*opencode-lark/src/index.ts*"; }

# ── 1) opencode server ───────────────────────────────────────────────────
if ! server_ready; then
  log "opencode server 未运行，正在拉起..."
  # 僵尸清理：进程在但 HTTP 不通 → 杀掉重来
  for pid in $(proc_pids "*opencode*serve*$PORT*"); do
    log "  杀僵尸 server pid=$pid"
    kill "$pid" 2>/dev/null
  done
  # 默认直连；要下 GitHub 的东西时 USE_PROXY=1 bash start-bridge.sh
  if [ "${USE_PROXY:-0}" = "1" ]; then
    export https_proxy="${https_proxy:-http://127.0.0.1:7890}" \
           http_proxy="${http_proxy:-http://127.0.0.1:7890}"
    log "走代理启动"
  else
    unset https_proxy http_proxy HTTPS_PROXY HTTP_PROXY ALL_PROXY all_proxy
    log "直连启动"
  fi
  # setsid：脱离终端进程组，防止关闭终端的 SIGTERM 连带杀掉 server
  setsid nohup opencode serve --port "$PORT" --hostname 127.0.0.1 \
    >> "$BASE/oc-serve.log" 2>&1 < /dev/null &
  for _ in $(seq 1 30); do
    sleep 2
    server_ready && break
  done
  if server_ready; then
    log "server 已就绪 (: $PORT)"
  else
    log "警告: server 启动失败，见 $BASE/oc-serve.log（十有八九是 opencode.json 写错，进程秒退）"
  fi
fi

# ── 2) 飞书桥接器 ────────────────────────────────────────────────────────
if bridge_alive; then
  log "桥接器已在运行，跳过"
  exit 0
fi

[ -f "$LARK_SRC" ] || { log "错误: 找不到 $LARK_SRC —— 先 npm i -g opencode-lark"; exit 1; }

log "启动桥接器..."
[ -f "$CRED" ] && { set -a; . "$CRED"; set +a; }   # FEISHU_APP_ID / FEISHU_APP_SECRET
[ -n "${FEISHU_APP_ID:-}" ] || { log "错误: 缺 FEISHU_APP_ID（检查 $CRED）"; exit 1; }

# ⚠️ 绝不用 localhost：server 只听 IPv4，本机 localhost 常解析到 ::1 → 拒连
export OPENCODE_SERVER_URL="http://127.0.0.1:$PORT"
# agent 工作目录：设成 $HOME 才能访问手机存储（默认只认附件目录）
export OPENCODE_CWD="${OPENCODE_CWD:-$HOME}"
# 回传文件白名单（需 apply-upload-dirs.py 补丁；冒号分隔）
export LARK_EXTRA_UPLOAD_DIRS="${LARK_EXTRA_UPLOAD_DIRS:-/storage/emulated/0}"
# 自动技能沉淀开关（需对应补丁；没打也不影响）
export LARK_SKILL_DISTILL="${LARK_SKILL_DISTILL:-1}"

setsid nohup bun "$LARK_SRC" >> "$BASE/lark.log" 2>&1 < /dev/null &
sleep 6
bridge_alive && log "桥接器已启动" || log "警告: 桥接器启动失败，见 $BASE/lark.log"
