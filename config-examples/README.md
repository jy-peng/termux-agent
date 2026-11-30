# 配置示例说明

复制到对应位置后再改，**不要在示例文件里写真实密钥**。

| 文件 | 放哪 | 说明 |
|---|---|---|
| `opencode.json` | `~/.config/opencode/opencode.json` | 严格 JSON（无注释）。默认模型指向 `provider.my-llm` 模板（填好自己的 API 就能用）；`disabled_providers: ["opencode"]` 把内置免费网关下架——**2026-11 实测免费模型已不可靠**（用量到限/地区限制，且失败时静默无回复），要试自行删掉这行。`{env:MY_LLM_API_KEY}` 表示从环境变量注入密钥 |
| `opencode-lark.jsonc` | 桥接器工作目录（BASE，默认 `~/agent-bridge/`） | JSONC（可带注释）。⚠️ 文件一旦存在，schema 严格要求 `feishu` 块 |
| `feishu.env.example` | `~/.config/agent-bridge/credentials/feishu.env` | 复制后填入真实 App ID/Secret，`chmod 600` |

要点回顾（详见 docs/03）：

- `permission` 必须 V1 语法（对象），V2 数组语法会让 opencode 1.19.0 server 起不来
- `bash: "ask"` = 执行命令前在飞书弹审批按钮；自己用想省事可改 `allow`
- 模型改完必须重启 server（先停桥接器 → 再停 server → 再启动）
