#!/data/data/com.termux/files/usr/bin/python3
"""
apply_seccomp_patches.py — 给 opencode-termux 打全套 Android seccomp 补丁。

背景
----
Android app 级 seccomp 白名单在 API 34 之前**不含 close_range**(__NR_close_range=436)，
内核对未知 syscall 的动作是**直接 SIGSYS 杀进程**（不是返回 ENOSYS），
所以 libc 的"不支持就降级"分支永远走不到。

后果链：opencode 用 Bun 的 spawn 起 PTY shell → 子进程启动时调 close_range 清理继承的 fd
→ 子进程当场自杀 → bash 工具永远 status=running / pending，
而主进程被连带拖死（/config 返回 000）。

三处补丁
--------
1) opencode 本体 3 处 `bl syscall@plt`（前置 `mov w0,#436`）→ 换成 `mov x0,#0`
2) opencode 本体 Bun 的 syscall 能力探测表 16 处 `bl` → 换成 `mov x0,#0`
3) **musl loader 的 syscall() 跳板层拦截**（关键，一网打尽）：
   把 `svc #0` 改成跳到空隙里的跳板，跳板判断 x8==436 就直接返回 0，否则正常 svc。
   这一处覆盖所有调用点，包括上面两处补丁没扫到的。

第 3 处为什么要用汇编器
----------------------
分支偏移必须以"分支指令自己的地址"计算，手算很容易错（我第一版就错成跳到 stub 之外 → SIGILL）。
机器码一律由 llvm-mc 生成，本脚本只负责填绝对跳转。

用法
----
python3 apply_seccomp_patches.py ~/.opencode
"""
import struct
import subprocess
import sys
import os
import tempfile
from pathlib import Path

SEG = 0x210000          # opencode 二进制 VA→文件偏移 的差值
STUB_VA = 0x92c44       # musl loader 里一块 1440 字节全零的可执行空隙
SVC_VA = 0x3d1F4        # musl syscall() 里的 svc #0
SYSCALL_RET_VA = 0x230B4


def bl_word(frm, to):
    return 0x94000000 | (((to - frm) >> 2) & 0x03FFFFFF)


def patch_opencode(path: Path) -> int:
    d = bytearray(path.read_bytes())
    n = 0

    # ── 补丁 1：直接调 syscall@plt 的 close_range（特征: mov w0,#436 后紧跟 bl）──
    import re
    mov_w0_436 = bytes.fromhex("80368052")
    syscall_plt_va = 0x550CD60
    pos = 0
    while True:
        i = d.find(mov_w0_436, pos)
        if i < 0:
            break
        pos = i + 4
        for k in range(1, 9):
            off = i + k * 4
            if off + 4 > len(d):
                break
            w, = struct.unpack_from("<I", d, off)
            if w & 0xFC000000 == 0x94000000:
                imm = w & 0x03FFFFFF
                if imm & 0x02000000:
                    imm -= 0x04000000
                if (i + SEG) + (imm << 2) == syscall_plt_va:
                    struct.pack_into("<I", d, off, 0xD2800000)  # mov x0,#0（直接调用点：假成功）
                    n += 1
                break

    # ── 补丁 2：Bun 的 syscall 能力探测表 ──
    # 该表里所有 `bl <同一 wrapper>` 都只是"探测本机是否支持某 syscall"，
    # 全部替换成 mov x0,#0，就不会再有任何探测触发 SIGSYS。
    probe_plt_va = 0x550C844
    base_va = 0x54D8840
    # 语义关键：探测结果必须返回 **-ENOSYS(-38)**，表示"本机不支持"，
    # 让运行时走 fallback 路径。返回 0 等于告诉它"支持"，一旦真有代码路径
    # 去调那个 syscall，就会再次 SIGSYS。（这是踩过的坑，别改回 0。）
    ENOSYS_RET = 0x928004A0   # mov x0, #-38   —— 由 llvm-mc 生成
    for i in range(0, 0x600, 4):
        va = base_va + i
        off = va - SEG
        if off + 4 > len(d):
            break
        w, = struct.unpack_from("<I", d, off)
        if w & 0xFC000000 != 0x94000000:
            continue
        imm = w & 0x03FFFFFF
        if imm & 0x02000000:
            imm -= 0x04000000
        if va + (imm << 2) == probe_plt_va:
            struct.pack_into("<I", d, off, ENOSYS_RET)   # 返回 -ENOSYS，不是 0
            n += 1

    path.write_bytes(bytes(d))
    return n


def build_stub() -> bytes:
    """用 llvm-mc 生成跳板，机器码不手写。"""
    asm = """
    .text
    .globl stub_start
stub_start:
    subs xzr, x8, #0x1b4
    b.eq .Lok
    svc #0
    b    .Lend
.Lok:
    mov  x0, xzr
.Lend:
    bl   0
    ldr  x30, [sp], #0x60
    ret
"""
    tmp = Path(tempfile.gettempdir()) / "_seccomp_stub.s"
    tmp.write_text(asm)
    subprocess.run(["llvm-mc", "-triple=aarch64-linux-android", "-filetype=obj",
                    str(tmp), "-o", str(tmp) + ".o"], check=True,
                   capture_output=True)
    out = subprocess.run(["llvm-objcopy", "-O", "binary", "--only-section=.text",
                          str(tmp) + ".o", str(tmp) + ".bin"],
                         capture_output=True)
    code = bytearray((tmp).with_suffix(".s.bin").read_bytes())
    # 填 bl 的绝对目标（第 6 条指令）
    bl_off = 0x14
    struct.pack_into("<I", code, bl_off, bl_word(STUB_VA + bl_off, SYSCALL_RET_VA))
    return bytes(code)


def patch_loader(path: Path) -> bool:
    d = bytearray(path.read_bytes())
    code = build_stub()
    if d[STUB_VA:STUB_VA + len(code)] != b"\x00" * len(code):
        if bytes(d[STUB_VA:STUB_VA + len(code)]) == code:
            print("  · 跳板已存在，跳过")
        else:
            print(f"  ✗ 0x{STUB_VA:x} 不是空隙，loader 版���可能变了，需重新找位置")
            return False
    else:
        d[STUB_VA:STUB_VA + len(code)] = code
    struct.pack_into("<I", d, SVC_VA, bl_word(SVC_VA, STUB_VA))
    path.write_bytes(bytes(d))
    return True


def main():
    root = Path(sys.argv[1] if len(sys.argv) > 1 else os.path.expanduser("~/.opencode"))
    oc = root / "opencode"
    ld = root / "ld-musl-aarch64.so.1"
    for f in (oc, ld):
        if not f.exists():
            print(f"✗ 找不到 {f}")
            return 1
        if not f.with_suffix(f.suffix + ".orig").exists():
            f.with_suffix(f.suffix + ".orig").write_bytes(f.read_bytes())

    n = patch_opencode(oc)
    print(f"✓ opencode 本体：替换 {n} 处 syscall 调用/探测")
    ok = patch_loader(ld)
    print("✓ musl loader：svc 拦截跳板已写入" if ok else "✗ loader 补丁失败")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())