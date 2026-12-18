<div align="center">
  <img src="docs/images/app-icon.png" width="96" height="96" alt="机器人渠道管理图标">
  <h1>机器人渠道管理</h1>
  <p>把个人微信、企业微信、飞书、Telegram 和 Slack 的对话接到你自己的 AI。</p>
  <p>macOS · SwiftUI · 1.10.1 · MIT</p>
</div>

在同一个 macOS 窗口里选平台、绑定 AI、设置访问权限并查看连接状态。可以让企业微信连接 OpenMausBot，让 Telegram 使用 Codex，也可以把消息交给自己的命令行程序。

![1.5 连接控制台演示，展示渠道状态、访问权限和已绑定的 AI 后端](docs/images/overview.png)

## 快速开始

需要 **macOS 14 或更高版本**、**Swift 6**（例如 Xcode 16 的命令行工具）和 **Node.js 24 或更高版本**，并可在终端使用 `npm`。

```bash
git clone https://github.com/YangPei1993/bot-channel-manager.git
cd bot-channel-manager
./script/install.sh
```

脚本按锁定版本安装 Node 依赖，构建并打开 `~/Applications/WeComBotManager.app`。随后可以从访达打开「机器人渠道管理」。

1. 在总览点击「新建后端」，或从侧栏选择已有的 AI 后端。使用 OpenMausBot 时，选择已有机器人或频道，并在 OpenMausBot 里批准「授权发消息」。Codex 使用本机 CLI 的登录状态。
2. 点击「添加渠道」选择平台，绑定后端并填入平台凭证。
3. 在「访问权限」里选调用范围，点击「保存」和「启动渠道」。状态变为「已连接」后，用平台客户端发一条文字消息测试回复。

## 渠道配置

