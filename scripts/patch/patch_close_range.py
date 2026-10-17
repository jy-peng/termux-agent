#!/usr/bin/env python3
"""
patch_close_range.py — 把 musl 目标二进制里所有 close_range 系统调用点改成直接返回 0。

背景: Android API 34 之前的 app 级 seccomp 白名单不含 close_range, 内核对未知 syscall
      直接 SIGSYS 杀进程(不是返回 ENOSYS), 所以 libc 的降级逻辑不生效, 程序必死。
      close_range(4, ~0, CLOSE_RANGE_CLOEXEC) 只是"启动时关掉继承来的多余 fd",
      对单进程运行没有任何可观测影响, 改成返回 0 完全安全。

用法: python3 patch_close_range.py <可执行文件> [--syscall-plt 0x...]
"""
import struct
import sys

MOV_W0_436 = bytes.fromhex("80368052")  # mov w0, #0x1b4 (436 = __NR_close_range)
MOV_X0_0 = bytes.fromhex("000080d2")    # mov x0, #0  (当作"调用成功")
BL_MASK = 0xFC000000
BL_OP = 0x94000000


def load_segments(data):
    """返回 [(vaddr, filesz, memsz, offset, flags)]，只取 PT_LOAD。"""
    e_phoff, = struct.unpack_from("<Q", data, 0x20)
    e_phentsize, e_phnum = struct.unpack_from("<HH", data, 0x36)
    segs = []
    for i in range(e_phnum):
        off = e_phoff + i * e_phentsize
        p_type, p_flags = struct.unpack_from("<II", data, off)
        p_offset, p_vaddr, _p_paddr, p_filesz, p_memsz = struct.unpack_from(
            "<QQQQQ", data, off + 8)
        if p_type == 1:  # PT_LOAD
            segs.append((p_vaddr, p_filesz, p_memsz, p_offset, p_flags))
    return segs


def va_to_file(segs, va):
    for vaddr, filesz, _memsz, offset, _flags in segs:
        if vaddr <= va < vaddr + filesz:
            return offset + (va - vaddr)
    return None


def bl_target(instr_word, va):
    imm26 = instr_word & 0x03FFFFFF
    if imm26 & 0x02000000:
        imm26 -= 0x04000000
    return va + (imm26 << 2)


def main():
    path = sys.argv[1]
    syscall_plt = None
    if "--syscall-plt" in sys.argv:
        syscall_plt = int(sys.argv[sys.argv.index("--syscall-plt") + 1], 0)

    data = bytearray(open(path, "rb").read())
    segs = load_segments(data)

    patched = 0
    hits = []
    pos = 0
    while True:
        i = data.find(MOV_W0_436, pos)
        if i < 0:
            break
        pos = i + 4
        va = None
        for vaddr, filesz, _m, offset, _f in segs:
            if offset <= i < offset + filesz:
                va = vaddr + (i - offset)
                break
        if va is None or va % 4:
            continue
        # 往后最多 8 条指令里找 bl；若给了 --syscall-plt 就必须打中它
        for k in range(1, 9):
            w_off = i + k * 4
            if w_off + 4 > len(data):
                break
            word, = struct.unpack_from("<I", data, w_off)
            if word & BL_MASK == BL_OP:
                tgt_va = bl_target(word, va + k * 4)
                tgt_file = va_to_file(segs, tgt_va)
                if syscall_plt is not None and tgt_va != syscall_plt:
                    break
                data[w_off:w_off + 4] = MOV_X0_0
                hits.append((va, w_off - offset, hex(tgt_va) if tgt_file is None else hex(tgt_va)))
                patched += 1
                break

    if patched:
        open(path, "wb").write(bytes(data))
    print(f"patched {patched} close_range call site(s)")
    for va, foff, tgt in hits:
        print(f"  va=0x{va:x}  file_off=0x{foff:x}  bl_target={tgt}")
    return 0 if patched else 1


if __name__ == "__main__":
    sys.exit(main())