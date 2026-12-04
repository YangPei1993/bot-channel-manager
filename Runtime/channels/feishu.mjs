import { addAbortSignal } from "node:stream";
import { readAttachment, responseFilename } from "./attachments.mjs";
import { splitText } from "./router.mjs";
import { streamingReply } from "./streaming.mjs";

function cardReply(channel, message, reply) {
  let pending;
  let complete = false;
  let wake;
  let card;
  const input = {
    markdown: async controller => {
      while (!complete || pending != null) {
        if (pending == null) await new Promise(resolve => { wake = resolve; });
        const text = pending;
        pending = undefined;
        if (text != null) await controller.setContent(text);
      }
    }
  };

  function publish(text) {
    pending = text;
    wake?.();
    wake = undefined;
  }

  const stream = streamingReply(text => {
    publish(text);
    card ??= channel.stream(message.chatId, input, { replyTo: message.messageId })
      .then(() => true, () => false);
  }, async answer => {
    if (!card) return reply(answer);
    complete = true;
    publish(answer);
    if (!await card) await reply(answer);
  });
  return { ...stream, cancel() { stream.cancel(); complete = true; wake?.(); } };
}

function feishuAttachments(channel, message) {
  return (message.resources ?? []).filter(resource => ["image", "file"].includes(resource.type) &&
    typeof resource.fileKey === "string" && /^[A-Za-z0-9_-]+$/u.test(resource.fileKey)).map(resource => ({
    name: resource.fileName,
    load: async (signal, limit) => {
      // 接收的附件属于原消息，使用消息资源接口下载。
      const result = await channel.rawClient.im.v1.messageResource.get({
        path: { message_id: message.messageId, file_key: resource.fileKey },
        params: { type: resource.type }
      });
      const stream = addAbortSignal(AbortSignal.any([signal, AbortSignal.timeout(20_000)]), result.getReadableStream());
      const bytes = await readAttachment(stream, result.headers?.["content-length"], limit);
      const disposition = result.headers?.["content-disposition"];
      if (!disposition && result.headers?.["content-type"]?.startsWith("application/json")) {
        let payload;
        try { payload = JSON.parse(bytes.toString("utf8")); } catch {}
        if (typeof payload?.code === "number" && payload.code >= 200_000 && typeof payload.msg === "string") {
          throw new Error("飞书未返回消息资源。");
        }
      }
      return { bytes, name: responseFilename(disposition) };
    }
  }));
}

export async function connectFeishu(config, context, sdk) {
  const { signal, accept, log, status } = context;
  const channel = sdk.createLarkChannel({
    appId: config.credentials.id,
    appSecret: config.credentials.secret,
    domain: sdk.Domain.Feishu,
    loggerLevel: sdk.LoggerLevel.fatal,
    includeRawEvent: true,
    policy: { requireMention: true, dmMode: "open", respondToMentionAll: false }
  });

  channel.on("reconnecting", () => status("reconnecting"));
  channel.on("reconnected", () => status("connected"));
  channel.on("error", () => log("飞书消息处理失败，请检查应用的消息事件订阅。"));
  channel.on("message", message => {
    if (!["text", "post", "image", "file"].includes(message.rawContentType) || message.raw?.sender?.sender_type !== "user" ||
        message.senderId === channel.botIdentity?.openId) return;
    const privateChat = message.chatType === "p2p";
    if (!privateChat && (message.chatType !== "group" || !message.mentionedBot)) return;
    const reply = async answer => {
      for (const chunk of splitText(answer)) {
        await channel.send(message.chatId, { text: chunk }, { replyTo: message.messageId });
      }
    };
    accept({
      key: message.messageId,
      conversation: JSON.stringify([message.chatId, message.threadId ?? null]),
      user: message.senderId,
      private: privateChat,
      text: ["image", "file"].includes(message.rawContentType) ? "" : message.content,
      attachments: feishuAttachments(channel, message),
      reply,
      streaming: typeof channel.stream === "function" ? () => cardReply(channel, message, reply) : undefined
    });
  });

  try {
    await channel.connect();
    if (!signal.aborted) status("connected");
    return () => channel.disconnect();
  } catch (error) {
    await channel.disconnect().catch(() => {});
    throw new Error(error.code === "permission_denied"
      ? "飞书应用凭证无效或权限不足。"
      : "无法连接飞书，请检查应用凭证、长连接事件配置和网络。");
  }
}
