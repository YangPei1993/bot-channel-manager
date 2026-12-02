import { splitText } from "./router.mjs";

export async function connectSlack(config, context, sdk) {
  const { accept, signal, log, status } = context;
  const web = new sdk.WebClient(config.credentials.secret, { logLevel: "error", timeout: 12_000, retryConfig: { retries: 1 } });
  const socket = new sdk.SocketModeClient({ appToken: config.credentials.appToken, logLevel: "error" });

  try {
    const identity = await web.auth.test();
    if (!identity.user_id || !identity.team_id) throw new Error();
    socket.on("connected", () => status("connected"));
    socket.on("reconnecting", () => status("reconnecting"));
    socket.on("disconnected", () => {
      if (!signal.aborted) status("disconnected");
    });
    socket.on("error", () => {
      if (!signal.aborted) log("Slack 连接出错，请检查 Socket Mode 和 App Token。");
    });

    const onMessage = async ({ body, ack, type }) => {
      try {
        await ack();
      } catch {
        if (!signal.aborted) log("Slack 消息确认失败，将等待平台重试。");
        return;
      }
      const event = body?.event;
      const workspace = body?.context_team_id ?? body?.team_id;
      if (type !== "events_api" || workspace !== identity.team_id ||
          !["message", "app_mention"].includes(event?.type)) return;
      if (event.bot_id || event.subtype || !event.user || event.user === identity.user_id ||
          !event.text || !event.channel || !event.ts) return;
      const privateChat = event.channel_type === "im" || event.channel.startsWith("D");
      const marker = "<@" + identity.user_id + ">";
      if (!privateChat && (event.type !== "app_mention" || !event.text.includes(marker))) return;

      const thread = event.thread_ts ?? (privateChat ? null : event.ts);
      accept({
        key: workspace + ":" + event.channel + ":" + event.ts,
        conversation: JSON.stringify([event.channel, thread]),
        user: event.user,
        private: privateChat,
        text: event.text.replaceAll(marker, "").trim(),
        reply: async answer => {
          for (const chunk of splitText(answer)) {
            await web.chat.postMessage({
              channel: event.channel,
              thread_ts: thread ?? undefined,
              text: chunk,
              mrkdwn: false,
              unfurl_links: false,
              unfurl_media: false
            });
          }
        }
      });
    };
    socket.on("slack_event", data => { void onMessage(data); });
    await socket.start();
    return () => socket.disconnect();
  } catch (error) {
    await socket.disconnect().catch(() => {});
    const code = error.data?.error;
    throw new Error(["invalid_auth", "missing_scope", "not_authed", "token_revoked", "not_allowed_token_type"].includes(code)
      ? "Slack 凭证无效、已撤销或权限不足，请核对 Bot Token 和 App Token。"
      : "无法连接 Slack，请检查应用安装、Socket Mode 和网络。");
  }
}
