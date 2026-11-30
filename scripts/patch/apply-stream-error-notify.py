#!/data/data/com.termux/files/usr/bin/python3
# [补丁 12] 模型调用失败飞书提示（2026-11-26）—— 幂等，npm 升级丢了重跑本脚本。
#
# 背景：免费模型用量到限/地区限制后，opencode 只在 server 日志记 stream error，
#      有时返回空流。桥接器的 EventProcessor 白名单（KNOWN_TYPES）根本不转发
#      session.error 事件，SessionIdle 收尾拿空文本 → 飞书端彻底静默。
# 改动：
#   1) event-processor.ts：KNOWN_TYPES 加 "session.error"，新增 StreamError action
#      （提取 error.name + data.message），ownedSessions 过滤与 SessionIdle 一致。
#   2) streaming-integration.ts：myListener 记录最后一条 StreamError；
#      SessionIdle 收尾时若正文为空且有错误 → 以「⚠️ 本轮模型调用失败：…」兜底发出。
import sys, pathlib

BASE = pathlib.Path("/data/data/com.termux/files/usr/lib/node_modules/opencode-lark/src")
EP = BASE / "streaming" / "event-processor.ts"
SI = BASE / "handler" / "streaming-integration.ts"
TAG = "stream-error-notify-20261126"

def sub(path, old, new, tag):
    s = path.read_text()
    if TAG in s and tag.startswith("SKIP"):
        print(f"  ✓ {tag} 已在")
        return
    if old not in s:
        print(f"  ✗ {tag} 锚点没找到 —— 上游源码变了，中止"); sys.exit(1)
    path.write_text(s.replace(old, new, 1))
    print(f"  ✓ {tag} 已打")

# ── event-processor.ts ──
s = EP.read_text()
if TAG in s:
    print("✓ event-processor.ts stream-error 补丁已在")
else:
    sub(EP, '''const KNOWN_TYPES = new Set([
  "message.part.updated",
  "message.part.delta",
  "session.status",
  "session.idle",
  "question.asked",
  "permission.asked",
])''', '''const KNOWN_TYPES = new Set([
  "message.part.updated",
  "message.part.delta",
  "session.status",
  "session.idle",
  "question.asked",
  "permission.asked",
  "session.error",
])''', "A1 KNOWN_TYPES")

    sub(EP, '''export type ProcessedAction =
  | TextDelta
  | ToolStateChange
  | SubtaskDiscovered
  | SessionIdle
  | QuestionAsked
  | PermissionRequested''', '''export interface StreamError {
  readonly type: "StreamError"
  readonly sessionId: string
  readonly errorName: string
  readonly errorMessage: string
}

// [补丁 12 stream-error-notify-20261126] 模型调用失败要能到飞书，不再静默
export type ProcessedAction =
  | TextDelta
  | ToolStateChange
  | SubtaskDiscovered
  | SessionIdle
  | QuestionAsked
  | PermissionRequested
  | StreamError''', "A2 StreamError action")

    sub(EP, '''interface SessionIdleEvent {
  type: "session.idle"
  properties: {
    sessionID: string
  }
}''', '''interface SessionIdleEvent {
  type: "session.idle"
  properties: {
    sessionID: string
  }
}

// [补丁 12] opencode EventSessionError：sessionID 可能缺省，缺了就丢弃（无法归属）
interface SessionErrorEvent {
  type: "session.error"
  properties: {
    sessionID?: string
    error?: {
      name?: string
      data?: { message?: string } | unknown
    }
  }
}''', "A3 SessionErrorEvent")

    sub(EP, '''type KnownEvent =
  | MessagePartUpdatedEvent
  | MessagePartDeltaEvent
  | SessionStatusEvent
  | SessionIdleEvent
  | QuestionAskedEvent
  | PermissionAskedEvent''', '''type KnownEvent =
  | MessagePartUpdatedEvent
  | MessagePartDeltaEvent
  | SessionStatusEvent
  | SessionIdleEvent
  | QuestionAskedEvent
  | PermissionAskedEvent
  | SessionErrorEvent''', "A4 KnownEvent union")

    sub(EP, '''        case "session.idle":
          return this.processSessionIdle(raw)''', '''        case "session.idle":
          return this.processSessionIdle(raw)
        case "session.error":
          return this.processSessionError(raw)''', "A5 switch case")

    sub(EP, '''    return { type: "SessionIdle", sessionId }
  }''', '''    return { type: "SessionIdle", sessionId }
  }

  // [补丁 12 stream-error-notify-20261126] session.error → StreamError action
  private processSessionError(
    event: SessionErrorEvent,
  ): StreamError | null {
    const props = event.properties
    if (!isObject(props)) return null

    const sessionId = (props as Record<string, unknown>).sessionID
    if (typeof sessionId !== "string") return null
    if (!this.ownedSessions.has(sessionId)) return null

    const err = (props as Record<string, unknown>).error
    if (!isObject(err)) return null
    const errRec = err as Record<string, unknown>
    const errorName = typeof errRec.name === "string" ? errRec.name : "UnknownError"
    let errorMessage = ""
    const data = errRec.data
    if (isObject(data) && typeof (data as Record<string, unknown>).message === "string") {
      errorMessage = (data as Record<string, unknown>).message as string
    }
    if (errorMessage.length > 300) errorMessage = errorMessage.slice(0, 300) + "…"

    return { type: "StreamError", sessionId, errorName, errorMessage }
  }''', "A6 processSessionError")

# ── streaming-integration.ts ──
s = SI.read_text()
if TAG in s:
    print("✓ streaming-integration.ts stream-error 补丁已在")
else:
    sub(SI, '''        let textBuffer = ""
        let lastToolOffset = 0 // [fold-process-card-20261124] 最后一次工具事件时的文本长度''',
'''        let textBuffer = ""
        // [补丁 12 stream-error-notify-20261126] 本轮捕获到的模型调用失败（最后一条）
        let lastStreamError: string | null = null
        let lastToolOffset = 0 // [fold-process-card-20261124] 最后一次工具事件时的文本长度''', "B1 lastStreamError 声明")

    sub(SI, '''            case "TextDelta": {
              textBuffer += action.text
              const runD = activeRuns.get(runKey)
              if (runD) runD.textBytes = textBuffer.length
              if (textBuffer.length > 102_400) {
                textBuffer = textBuffer.slice(0, 102_400) + "\\n\\n…(内容过长，已截断)"
              }
              break
            }''', '''            case "TextDelta": {
              textBuffer += action.text
              const runD = activeRuns.get(runKey)
              if (runD) runD.textBytes = textBuffer.length
              if (textBuffer.length > 102_400) {
                textBuffer = textBuffer.slice(0, 102_400) + "\\n\\n…(内容过长，已截断)"
              }
              break
            }

            case "StreamError": {
              // [补丁 12 stream-error-notify-20261126] 只记录不 settle：
              // 等 SessionIdle 统一收尾（正文空才用错误兜底），重试成功则不惊扰
              lastStreamError = action.errorMessage
                ? `${action.errorName}: ${action.errorMessage}`
                : action.errorName
              logger.warn(`StreamError for session ${sessionId}: ${lastStreamError}`)
              break
            }''', "B2 StreamError case")

    sub(SI, '''                  const finalText = conclusionText || responseText''',
'''                  // [补丁 12 stream-error-notify-20261126] 本轮无正文但有模型错误 → 错误原因兜底
                  const finalText =
                    !(conclusionText || responseText).trim() && lastStreamError
                      ? `⚠️ 本轮模型调用失败：${lastStreamError}`
                      : conclusionText || responseText''', "B3 SessionIdle 兜底")

print("done")
