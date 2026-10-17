#!/usr/bin/env python3
"""opencode-lark 补丁：/run 斜杠命令（⚠️ 安全敏感，想清楚再打）

功能：飞书里发 `/run [秒数] <命令>`，桥接器进程内直接 exec 并回传
     退出码/用时/stdout/stderr（输出截 2500 字符，超时 SIGKILL）。
     不经过模型、不弹审批，毫秒级返回 —— 适合确定性操作。

⚠️⚠️ 风险自担：任何能给这个 bot 发消息的人（私聊者/群成员）都能在你手机上
   执行任意命令。私人手机 + 只有自己聊 → 可以打；群聊/对外 → 不要打。

幂等：已打过自动跳过。源码位置可用环境变量 OPENCODE_LARK_SRC 覆盖。
"""
import os
import sys

SRC = os.environ.get(
    "OPENCODE_LARK_SRC",
    "/data/data/com.termux/files/usr/lib/node_modules/opencode-lark/src",
)
PATH = f"{SRC}/handler/command-handler.ts"
SNIPPET = os.path.join(os.path.dirname(os.path.abspath(__file__)), "handleRun.snippet.ts")

s = open(PATH, encoding="utf-8").read()
if "handleRun" in s:
    print("✓ /run 补丁已在，跳过")
    sys.exit(0)

fn = open(SNIPPET, encoding="utf-8").read()

# 1) 插函数体（handleHelp 定义之前）
anchor_fn = "  async function handleHelp("
if anchor_fn not in s:
    print(f"✗ 函数锚点找不到（{anchor_fn!r}），上游结构变了，请手动改 {PATH}")
    sys.exit(1)
s = s.replace(anchor_fn, fn + anchor_fn, 1)

# 2) 插 case 分支
anchor_case = '''        case "/":
        case "/help":'''
branch = '''        case "/run": {
          await handleRun(chatId, messageId, parts.slice(1).join(" "))
          return true
        }

        case "/":
        case "/help":'''
if anchor_case not in s:
    print(f"✗ case 锚点找不到，上游结构变了，请手动改 {PATH}")
    sys.exit(1)
s = s.replace(anchor_case, branch, 1)

open(PATH, "w", encoding="utf-8").write(s)
print("✓ /run 补丁已打入（函数体 + case 分支），重启桥接器生效")
print("  用法: /run 30 df -h   （前缀数字=超时秒数 5-300，默认 60）")
