import { splitText } from "./router.mjs";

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
    if (message.rawContentType !== "text" || message.raw?.sender?.sender_type !== "user" ||
        message.senderId === channel.botIdentity?.openId) return;
    const privateChat = message.chatType === "p2p";
    if (!privateChat && (message.chatType !== "group" || !message.mentionedBot)) return;
    accept({
      key: message.messageId,
      conversation: JSON.stringify([message.chatId, message.threadId ?? null]),
      user: message.senderId,
      private: privateChat,
      text: message.content,
      reply: async answer => {
        for (const chunk of splitText(answer)) {
          await channel.send(message.chatId, { text: chunk }, { replyTo: message.messageId });
        }
      }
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
