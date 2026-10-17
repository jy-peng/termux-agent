# 02 · 飞书开放平台建应用

目标：创建一个企业自建应用，拿到 `App ID` / `App Secret`，并配好消息通道。

全程在 [开放平台](https://open.feishu.cn/) 网页操作，约 15 分钟。
**个人飞书账号即可**：自建应用在"试用状态"下，管理员（就是你自己）免审直接可用。

## 1. 创建应用

1. 开放平台 → **开发者后台** → **创建企业自建应用**
2. 填名称（随便，如"手机助手"）、描述、图标
3. 创建后进入应用，左侧 **凭证与基础信息** 页可以拿到：
   - `App ID`（形如 `cli_xxxxxxxx`）
   - `App Secret`

⚠️ Secret 只在这里能看全，存好；后面写进手机上的凭证文件（不要提交 git）。

## 2. 开权限

左侧 **权限管理**，搜索并开通以下 6 项：

| 权限 | 用途 |
|---|---|
| `im:message` | 收发消息（基础） |
| `im:message.p2p_msg:readonly` | 读私聊消息 |
| `im:message.group_msg` | 群聊消息 |
| `im:message.group_at_msg:readonly` | 群里 @机器人 的消息 |
| `im:resource` | 上传/下载文件图片（回传文件用） |
| `cardkit:card:write` | 流式卡片（AI 回复的进度卡片） |

漏一个的症状：多半是"机器人收不到消息"或"回传文件失败"。

## 3. 事件订阅（机器人收消息）

左侧 **事件与回调 → 事件订阅**：

1. 订阅方式选 **「使用长连接接收事件」**
2. 添加事件：**接收消息 `im.message.receive_v1`**

## 4. 回调订阅（卡片按钮）——最容易漏的一处！

**注意：回调订阅和事件订阅是两个不同的分区**，都在"事件与回调"菜单下。

左侧 **事件与回调 → 回调订阅**：

1. 订阅方式同样选 **「使用长连接接收事件」**
2. 添加回调：**卡片交互 `card.action.trigger`**

> 漏了这处：收消息正常，但**点 AI 回复里的任何按钮（审批按钮等）报错 200340**。

## 5. ⚠️ 保存长连接的顺序坑

**飞书在保存"长连接"配置时会实时检查该应用是否已有活跃的 WebSocket 连接。**
第一次配置时应用还没跑起来，必然报「**应用未建立长连接**」。

正确顺序：

```
先完成 docs/03，把桥接器在手机上跑起来（WS 已连上飞书）
        ↓
再回到本页，点保存「使用长连接接收事件」← 这次就能保存成功
```

卡死在这一步的（改了配置保存不上），99% 是这个原因：**先把桥接器跑起来**。

## 6. 发布版本

- 右上角 **版本管理与发布** → 创建版本 → 申请发布
- 试用状态：管理员自己确认即上线，无需企业审核
- **之后每改一次权限/回调，都要发一个新版本才生效**（容易忘）

## 7. 把机器人拉进对话

- **私聊**：在飞书里搜应用名，直接发消息即可
- **群聊**：群设置 → 群机器人 → 添加应用机器人；
  群里需要 **@机器人** 才触发（或按桥接器配置）

## 8. 机器人不回时的"甩锅"判定法

怀疑"是不是飞书侧问题"时，用 bot 自己的凭证读服务端消息历史，一刀切开责任方：

```bash
# 用 App ID/Secret 换 tenant_access_token（自己的凭证，自己手机上跑）
TOKEN=$(curl -s -X POST https://open.feishu.cn/open-apis/auth/v3/tenant_access_token/internal \
  -H 'content-type: application/json' \
  -d '{"app_id":"cli_你的ID","app_secret":"你的SECRET"}' | python3 -c 'import sys,json;print(json.load(sys.stdin)["tenant_access_token"])')

# 读最近 20 条（chat_id 从桥接器日志里找，形如 oc_xxx）
curl -s -H "Authorization: Bearer $TOKEN" \
  "https://open.feishu.cn/open-apis/im/v1/messages?container_id_type=chat&container_id=oc_你的chatid&page_size=20&sort_type=ByCreateTimeDesc"
```

| 服务端历史显示 | 结论 | 查谁 |
|---|---|---|
| 你的消息**都在**（含最新） | 发送正常 | 手机侧（桥接器/server） |
| 缺最新消息 | 根本没发出去 | 手机网络 / 飞书客户端 |
| 消息在，bot 回的是**错误卡片** | 手机侧故障 | 桥接器 / opencode server（见 06 排障） |

下一步 → [03-bridge.md](03-bridge.md)：装桥接器，把整条链路跑通。
