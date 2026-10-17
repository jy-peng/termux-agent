#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""opencode-lark 补丁：修「一条飞书消息被重复注入 session」（源码位置可用环境变量 OPENCODE_LARK_SRC 覆盖）

三个改动（都是 npm 升级会被冲掉的本地补丁）：

1) index.ts：MessageDedup 的 ttlMs 从 60s 拉长到 6h（LARK_DEDUP_TTL_MS 可覆盖）。
   实测：飞书长连接在未及时 ack / 断线重连后会重投同一个 om_ message_id，
   间隔实测 2~11 分钟，60s 窗口挡不住 → 同一条用户消息被当成新消息再注入一次。

2) message-handler.ts：去重同时登记 event_id 和 message_id，任一命中即丢弃。

3) message-handler.ts：sync fallback 不再无条件重 POST 同一份 body。
   流式链路已经 POST 成功却抛错时，重 POST 会让 opencode 把同一条用户消息
   当成新一轮（表现为重复注入）。改为回读最后一条 assistant 消息补发。

幂等：重复执行只会检测到已存在并跳过。
"""

import os
import sys

SRC = os.environ.get(
    "OPENCODE_LARK_SRC",
    "/data/data/com.termux/files/usr/lib/node_modules/opencode-lark/src",
)
MARK = "[本地补丁 2026-10-16 dedup-window]"

# ── 1) index.ts：dedup TTL ────────────────────────────────────────────────
IDX_OLD = "  const dedup = new MessageDedup({ db: db.sessions, ttlMs: 60_000 })"
IDX_NEW = f"""  // {MARK} 去重窗口 60s → 6h，可用 LARK_DEDUP_TTL_MS 覆盖。
  // 飞书长连接未及时 ack 或断线重连后会重投同一个 om_ message_id（实测间隔 2~11 分钟），
  // 60s 窗口挡不住，结果是同一条用户消息被反复注入同一个 session。
  const dedupTtlMs = Number(process.env["LARK_DEDUP_TTL_MS"] ?? 6 * 60 * 60 * 1000)
  const dedup = new MessageDedup({{ db: db.sessions, ttlMs: dedupTtlMs }})"""

# ── 2) message-handler.ts：event_id + message_id 双键去重 ─────────────────
MH_OLD = """    // ── 1. Dedup check ──
    if (dedup.isDuplicate(event.event_id)) {
      return
    }"""
MH_NEW = f"""    // ── 1. Dedup check ──
    // {MARK} event_id 与 message_id 都登记，任一命中即视为重复。
    // 飞书重投时 event_id 可能变、message_id 不会变，所以两个都要查。
    if (
      dedup.isDuplicate(event.event_id) ||
      (event.message_id ? dedup.isDuplicate(event.message_id) : false)
    ) {{
      return
    }}"""

# ── 3) message-handler.ts：禁止重复 POST ─────────────────────────────────
FLAG_OLD = "    let currentSessionId = sessionId"
FLAG_NEW = f"""    let currentSessionId = sessionId
    // {MARK} 记录本条消息是否已经成功 POST 给 opencode
    let opencodePosted = false"""

SET_OLD = """      const rawText = await resp.text()
      logger.info(
        `Prompt response (${rawText.length} bytes): ${rawText.slice(0, 200)}`,
      )
      return rawText"""
SET_NEW = f"""      const rawText = await resp.text()
      opencodePosted = true
      logger.info(
        `Prompt response (${{rawText.length}} bytes): ${{rawText.slice(0, 200)}}`,
      )
      return rawText"""

GUARD_A_OLD = """        try {
          const rawText = await postWithRecovery()
          await handleSyncFallback(
            rawText,
            sessionId,
            userText,
            event,
            thinkingMessageId,
          )
        } catch (postErr) {"""
GUARD_A_NEW = f"""        if (opencodePosted) {{
          // {MARK} 已经 POST 过了，绝不能再 POST 一次 —— opencode 会把第二次
          // 当成新一轮用户消息注入（用户在飞书里看到「一条消息进了两次」）。
          // 改为回读该 session 最后一条 assistant 消息补发。
          logger.warn(
            `Sync fallback: ${{currentSessionId}} 已收到本条消息，跳过重复 POST，改为回读最后一条回复`,
          )
          try {{
            const lastText = await fetchLastAssistantText(currentSessionId)
            if (lastText) await sendResponse(lastText, event, thinkingMessageId)
          }} catch (readErr) {{
            logger.error(`回读最后一条回复失败: ${{readErr}}`)
          }}
          return
        }}
        try {{
          const rawText = await postWithRecovery()
          await handleSyncFallback(
            rawText,
            sessionId,
            userText,
            event,
            thinkingMessageId,
          )
        }} catch (postErr) {{"""

GUARD_B_OLD = """        try {
          const rawText = await postWithRecovery()
          await handleSyncFallback(rawText, sessionId, mergedText, event, thinkingMessageId)
        } catch (postErr) {"""
GUARD_B_NEW = f"""        if (opencodePosted) {{
          // {MARK} 同 GUARD_A：已 POST 过就不重发，改为回读最后一条回复。
          logger.warn(
            `Sync fallback (debounced): ${{currentSessionId}} 已收到本条消息，跳过重复 POST，改为回读最后一条回复`,
          )
          try {{
            const lastText = await fetchLastAssistantText(currentSessionId)
            if (lastText) await sendResponse(lastText, event, thinkingMessageId)
          }} catch (readErr) {{
            logger.error(`回读最后一条回复失败: ${{readErr}}`)
          }}
          return
        }}
        try {{
          const rawText = await postWithRecovery()
          await handleSyncFallback(rawText, sessionId, mergedText, event, thinkingMessageId)
        }} catch (postErr) {{"""

HELPER_ANCHOR = "  async function handleSyncFallback("
HELPER = f"""  /** {MARK} 回读 session 最后一条带文本的 assistant 消息 */
  async function fetchLastAssistantText(sid: string): Promise<string> {{
    const resp = await fetch(`${{serverUrl}}/session/${{sid}}/message?limit=20`)
    if (!resp.ok) throw new Error(`GET messages HTTP ${{resp.status}}`)
    const raw = await resp.text()
    const parsed = JSON.parse(raw) as unknown
    const arr: any[] = Array.isArray(parsed)
      ? (parsed as any[])
      : ((parsed as any)?.data ?? [])
    for (let i = arr.length - 1; i >= 0; i--) {{
      const m = arr[i]
      if (m?.info?.role !== "assistant") continue
      const parts: any[] = Array.isArray(m?.parts) ? m.parts : []
      const text = parts
        .filter((p: any) => p?.type === "text" && p?.text)
        .map((p: any) => p.text as string)
        .join("\\n")
        .trim()
      if (text) return text
    }}
    return ""
  }}

"""


def patch(path, edits, required):
    p = f"{SRC}/{path}"
    s = open(p, encoding="utf-8").read()
    if MARK in s:
        print(f"✓ {path} 补丁已在")
        return
    for old, new, cnt in edits:
        n = s.count(old)
        if n != cnt:
            print(f"✗ {path}: 锚点命中 {n} 次（期望 {cnt}），上游结构可能变了，需手动改")
            sys.exit(1)
        s = s.replace(old, new)
    open(p, "w", encoding="utf-8").write(s)
    print(f"✓ {path} 补丁已打入")


if __name__ == "__main__":
    patch("index.ts", [(IDX_OLD, IDX_NEW, 1)], True)
    patch(
        "handler/message-handler.ts",
        [
            (MH_OLD, MH_NEW, 1),
            (FLAG_OLD, FLAG_NEW, 2),   # 非 debounce / debounce 两处作用域
            (SET_OLD, SET_NEW, 2),
            (GUARD_A_OLD, GUARD_A_NEW, 1),
            (GUARD_B_OLD, GUARD_B_NEW, 1),
            (HELPER_ANCHOR, HELPER + HELPER_ANCHOR, 1),
        ],
        True,
    )
    print("✓ 全部完成，重启桥接器后生效：bash scripts/restart-bridge.sh")