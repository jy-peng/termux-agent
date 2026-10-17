#!/data/data/com.termux/files/usr/bin/bash
# opencode-shim.sh —— opencode 启动壳
# 安装: cp opencode-shim.sh $PREFIX/bin/opencode && chmod +x $PREFIX/bin/opencode
# 作用: ① unset LD_PRELOAD（Termux 的 bionic 预加载库会毒死 musl 进程）
#       ② 用 musl loader 拉起本体
unset LD_PRELOAD
export LD_LIBRARY_PATH="$HOME/.opencode${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
exec "$HOME/.opencode/ld-musl-aarch64.so.1" "$HOME/.opencode/opencode" "$@"
