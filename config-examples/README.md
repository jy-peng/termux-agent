# 配置示例说明

复制到对应位置后再改，**不要在示例文件里写真实密钥**。

| 文件 | 放哪 | 说明 |
|---|---|---|
| `opencode.json` | `~/.config/opencode/opencode.json` | 严格 JSON（无注释）。默认模型给了 opencode 免费网关示例；`provider.my-llm` 是自定义 OpenAI 兼容 provider 模板，用不上就整段删掉。`{env:MY_LLM_API_KEY}` 表示从环境变量注入密钥 |
| `opencode-lark.jsonc` | 桥接器工作目录（BASE，默认 `~/agent-bridge/`） | JSONC（可带注释）。⚠️ 文件一旦存在，schema 严格要求 `feishu` 块 |
| `feishu.env.example` | `~/.config/agent-bridge/credentials/feishu.env` | 复制后填入真实 App ID/Secret，`chmod 600` |

要点回顾（详见 docs/03）：

- `permission` 必须 V1 语法（对象），V2 数组语法会让 opencode 1.19.0 server 起不来
- `bash: "ask"` = 执行命令前在飞书弹审批按钮；自己用想省事可改 `allow`
- 模型改完必须重启 server（先停桥接器 → 再停 server → 再启动）