| 渠道 | 本工具所需凭证 | 平台侧设置 |
| --- | --- | --- |
| 企业微信 | Bot ID、Secret | 使用智能机器人的 API 长连接。也可在本工具中扫码新建。[企微智能机器人 SDK](https://github.com/WecomTeam/aibot-node-sdk) |
| 个人微信 | iLink Bot ID、Token | 在应用内使用本人微信扫码绑定 ClawBot，按手机提示完成授权或验证码。支持私聊、输入状态与附件。[腾讯 iLink 协议](https://github.com/Tencent/openclaw-weixin/blob/main/docs/protocol.md) |
| 飞书 | App ID、App Secret | 启用应用机器人，通过长连接订阅 `im.message.receive_v1`。授予接收私聊和群聊提及、以应用身份发消息的权限，然后发布版本。[飞书长连接配置](https://open.feishu.cn/document/server-docs/event-subscription-guide/event-subscription-configure-/encrypt-key-encryption-configuration-case) |
| Telegram | Bot Token | 在 BotFather 创建机器人。本工具使用 `getUpdates` 长轮询，同一个机器人需停用已有 Webhook 或其他轮询接收端。[Telegram Bot API](https://core.telegram.org/bots/api#getupdates) |
| Slack | Bot Token（`xoxb-`）、App Token（`xapp-`） | 启用 Socket Mode，给 App Token 授予 `connections:write`，给 Bot 授予 `chat:write`、`im:history`、`app_mentions:read`。订阅 `app_mention` 和 `message.im`，安装应用到工作区。要支持私聊，在 App Home 启用消息标签。[Slack Socket Mode](https://docs.slack.dev/apis/events-api/using-socket-mode/) |

飞书、Telegram 和 Slack 支持私聊及群内 `@机器人` 的文字消息。Telegram 还支持回复机器人的消息，Slack 的群聊回复留在原线程。校验配置会检查凭证格式、依赖和后端参数，实际收发请通过平台客户端验证。

个人微信通过官方 iLink HTTP 接口长轮询收取消息，回复发送给原私聊用户。新建渠道的白名单为空时，扫码绑定会自动加入绑定者的用户 ID。个人微信目前接入私聊，群聊需要等待平台开放相应能力。

### 个人微信快速接入

1. 点击「添加渠道 → 个人微信」，从「绑定 AI 后端」选择 Codex、OpenMausBot 或其他已配置的后端。
2. 点击「扫码绑定」，选择「绑定本人」并获取二维码，使用自己的手机微信扫码确认。若微信要求数字验证码，在绑定窗口输入手机显示的数字即可。
3. 绑定成功后，程序自动填入 Bot ID 和 Token。核对访问权限，点击「保存」和「启动渠道」，等待状态变为「已连接」。
4. 打开手机微信的 ClawBot 私聊，发送文字或附件。在应用的「请求记录」查看收到的消息、机器人回复、会话和执行状态。

登录信息及消息轮询游标保存在本机应用数据目录。个人微信登录失效时可以停止渠道并重新扫码绑定。同一个机器人应保留一个消息接收端。启用流式回复后，微信会以多条消息逐段发送正文。

### 为好友绑定个人微信

1. 为每位好友新增一个「个人微信」渠道，选择要共享的 AI 后端。
2. 点击「扫码绑定」，选择「绑定好友」并获取二维码。先用你本人已完成微信支付实名验证的微信扫描实名授权码。
3. 授权通过后界面会显示好友绑定码。点击「复制好友绑定码」，将图片发给好友，由好友使用自己的微信扫码确认。若要求数字验证码，将好友手机显示的数字输入绑定窗口。
4. 绑定成功后，在新渠道确认访问权限并启动。好友可以在其自己的微信 ClawBot 私聊中发送消息，按渠道维护独立会话和请求记录。

多个好友可以各自绑定微信账号，并选择同一个 AI 后端。新增渠道的空白白名单会在绑定后自动加入扫码者的用户 ID。

[腾讯官方他人绑定说明](https://github.com/Tencent/openclaw-weixin/blob/main/docs/release-notes-bot-realname-auth_zh_CN.md)

## 图片和文件

个人微信、企业微信、飞书、Telegram 和 Slack 可接收用户发送的图片、文件及同条消息里的文字。个人微信也会接收语音转写、语音附件及视频。私聊可直接发送附件。群聊需要在包含附件的消息中按平台规则提及机器人。Telegram 也可通过回复机器人的消息提交附件。飞书应用需具备[读取消息资源的权限](https://open.feishu.cn/document/server-docs/im-v1/message/get-2)。Slack 需要为机器人添加 `files:read`，并重新安装应用以授权，支持 [Slack 托管的文件](https://docs.slack.dev/messaging/working-with-files/#downloading-files)。

企业微信支持引用图片或文件后提问。若群里单发文件时平台未推送给机器人，可以引用该文件并 `@机器人`，或直接发到私聊。

- Codex 原生接收 PNG、JPEG、GIF 和 WebP 图片。其他文件通过本机路径交给 AI 读取。
- OpenMausBot 和其他预设也接收本机附件路径，读取能力取决于后端能否访问本机文件。自定义 CLI 可从 `BOT_CHANNEL_ATTACHMENTS` 读取附件清单，每项包含 `name`、`path`、`kind` 和 `size`（字节）。
- 每条消息可处理 4 个附件，单个最多 20 MiB，合计最多 40 MiB，并受渠道自身限制。附件下载到系统临时目录。后续处理附件时会定期清理超过 24 小时的缓存。

## 权限与暂停提示

| 权限 | 收到消息后的行为 |
| --- | --- |
| 所有用户 | 任何能给当前渠道机器人发消息的用户都能调用绑定的 AI。 |
| 指定白名单 | 只有名单中的用户可以调用 AI。用户可先私聊机器人获取自己的白名单 ID。旧配置沿用已有名单。 |
| 暂停 AI | 渠道保持在线，按原会话发送固定提示，不启动 AI 后端。可以填写多行「自动回复提示语」，留空时使用默认文本。 |

例如，维护时设置「机器人正在维护，请稍后再试。紧急事项请联系值班同事。」保存后重新启动当前渠道即可生效。

## 会话上下文

内置 AI 后端会延续同一聊天的上下文。不同渠道、聊天和平台提供的独立话题各自维护会话，重启应用后可继续使用。会话关联从升级后的第一条新消息开始建立。

- 在「渠道 → 会话」设置「闲置过期时间（小时）」，保存后重启该渠道。默认是 **24 小时**，达到设定时长后，下一条消息会自动新开会话。
- 设为 **0** 可关闭自动过期。单独发送 `/new` 会重置当前聊天，下一条消息从新会话开始。企微会直接发出重置确认。企微群里可以在同一条消息中发送 `@机器人 /new`。Telegram 群里也可用 `/new@机器人用户名`。

![1.5 渠道配置演示，展示访问权限、停用提示和会话过期设置](docs/images/channel-settings.png)

## 渠道提示词

在渠道详情的「渠道提示词」填写 Markdown，或导入现有的 `.md` 文件。可用它给渠道绑定的 AI 定义角色、行为规则和回复格式。同一个 AI 后端绑定到多个渠道时，每个渠道使用自己的提示词。

保存后重新启动该渠道即可生效。内置后端在新会话的首轮，或提示词变更后的首轮携带该配置，续聊继续使用会话历史。发送 `/new` 或闲置过期后，下次对话重新携带提示词。

自定义 CLI 每轮接收完整提示词，便于无会话记忆的脚本使用。文件和命令等工具权限由所选后端的运行模式控制。

## 流式回复

在渠道详情切换「流式回复」。该选项按渠道自动保存，默认关闭，从下一条请求开始生效。开启后，企业微信更新原回复，飞书使用流式卡片，Slack 在原线程内更新消息。Telegram 私聊使用草稿预览，群聊更新同一条回复。渠道不支持预览或预览失败时，会尝试发送完整回复。

个人微信在处理请求时显示输入状态。开启流式后，通过多条文本消息陆续发送已生成的内容，并在任务完成后发送剩余正文。

企微在开始处理消息时显示等待动画。关闭流式回复后，等任务完成再一次显示正文。
企微渠道开启流式回复时，Codex 在处理期间生成的进度说明也会显示在回复气泡里，正式答案开始后更新为正文。
长任务临近企微桥接的 5 分钟流式窗口时，应用会提前收尾原气泡，任务完成后再另发完整回复。

Codex 通过本机 app-server 转发正文增量，并使用渠道设置的执行权限。OpenMausBot 读取当前任务会话的实时正文事件，Claude Code、Gemini CLI 和 OpenCode 使用各自的结构化输出，自定义 CLI 使用它的标准输出。Cursor Agent 和只提供完整回复的后端，在生成完成后发送结果。

## AI 后端

打开左侧的「本机 CLI」可以查看检测结果、版本和路径。应用启动时会检测常见的 Homebrew、npm 和用户目录安装，也可手动重新检测。安装按钮使用厂商的 npm 包，安装在本工具的用户目录。完成安装后，按界面给出的命令在终端登录，再把 CLI 添加为机器人并绑定渠道。

- **OpenMausBot** 复用应用里已配置的机器人或频道，接续当前聊天对应的任务会话。
- **Codex** 可填写可执行文件、模型和工作目录。渠道详情里的「Codex 执行权限」默认为只读沙箱，也可选完整访问。完整访问适用于流式和普通回复，以本机账号权限运行，审批策略为 `never`。保存后重新启动该渠道生效。
- **Claude Code、Gemini CLI、OpenCode** 支持检测和安装，使用各自 CLI 的登录状态与计划模式。
- **Cursor Agent** 支持自动检测，缺失时可打开官方安装说明。预设使用 Ask 模式。
- **自定义 CLI** 每行填写一个命令参数。消息可以走标准输入，或通过参数中的 `{prompt}` 传入。程序可读取环境变量 `BOT_CHANNEL_SESSION_KEY` 来关联自己的上下文，标准输出用作回复。

选用 CLI 背后的工作目录后，如厂商要求信任目录，请先在终端进入该目录并交互确认。OpenCode 需先在终端配置模型提供方。Gemini CLI 若提示客户端与账号验证方式不兼容，可按官方指南升级客户端或改用受支持的验证方式。

```mermaid
flowchart LR
    Message[个人微信 / 企业微信 / 飞书 / Telegram / Slack] --> Channel[渠道连接]
    Channel --> Policy{访问权限}
    Policy -->|允许调用| Session[续接或新开当前聊天会话]
    Session --> Backend[OpenMausBot / Codex / 自定义 CLI]
    Policy -->|停止 AI| Notice[自定义提示语]
    Backend --> Reply[回复原会话]
    Notice --> Reply
```

## 请求记录

从侧栏打开「请求记录」，默认按会话查看。会话按最近活动排序，汇总消息数、执行成功、执行失败和发送失败。选中会话可按时间顺序查看消息、附件名称和机器人回复。时间、结果和内容搜索用于查找会话，汇总与详情包含该会话在保留期内的全部消息。发送 `/new` 或达到闲置过期时间后，后续消息出现在新的会话。

切换「按请求」可查看单条请求的用户和聊天标识、会话编号及执行耗时。白名单拦截等未关联会话的请求也可在此查看。单条请求可以跳转到对应的完整会话。

后端执行结果与回复发送状态分别记录。权限拦截、重开会话和纯附件下载失败等也有各自的状态。企微流式回复显示「已提交企微连接」。白名单拦截和暂停时保留请求状态与机器人提示，省略收到的正文。附件记录文件名，消息和回复各最多保留约 3.2 万字符。

请求记录保存在本机应用数据目录的 `requests/history.sqlite`。渠道启动或处理新消息时会清理超过 30 天的记录。可在渠道详情关闭「记录请求和回复」，保存后重启该渠道。历史从启用后收到的新消息开始积累。

## 本地数据与开发

关闭主窗口后，已启动的渠道会继续运行，点击程序坞图标即可重新打开。退出应用会停止由它管理的桥接进程。

渠道配置和凭证保存在 `~/Library/Application Support/WeComBotManager/workspace.json`，文件权限为 `0600`。同目录下的 `sessions/` 保存会话关联。OpenMausBot 的聊天授权由其 CLI 保存在 macOS 钥匙串。README 截图使用单独的演示工作区。

```bash
swift build
swift test
./script/build_and_run.sh
BOT_CHANNEL_MODULE_ROOT="$HOME/Library/Application Support/WeComBotManager/runtime/node_modules" \
  node --test Tests/*.test.mjs
```

测试覆盖权限判断、停用回复、会话隔离和闲置过期、`/new`、各平台的消息路由与附件下载，以及企微通用适配器的回环收发。个人微信测试覆盖本人扫码、好友实名授权、授权被拒绝与凭证失效、验证码流程、iLink 消息轮询、消息游标持久化、媒体解密、输入状态和分段回复。

本项目采用 [MIT 许可证](LICENSE)。运行时依赖遵循各自的许可证。
