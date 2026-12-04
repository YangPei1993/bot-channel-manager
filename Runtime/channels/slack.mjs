import { downloadAttachment } from "./attachments.mjs";
import { splitText } from "./router.mjs";
import { streamingReply } from "./streaming.mjs";

export async function connectSlack(config, context, sdk, fetcher = fetch) {
  const { accept, signal, log, status } = context;
  const web = new sdk.WebClient(config.credentials.secret, { logLevel: "error", timeout: 12_000, retryConfig: { retries: 1 } });
  const socket = new sdk.SocketModeClient({ appToken: config.credentials.appToken, logLevel: "error" });

  function slackAttachments(files) {
    return (Array.isArray(files) ? files : []).filter(file => file?.id).map(file => ({
      name: file.name,
      size: file.size,
      load: async (downloadSignal, limit) => {
        const metadata = file.url_private_download || file.url_private ? file
          : (await web.files.info({ file: file.id })).file;
        if (!metadata || metadata.is_external || metadata.mode === "external" || metadata.filetype === "remote") {
          throw new Error("附件并非由 Slack 托管。");
        }
        const data = await downloadAttachment(metadata.url_private_download ?? metadata.url_private, {
          allowHost: host => host === "files.slack.com", signal: downloadSignal, limit, fetcher,
          headers: { Authorization: "Bearer " + config.credentials.secret }
        });
        return { ...data, name: metadata.name || data.name };
      }
    }));
  }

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
      if (event.bot_id || (event.subtype && event.subtype !== "file_share") || !event.user ||
          event.user === identity.user_id || !event.channel || !event.ts) return;
      const privateChat = event.channel_type === "im" || event.channel.startsWith("D");
      const marker = "<@" + identity.user_id + ">";
      const content = event.text ?? "";
      if (!privateChat && ((event.type !== "app_mention" && event.subtype !== "file_share") ||
          !content.includes(marker))) return;
      const attachments = slackAttachments(event.files);

      const thread = event.thread_ts ?? (privateChat ? null : event.ts);
      const reply = async (answer, replyThread = thread) => {
        for (const chunk of splitText(answer)) {
          await web.chat.postMessage({
            channel: event.channel, thread_ts: replyThread ?? undefined, text: chunk,
            mrkdwn: false, unfurl_links: false, unfurl_media: false
          });
        }
      };
      accept({
        key: workspace + ":" + event.channel + ":" + event.ts,
        conversation: JSON.stringify([event.channel, thread]),
        user: event.user,
        private: privateChat,
        text: content.replaceAll(marker, "").trim(),
        receivedText: content,
        attachments,
        reply,
        streaming: typeof web.chatStream !== "function" ? undefined : () => {
          let stream;
          let sent = "";
          const limit = 12_000;
          async function append(full) {
            if (!full.startsWith(sent)) return;
            const delta = full.slice(sent.length);
            if (!delta) return;
            stream ??= web.chatStream({
              channel: event.channel, thread_ts: thread ?? event.ts, buffer_size: 1,
              ...(privateChat ? {} : { recipient_team_id: event.user_team ?? workspace, recipient_user_id: event.user })
            });
            await stream.append({ markdown_text: delta });
            sent = full;
          }
          const updates = streamingReply(text => append(splitText(text, limit)[0]), async answer => {
            if (!stream) return reply(answer);
            const [first, ...remaining] = splitText(answer, limit);
            try {
              if (first.startsWith(sent)) {
                await append(first);
                await stream.stop();
              } else {
                await stream.stop();
                if (!stream.ts) throw new Error("Slack 未返回流式消息编号。");
                await web.chat.update({ channel: event.channel, ts: stream.ts, text: first, mrkdwn: false });
              }
            } catch {
              return reply(answer, thread ?? event.ts);
            }
            if (remaining.length) await reply(remaining.join(""), thread ?? event.ts);
          }, 1200);
          return { ...updates, cancel() { updates.cancel(); if (stream) void stream.stop().catch(() => {}); } };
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
