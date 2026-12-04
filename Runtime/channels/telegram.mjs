import { setTimeout as delay } from "node:timers/promises";
import { downloadAttachment } from "./attachments.mjs";
import { splitText } from "./router.mjs";

class TelegramError extends Error {
  constructor(code, retryAfter) {
    super("Telegram API 调用失败");
    this.code = code;
    this.retryAfter = retryAfter;
  }
}

export async function runTelegram(config, context, fetchAPI = fetch) {
  const { signal, accept, log, status } = context;
  const origin = "https://api.telegram.org/bot" + config.credentials.secret + "/";

  async function api(method, data, timeout = 12_000) {
    const response = await fetchAPI(origin + method, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify(data),
      signal: AbortSignal.any([signal, AbortSignal.timeout(timeout)])
    });
    const result = await response.json().catch(() => ({}));
    if (!response.ok || !result.ok) {
      throw new TelegramError(result.error_code ?? response.status, result.parameters?.retry_after);
    }
    return result.result;
  }

  function attachmentsFor(message) {
    const photo = message.photo?.at(-1);
    const file = message.document ?? photo;
    if (!file?.file_id) return [];
    return [{
      name: file.file_name,
      size: file.file_size,
      load: async (downloadSignal, limit) => {
        const result = await api("getFile", { file_id: file.file_id });
        const parts = result?.file_path?.split("/");
        if (!parts?.length || parts.some(part => !part || part === "." || part === "..")) {
          throw new Error("Telegram 未返回可用的文件路径。");
        }
        const url = "https://api.telegram.org/file/bot" + config.credentials.secret + "/" +
          parts.map(encodeURIComponent).join("/");
        const data = await downloadAttachment(url, {
          allowHost: host => host === "api.telegram.org", signal: downloadSignal, limit, fetcher: fetchAPI
        });
        return { ...data, name: data.name ?? parts.at(-1) };
      }
    }];
  }

  let bot;
  try {
    bot = await api("getMe", {});
    if (!bot?.id || !/^[a-zA-Z0-9_]+$/.test(bot.username ?? "")) throw new Error();
  } catch (error) {
    if (signal.aborted) return;
    throw new Error(error.code === 401 ? "Telegram Bot Token 无效。" : "无法读取 Telegram 机器人，请检查网络和 Bot Token。");
  }

  const mention = new RegExp("(?:^|[^a-z0-9_])@" + bot.username + "(?![a-z0-9_])", "gi");
  let offset;
  let online = false;
  let failures = 0;

  while (!signal.aborted) {
    try {
      const updates = await api("getUpdates", { offset, timeout: 25, allowed_updates: ["message"] }, 36_000);
      if (!Array.isArray(updates)) throw new Error();
      if (!online) status("connected");
      online = true;
      failures = 0;
      for (const update of updates) {
        if (!Number.isSafeInteger(update.update_id)) continue;
        offset = Math.max(update.update_id + 1, offset ?? 0);
        const message = update.message;
        if (!message?.from || message.from.is_bot || !message.chat?.id) continue;
        const privateChat = message.chat.type === "private";
        const isGroup = ["group", "supergroup"].includes(message.chat.type);
        if (!privateChat && !isGroup) continue;
        const attachments = attachmentsFor(message);
        const content = message.text ?? message.caption ?? "";
        if (!content.trim() && !attachments.length) continue;
        const reset = !attachments.length && content.trim().toLowerCase() === "/new@" + bot.username.toLowerCase();
        const addressed = reset || content.search(mention) !== -1 || message.reply_to_message?.from?.id === bot.id;
        if (!privateChat && !addressed) continue;
        const text = reset ? "/new" : content.replaceAll(mention, value => value.startsWith("@") ? "" : value[0]).trim();
        accept({
          key: String(update.update_id),
          conversation: JSON.stringify([message.chat.id, message.is_topic_message ? message.message_thread_id : null]),
          user: String(message.from.id),
          private: privateChat,
          text,
          receivedText: content,
          attachments,
          reply: async answer => {
            for (const chunk of splitText(answer)) {
              await api("sendMessage", {
                chat_id: message.chat.id,
                message_thread_id: message.is_topic_message ? message.message_thread_id : undefined,
                text: chunk,
                reply_parameters: { message_id: message.message_id, allow_sending_without_reply: true }
              });
            }
          }
        });
      }
    } catch (error) {
      if (signal.aborted) return;
      if (error.code === 409) throw new Error("Telegram 机器人已配置 Webhook，或已有另一个轮询接收端。");
      if (error.code === 401) throw new Error("Telegram Bot Token 无效或已撤销。");
      if (online || failures === 0) {
        status("reconnecting");
        log("Telegram 暂时无法接收消息，正在重试。");
      }
      online = false;
      failures += 1;
      const seconds = Math.max(error.retryAfter ?? 0, Math.min(2 ** Math.min(failures, 5), 30));
      await delay(seconds * 1000, undefined, { signal }).catch(() => {});
    }
  }
}
