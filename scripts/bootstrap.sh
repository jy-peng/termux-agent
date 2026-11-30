#!/data/data/com.termux/files/usr/bin/bash
# ============================================================================
# bootstrap.sh —— termux-agent 一键装机（给人类，也给 AI agent）
#
# 用法（在手机 Termux 里）:
#   git clone --depth 1 https://github.com/jy-peng/termux-agent ~/termux-agent
#   bash ~/termux-agent/scripts/bootstrap.sh            # 交互式
#   bash ~/termux-agent/scripts/bootstrap.sh --yes      # 非交互（AI agent 用）
#
#   可选: USE_PROXY=1 走代理下载（默认 127.0.0.1:7890，用 PROXY_URL 覆盖）
#         --with-run     额外打 /run 直达命令补丁（⚠️ 安全敏感，默认不打）
#         --no-start     装完不自动启动链路
#
# 幂等：可重复执行，装过的全部跳过。凭证已存在则绝不覆盖。
# ============================================================================
set -u

REPO_DIR="${AGENT_REPO:-$HOME/termux-agent}"
BASE="${AGENT_BRIDGE_BASE:-$HOME/agent-bridge}"
CRED_DIR="${AGENT_BRIDGE_CRED%/*}"
CRED="${AGENT_BRIDGE_CRED:-$HOME/.config/agent-bridge/credentials/feishu.env}"
REPO_URL="https://github.com/jy-peng/termux-agent"
OC_PIN="opencode-termux@1.19.0-347"

YES=0; WITH_RUN=0; NO_START=0
for a in "$@"; do
  case "$a" in
    --yes) YES=1 ;;
    --with-run) WITH_RUN=1 ;;
    --no-start) NO_START=1 ;;
  esac
done

say()  { printf '\n\033[1;36m[%s]\033[0m %s\n' "$(date '+%T')" "$*"; }
ok()   { printf '  \033[32m✔\033[0m %s\n' "$1"; }
warn() { printf '  \033[33m⚠\033[0m %s\n' "$1"; }
die()  { printf '  \033[31m✘ %s\033[0m\n' "$1"; exit 1; }
ask()  { [ "$YES" = 1 ] && return 0; printf '  %s [回车=继续 / Ctrl+C 退出] ' "$1"; read -r _; }

# ── 0) 环境自检 ──────────────────────────────────────────────────────────
say "0/9 环境自检"
[ -n "${TERMUX_VERSION:-}" ] || [ "${PREFIX:-}" = "/data/data/com.termux/files/usr" ] \
  || die "必须在 Termux 里运行（未检测到 Termux 环境）"
export TMPDIR="${TMPDIR:-$PREFIX/tmp}"; mkdir -p "$TMPDIR"
unset LD_PRELOAD
ok "Termux $TERMUX_VERSION，TMPDIR=$TMPDIR"

if [ "${USE_PROXY:-0}" = "1" ]; then
  export https_proxy="${PROXY_URL:-http://127.0.0.1:7890}" \
         http_proxy="${PROXY_URL:-http://127.0.0.1:7890}"
  warn "走代理: $https_proxy"
fi

# ── 1) 系统包 ────────────────────────────────────────────────────────────
say "1/9 安装系统包（bun/node/llvm/git…，首次约几分钟）"
check_bin() { command -v "$1" >/dev/null 2>&1; }
need_pkgs=""
check_bin curl    || need_pkgs="$need_pkgs curl"
check_bin git     || need_pkgs="$need_pkgs git"
check_bin python  || need_pkgs="$need_pkgs python"
check_bin node    || need_pkgs="$need_pkgs nodejs-lts"
check_bin bun     || need_pkgs="$need_pkgs bun"
check_bin llvm-mc || need_pkgs="$need_pkgs llvm"
check_bin sshd    || need_pkgs="$need_pkgs openssh"
if [ -n "$need_pkgs" ]; then
  pkg update -y >/dev/null 2>&1 || true
  pkg install -y $need_pkgs || die "pkg install 失败，手动执行: pkg install -y$need_pkgs"
fi
ok "bun $(bun --version 2>/dev/null) · node $(node --version 2>/dev/null) · llvm $(llvm-mc --version 2>/dev/null | head -1 | grep -o '[0-9.]*$')"

# ── 2) 本仓库 ────────────────────────────────────────────────────────────
say "2/9 获取 termux-agent 仓库"
if [ ! -d "$REPO_DIR" ]; then
  git clone --depth 1 "$REPO_URL" "$REPO_DIR" || die "clone 失败（GitHub 不通就 USE_PROXY=1 重跑本脚本）"
fi
ok "$REPO_DIR"

# ── 3) opencode 二进制 + seccomp 补丁 ────────────────────────────────────
say "3/9 opencode（Android musl 版）+ seccomp 补丁"
if ! command -v opencode >/dev/null 2>&1 && [ ! -x "$HOME/.opencode/opencode" ]; then
  npm i -g "$OC_PIN" || npm i -g opencode-termux \
    || die "opencode-termux 安装失败，看上面的 npm 报错"
fi
[ -x "$HOME/.opencode/opencode" ] || die "~/.opencode/opencode 不存在，npm 包没装到预期位置"
if [ ! -f "$HOME/.opencode/ld-musl-aarch64.so.1.orig" ]; then
  command -v llvm-mc >/dev/null 2>&1 || pkg install -y llvm
  python3 "$REPO_DIR/scripts/patch/apply_seccomp_patches.py" "$HOME/.opencode" \
    || die "seccomp 补丁失败（多为二进制版本不匹配，见 docs/01 通用补丁方案）"
else
  ok "seccomp 补丁已打过，跳过"
