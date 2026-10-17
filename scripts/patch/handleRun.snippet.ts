
  // [本地补丁 2026-10-15] /run —— 在桥接器进程内直接执行命令。
  // 为什么需要：opencode 的 bash 工具依赖 PTY，本机 musl-on-Android 构建里
  // spawn 阶段就卡死并拖垮整个 server，所以"让飞书 agent 写完代码再跑"这条路走不通。
  // 这里绕开 agent 工具层，直接在 Bun 进程里 exec —— Bun 本身在 Termux 上运行正常。
  // ⚠️ 安全提醒：任何能给这个 bot 发消息的人都能在手机上执行命令。
  async function handleRun(
    _chatId: string,
    messageId: string,
    args: string,
  ): Promise<void> {
    let timeout = 60
    let cmd = args.trim()
    if (!cmd) {
      await replyText(_chatId, messageId, "用法: /run [秒数] 命令\n例: /run ls -la /storage/emulated/0")
      return
    }
    // 允许前缀 /run 30 <cmd> 形式设定超时
    const m = cmd.match(/^(\d{1,3})\s+([\s\S]+)$/)
    if (m) {
      timeout = Math.min(Math.max(parseInt(m[1], 10), 5), 300)
      cmd = m[2].trim()
    }
    await replyText(_chatId, messageId, `执行中…（超时 ${timeout}s）`)
    const { exec } = await import("node:child_process")
    const started = Date.now()
    const { stdout, stderr, code, timedOut } = await new Promise<{
      stdout: string; stderr: string; code: number | null; timedOut: boolean
    }>((resolve) => {
      let out = "", err = "", done = false, to = false
      const child = exec(
        cmd,
        { cwd: process.env["OPENCODE_CWD"] ?? process.cwd(),
          timeout: timeout * 1000, maxBuffer: 1024 * 1024,
          env: { ...process.env } },
        (e, so, se) => {
          if (done) return
          done = true
          resolve({ stdout: String(so ?? ""), stderr: String(se ?? e?.message ?? ""),
                    code: e ? ((e as any).code ?? 1) : 0, timedOut: to })
        },
      )
      child.stdout?.on("data", (d) => { out += String(d).slice(0, 60000) })
      child.stderr?.on("data", (d) => { err += String(d).slice(0, 20000) })
      const timer = setTimeout(() => { to = true; child.kill("SIGKILL") }, timeout * 1000)
      child.on("close", () => clearTimeout(timer))
    })
    const LIMIT = 2500
    const clip = (t: string) =>
      t.length > LIMIT ? t.slice(0, LIMIT) + `\n…(已截断，共 ${t.length} 字符)` : t || "(空)"
    const secs = ((Date.now() - started) / 1000).toFixed(1)
    const head = timedOut
      ? `⏱ 超时(${timeout}s)被杀掉`
      : `✅ 退出码 ${code} · 用时 ${secs}s`
    const body = [
      `$ ${cmd}`,
      clip(stdout.trim()),
      stderr.trim() ? `--- stderr ---\n${clip(stderr.trim())}` : "",
    ].filter(Boolean).join("\n")
    await replyText(_chatId, messageId, `${head}\n\n${body}`)
    logger.info(`/run executed (code=${code}, timedOut=${timedOut}): ${cmd.slice(0, 120)}`)
  }

