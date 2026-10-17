#!/usr/bin/env python3
"""opencode-lark 补丁：回传文件目录白名单可配置

症状：AI 回复里写了文件路径，但文件没发回飞书，日志一行
     `Blocked upload: resolved path ... is outside allowed directories`。
根因：上传白名单硬编码为附件目录，index.ts 创建 handler 时没传 allowedUploadDirs。
修法：buildAllowlist() 额外读环境变量 LARK_EXTRA_UPLOAD_DIRS（冒号分隔）。
     启动脚本里 export LARK_EXTRA_UPLOAD_DIRS="/storage/emulated/0" 即可放行共享存储。

配合：AI 回复文本里的裸绝对路径才触发上传（包在代码块里扫不到），
     扩展名白名单与 20MB 上限是上游定死的。

幂等：已打过自动跳过。源码位置可用环境变量 OPENCODE_LARK_SRC 覆盖。
"""
import os
import shutil
import sys
import time

SRC = os.environ.get(
    "OPENCODE_LARK_SRC",
    "/data/data/com.termux/files/usr/lib/node_modules/opencode-lark/src",
)
PATH = f"{SRC}/handler/outbound-media.ts"

OLD = """function buildAllowlist(extraDirs?: string[]): string[] {
  const dirs = [defaultAllowedDir()]
  if (extraDirs) {
    for (const d of extraDirs) {
      dirs.push(resolve(d))
    }
  }
  return dirs
}"""
NEW = """function buildAllowlist(extraDirs?: string[]): string[] {
  const dirs = [defaultAllowedDir()]
  // [本地补丁 upload-dirs] 白名单支持 LARK_EXTRA_UPLOAD_DIRS 环境变量（冒号分隔）
  const fromEnv = (process.env["LARK_EXTRA_UPLOAD_DIRS"] ?? "")
    .split(":")
    .map((s) => s.trim())
    .filter(Boolean)
  for (const d of [...(extraDirs ?? []), ...fromEnv]) {
    dirs.push(resolve(d))
  }
  return dirs
}"""

s = open(PATH, encoding="utf-8").read()
if "LARK_EXTRA_UPLOAD_DIRS" in s:
    print("✓ 上传白名单补丁已在，跳过")
    sys.exit(0)
if OLD not in s:
    print(f"✗ 锚点找不到，上游结构可能变了，请手动改 {PATH}")
    sys.exit(1)
bak = f"{PATH}.orig-{time.strftime('%Y%m%d%H%M%S')}"
shutil.copyfile(PATH, bak)
open(PATH, "w", encoding="utf-8").write(s.replace(OLD, NEW, 1))
print(f"✓ 补丁已打入 buildAllowlist()（备份: {bak}）")
print("  记得在启动脚本 export LARK_EXTRA_UPLOAD_DIRS=... 并重启桥接器")