fi
if ! command -v opencode >/dev/null 2>&1; then
  cp "$REPO_DIR/scripts/opencode-shim.sh" "$PREFIX/bin/opencode" && chmod +x "$PREFIX/bin/opencode"
  ok "已安装 opencode 启动壳"
fi
ok "opencode $(opencode --version 2>/dev/null | head -1)"

# ── 4) 桥接器 ────────────────────────────────────────────────────────────
say "4/9 安装 opencode-lark 桥接器"
LARK_SRC="$PREFIX/lib/node_modules/opencode-lark/src/index.ts"
if [ ! -f "$LARK_SRC" ]; then
  npm i -g opencode-lark || die "opencode-lark 安装失败"
fi
LARK_VER="$(npm ls -g opencode-lark 2>/dev/null | grep -o '[0-9][0-9.]*$' | head -1)"
ok "opencode-lark ${LARK_VER:-?} → $LARK_SRC"

# ── 5) 目录与凭证 ────────────────────────────────────────────────────────
say "5/9 目录与凭证"
mkdir -p "$BASE" "${CRED%/*}"
chmod 700 "${CRED%/*}" 2>/dev/null
if [ -f "$CRED" ]; then
  ok "凭证已存在，不覆盖（$CRED）"
elif [ -n "${FEISHU_APP_ID:-}" ] && [ -n "${FEISHU_APP_SECRET:-}" ]; then
  printf 'export FEISHU_APP_ID="%s"\nexport FEISHU_APP_SECRET="%s"\n' \
    "$FEISHU_APP_ID" "$FEISHU_APP_SECRET" > "$CRED"
  ok "已从环境变量写入凭证"
else
  cat > "$CRED" <<'EOF'
export FEISHU_APP_ID="cli_填入你的AppID"
export FEISHU_APP_SECRET="填入你的AppSecret"
EOF
  warn "凭证还是占位符 → 请编辑 $CRED 填入真实值（来自飞书开放平台，见 docs/02）"
  if [ -t 0 ]; then
    printf '  现在输入 App ID [回车跳过]: '; read -r aid
    if [ -n "${aid:-}" ]; then
      printf '  现在输入 App Secret: '; read -r sec
      [ -n "${sec:-}" ] && printf 'export FEISHU_APP_ID="%s"\nexport FEISHU_APP_SECRET="%s"\n' "$aid" "$sec" > "$CRED" && ok "凭证已写入"
    fi
  fi
fi
chmod 600 "$CRED" 2>/dev/null

# 配置文件（存在不覆盖）
[ -f "$BASE/opencode-lark.jsonc" ] || cp "$REPO_DIR/config-examples/opencode-lark.jsonc" "$BASE/"
[ -f "$HOME/.config/opencode/opencode.json" ] || { mkdir -p "$HOME/.config/opencode"; cp "$REPO_DIR/config-examples/opencode.json" "$HOME/.config/opencode/opencode.json"; }
ok "配置就位（默认模型指向 my-llm 模板，填好 API key 即用；免费网关已下架，原因见 config-examples/README.md）"

# ── 6) 推荐补丁 ──────────────────────────────────────────────────────────
say "6/9 打推荐补丁（去重/trim/上传白名单/模型报错提示）"
for p in apply-dedup-window apply-trim-command apply-upload-dirs apply-stream-error-notify; do
  python3 "$REPO_DIR/scripts/patch/$p.py" || warn "$p 补丁失败（不阻塞安装，见 docs/05）"
done
if [ "$WITH_RUN" = 1 ]; then
  ask "⚠️ /run 补丁 = 能给 bot 发消息的人就能在你手机执行命令，确定?"
  python3 "$REPO_DIR/scripts/patch/apply-run-command.py" || warn "/run 补丁失败"
fi

# ── 7) 开机自启 ──────────────────────────────────────────────────────────
say "7/9 开机自启"
if [ -d "$HOME/.termux/boot" ]; then
  sed "s|^REPO=.*|REPO=\"$REPO_DIR\"|; s|^BASE=.*|BASE=\"$BASE\"|" \
    "$REPO_DIR/scripts/boot-start-all.sh" > "$HOME/.termux/boot/start-all.sh"
  chmod +x "$HOME/.termux/boot/start-all.sh"
  ok "已写入 ~/.termux/boot/start-all.sh"
else
  warn "没装 Termux:Boot 应用（跳过；装好后重跑本脚本或手动 cp）"
fi

# ── 8) 启动 ──────────────────────────────────────────────────────────────
if [ "$NO_START" = 0 ]; then
  say "8/9 启动链路（server :4096 + 桥接器）"
  AGENT_BRIDGE_BASE="$BASE" AGENT_BRIDGE_CRED="$CRED" \
    bash "$REPO_DIR/scripts/start-bridge.sh" || warn "启动有告警，看 $BASE/lark.log 与 $BASE/oc-serve.log"
else
  say "8/9 跳过启动（--no-start）"
fi

# ── 9) 体检 + 收尾指引 ───────────────────────────────────────────────────
say "9/9 体检"
bash "$REPO_DIR/scripts/doctor.sh" || true

cat <<EOF

══════════════════════════════════════════════════════════
 装机完成。剩下 3 件事只能人来做（详见 docs/03 验收清单）:
  1. 确认凭证真实:  $CRED
  2. 飞书开放平台:  保存两处「长连接」+ 发布新版本
     （⚠️ 必须在桥接器跑起来之后保存，否则报「应用未建立长连接」）
  3. 飞书里私聊你的 bot，发一句"你好" —— AI 回复即大功告成
 不回话? 按 docs/06-troubleshooting.md 从第 1 条查起
══════════════════════════════════════════════════════════
EOF
