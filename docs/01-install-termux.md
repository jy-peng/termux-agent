# 01 · Termux 环境与 opencode 安装

目标：装好所有依赖，并让 **opencode server 在 Android 上真正跑起来**。

> opencode 官方二进制是 `linux-arm64-musl` 构建。Android 给每个 app 进程装了
> seccomp 白名单，API 34 之前不含 `close_range` syscall，而内核对白名单外的
> syscall 是**直接 SIGSYS 杀进程**（不是返回 ENOSYS），所以 libc 的"不支持就降级"
> 分支永远走不到。裸装必死：`Bad system call`。
> 解法是二进制补丁，本仓库脚本已备好，照做即可。

## 1. 装 Termux

从 [F-Droid](https://f-droid.org/packages/com.termux/) 或 GitHub Releases 安装
**Termux 主应用**（Google Play 版已停更，不要用）。建议同时装 **Termux:Boot**（后面自启用，同一来源）。

打开 Termux，先更新：

```bash
pkg update -y && pkg upgrade -y
```

## 2. 基础软件包

```bash
pkg install -y coreutils curl wget git openssh python nodejs-lts bun llvm strace termux-api
```

| 包 | 用途 |
|---|---|
| nodejs-lts | 跑 `npm i -g` 装桥接器/opencode-termux |
| bun | 桥接器运行时（opencode-lark 依赖 `bun:sqlite`，node 跑不了） |
| llvm | 提供 `llvm-mc`/`llvm-objcopy`，seccomp 补丁要用 |
| strace | 排障用（建议装） |
| termux-api | 配合 Termux:API 应用拿 wake lock（自启用） |

验证：

```bash
bun --version      # 1.4.x
node --version     # v22/v24 均可
llvm-mc --version | head -1
```

## 3. 安装 opencode

### 路线 A（推荐）：npm 第三方打包 `opencode-termux`

这个包把官方 `linux-arm64-musl` 二进制 + musl 运行时库打包好，自动放进 `~/.opencode/`：

```bash
npm i -g opencode-termux@1.19.0-347
```

> 写本文时实测 1.19.0-347 可用（二进制与官方 `opencode-linux-arm64-musl@1.19.0`
> sha256 一致）。用更新版本也行，但 seccomp 补丁的偏移量可能与 1.19.0 不同，
> 见下文"通用补丁方案"。

装完检查两件事：

```bash
ls ~/.opencode/
# 应有: opencode  ld-musl-aarch64.so.1  libc.musl-aarch64.so.1  libgcc_s.so.1  libstdc++.so.6 ...

which opencode || echo "需要手动建启动壳，见下"
```

如果 `which opencode` 找不到命令（重装 Termux 后常见），把本仓库的启动壳复制过去：

```bash
cp scripts/opencode-shim.sh $PREFIX/bin/opencode
chmod +x $PREFIX/bin/opencode
```

启动壳做两件事：`unset LD_PRELOAD`（Termux 的 bionic 预加载库会毒死 musl 进程）、
用 musl loader 拉起本体。

### 路线 B（手动）：官方 release 自装

GitHub 直连超时时先配好代理。下载 `opencode-linux-arm64-musl` 的 release，
连同 musl 运行时（可从 opencode-termux 包里提取）一起放进 `~/.opencode/`，
再套用同一个启动壳。除非路线 A 不可用，否则不建议。

## 4. 打 seccomp 补丁（必做）

```bash
cd /path/to/termux-agent
python3 scripts/patch/apply_seccomp_patches.py ~/.opencode
```

预期输出：

```
✓ opencode 本体：替换 19 处 syscall 调用/探测
✓ musl loader：svc 拦截跳板已写入
```

脚本会自动备份 `.orig` 原件，可重复执行（幂等）。

### 它做了什么（三层）

1. opencode 本体里 3 处 `close_range` 直接调用点 → 改为直接返回 0；
2. 本体里 Bun 的 syscall 能力探测表 16 处 → 改为返回 `-ENOSYS`
   （**必须返回 -ENOSYS 而不是 0**，否则运行时误以为"本机支持"，真调用时再炸一次）；
3. musl loader 的 `syscall()` 跳板层：进 syscall 前判断 `x8==436`(close_range)
   就直接返回 0——**一网打尽所有调用点**，包括前两层扫不到的。

> `close_range(3,~0,CLOEXEC)` 只是"启动时关掉继承的多余 fd"，返回 0 无任何可观测副作用，
> 补丁是安全的。对**有语义**的 syscall（clone/mmap 等）不能这么干。

### 偏移量与版本

`apply_seccomp_patches.py` 内的跳板地址、PLT 地址是针对
**opencode 1.19.0 linux-arm64-musl** 实测标定的。换了版本提示
"`✗ 0x... 不是空隙，loader 版本可能变了`" 时：

```bash
# 通用兜底：扫描式补丁，只修主二进制里的直接调用点（第 1 层）
python3 scripts/patch/patch_close_range.py ~/.opencode/opencode
# loader 跳板（第 3 层）需要按新二进制重新找空隙和 svc 位置：
#   strace -f 抓 SIGSYS 现场 → 找 si_syscall=__NR_close_range 的调用点
#   在 loader 可执行段找 b'\x00{24,}' 全零空隙放跳板（原理见仓库 README 致谢部分）
```

不装 llvm 跑补丁会报 `llvm-mc: command not found`——`pkg install llvm`。

## 5. 验证 opencode 能跑

```bash
unset LD_PRELOAD    # 保险起见（启动壳已处理，手动裸跑时必须）
opencode --version  # 应输出 1.19.0
```

然后写配置并起 server（先随便放一份最小配置，后面 03 再完善）：

```bash
mkdir -p ~/.config/opencode
cp config-examples/opencode.json ~/.config/opencode/opencode.json

unset LD_PRELOAD
export TMPDIR=$PREFIX/tmp        # ⚠️ 必设，干净环境里没有它 bun 会去写 /tmp → EROFS 秒退
opencode serve --port 4096 --hostname 127.0.0.1 &
sleep 5
curl -s http://127.0.0.1:4096/config | head -c 200 && echo " ← 有 JSON 就是活的"
```

### ⚠️ 健康检查别只看 HTTP 状态码

Android 侧 4096 端口出现过来源不明的 401 应答，会骗过"有响应=活着"的判断。
**判活要扫真实进程**（本仓库脚本全用 `/proc/*/cmdline` 扫描，不用 `pgrep -f`——
后者会匹配到扫描脚本自己）：

```bash
for p in /proc/[0-9]*; do
  c=$(tr '\0' ' ' < $p/cmdline 2>/dev/null) || continue
  case "$c" in *opencode*serve*4096*) echo "server alive: ${p#/proc/}";; esac
done
```

看到 `Configuration is invalid ... V2 permissions are not supported` 之类报错，
说明配置语法不对 → 去 [03-bridge.md](03-bridge.md#opencode-配置-v1-权限语法) 对照修正。

## 6. 模型：先让 server 有个能用的模型

三种给法（任选，详见 [03-bridge.md](03-bridge.md#模型配置)）：

1. **opencode 内置免费网关**：`"model": "opencode/<模型名>"`，可用列表启动后从
   `curl -s http://127.0.0.1:4096/config/providers` 看。⚠️ **2026-11 起免费模型普遍
   用量到限/地区限制，且失败时静默无回复**（详见 [03](03-bridge.md#模型配置)）——
   只当备选，别当起步默认；示例配置已默认下架；
2. **`opencode auth login`**：交互式登录任意官方支持 provider；
3. **自定义 OpenAI 兼容 provider**：任何 `baseURL + apiKey` 都能接
   （示例见 [config-examples/opencode.json](../config-examples/opencode.json)）。

验证模型真的能回话（= 整条链路里最贵的一段是通的）：

```bash
SID=$(curl -s -X POST http://127.0.0.1:4096/session -H 'content-type: application/json' -d '{"title":"smoke"}' | python3 -c 'import sys,json;print(json.load(sys.stdin)["id"])')
curl -s -X POST http://127.0.0.1:4096/session/$SID/message \
  -H 'content-type: application/json' \
  -d '{"parts":[{"type":"text","text":"只回复两个字：收到"}]}' | head -c 300
# 看到 assistant 文本 part 即成功；测完清理：
curl -s -X DELETE http://127.0.0.1:4096/session/$SID
```

跑通这步，就可以去 [02-feishu-app.md](02-feishu-app.md) 建飞书应用了。

## 本步常见死法速查

| 症状 | 原因 | 修法 |
|---|---|---|
| `Bad system call` | 没打 seccomp 补丁 | 第 4 步 |
| `Error relocating .../libtagfix.so: mallopt: symbol not found` | LD_PRELOAD 毒死 musl | `unset LD_PRELOAD` / 用启动壳 |
| server 秒退，日志 `EROFS mkdir '/tmp'` | 干净环境没有 TMPDIR | `export TMPDIR=$PREFIX/tmp` |
| bash 工具永远 running、`/config` 变 000 | 补丁没打全（尤其第 3 层跳板） | 重跑补丁脚本，确认三处都打上 |
| `V2 permissions are not supported` | opencode.json 用了官网 V2 权限语法 | 改 V1（03 文档） |
| GitHub 下载超时 | 直连不通 | 配代理或镜像 |
