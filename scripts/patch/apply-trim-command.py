#!/usr/bin/env python3
"""opencode-lark 补丁：斜杠命令前导空白修复（一行改动，强烈建议）

症状：发 `/model` 等斜杠命令没反应，AI 却把命令当聊天回了句"收到你的 /model"。
根因：命令分发用 `userText.startsWith("/")` 前缀敏感判断，飞书粘贴/富文本
偶尔带前导换行或空格就整条漏判，掉进"当普通聊天发给模型"的路径。
修法：改为 `userText.trim().startsWith("/")`。

幂等：已打过自动跳过。源码位置可用环境变量 OPENCODE_LARK_SRC 覆盖。
"""
import os
import sys

SRC = os.environ.get(
    "OPENCODE_LARK_SRC",
    "/data/data/com.termux/files/usr/lib/node_modules/opencode-lark/src",
)
MARK = "[本地补丁 trim-command]"
PATH = f"{SRC}/handler/message-handler.ts"

OLD = 'if (userText.startsWith("/") && deps.commandHandler) {'
NEW = f'if (userText.trim().startsWith("/") && deps.commandHandler) {{ // {MARK}'

s = open(PATH, encoding="utf-8").read()
if MARK in s:
    print("✓ trim 补丁已在，跳过")
    sys.exit(0)
n = s.count(OLD)
if n != 1:
    print(f"✗ 锚点命中 {n} 次（期望 1），上游结构可能变了，请手动修改 {PATH}")
    sys.exit(1)
open(PATH, "w", encoding="utf-8").write(s.replace(OLD, NEW, 1))
print("✓ trim 补丁已打入，重启桥接器生效：bash scripts/restart-bridge.sh")
