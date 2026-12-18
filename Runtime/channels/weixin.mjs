import { createDecipheriv, createHash } from "node:crypto";
import { readFile, mkdir, writeFile, rename, rm } from "node:fs/promises";
import { join } from "node:path";
import { setTimeout as delay } from "node:timers/promises";
import { downloadAttachment } from "./attachments.mjs";
import { splitText } from "./router.mjs";
import { streamingReply } from "./streaming.mjs";
import { createWeixinAPI, newWeixinMessage } from "./weixin-api.mjs";

function mediaKey(value, image) {
  if (value == null || value === "") {
    if (image) return null;
    throw new Error("微信附件缺少解密密钥。");
  }
  const decoded = /^[0-9a-f]{32}$/iu.test(value) ? Buffer.from(value, "hex") : Buffer.from(value, "base64");
  if (decoded.length === 16) return decoded;
  if (decoded.length === 32 && /^[0-9a-f]{32}$/iu.test(decoded.toString("utf8"))) return Buffer.from(decoded.toString("utf8"), "hex");
  throw new Error("微信附件解密密钥无效。");
}

function attachmentFor(item, fetcher) {
  const kind = { 2: "image_item", 3: "voice_item", 4: "file_item", 5: "video_item" }[item.type];
  if (!kind) return;
  const media = item[kind];
  if (!media?.media) return;
  const image = item.type === 2;
  return {
    name: media.file_name || (item.type === 3 ? "语音.silk" : item.type === 5 ? "视频.mp4" : undefined),
    size: media.len != null ? Number(media.len) : undefined,
    load: async (signal, limit) => {
      const reference = media.media;
      const url = reference.full_url || (reference.encrypt_query_param
        ? "https://novac2c.cdn.weixin.qq.com/c2c/download?encrypted_query_param=" +
          encodeURIComponent(reference.encrypt_query_param) : "");
      const key = mediaKey((image && media.aeskey) || reference.aes_key, image);
      const data = await downloadAttachment(url, {
        allowHost: host => host.endsWith(".cdn.weixin.qq.com"),
        signal, limit: limit + (key ? 16 : 0), fetcher
      });
      if (!key) return data;
      const decoder = createDecipheriv("aes-128-ecb", key, null);
      return { ...data, bytes: Buffer.concat([decoder.update(data.bytes), decoder.final()]) };
    }
  };
}

export function weixinMessage(message, fetcher) {
  if (message.message_type !== 1 || message.group_id || typeof message.from_user_id !== "string" ||
      !message.from_user_id.endsWith("@im.wechat")) return;
  const items = Array.isArray(message.item_list) ? message.item_list : [];
  const text = items.map(item => item.type === 1 ? item.text_item?.text : item.type === 3 ? item.voice_item?.text : "")
    .filter(value => typeof value === "string" && value.trim()).join("\n");
  const attachments = items.map(item => attachmentFor(item, fetcher)).filter(Boolean);
  if (!text.trim() && !attachments.length) return;
  const identity = message.client_id || message.message_id || message.seq;
  if (identity == null) return;
  return {
    key: JSON.stringify([message.from_user_id, identity]), conversation: message.from_user_id,
    user: message.from_user_id, private: true, text, attachments
  };
}

async function cursorStore(config) {
  const directory = config.weixinStateDirectory;
  const id = createHash("sha256").update(config.credentials.id).digest("hex");
  const path = join(directory, id + ".json");
  let cursor = "";
  try {
    const value = JSON.parse(await readFile(path, "utf8"));
    if (typeof value === "string") cursor = value;
  } catch (error) {
    if (error.code !== "ENOENT") throw new Error("无法读取个人微信消息游标。");
  }
  return {
    get value() { return cursor; },
    async save(next) {
      if (typeof next !== "string" || next === cursor) return;
      const temp = path + "." + process.pid + ".tmp";
      try {
        await mkdir(directory, { recursive: true, mode: 0o700 });
        await writeFile(temp, JSON.stringify(next), { mode: 0o600 });
        await rename(temp, path);
        cursor = next;
      } finally {
        await rm(temp, { force: true }).catch(() => {});
      }
    }
  };
}

function typingStatus(api, user, token, signal) {
  const controller = new AbortController();
  const combined = AbortSignal.any([controller.signal, signal]);
  let ticket;
  const task = (async () => {
    try {
      const config = await api("getconfig", { requestSignal: combined, body: { ilink_user_id: user, context_token: token } });
      ticket = config.typing_ticket;
      while (ticket && !combined.aborted) {
        await api("sendtyping", { requestSignal: combined, body: { ilink_user_id: user, typing_ticket: ticket, status: 1 } });
        await delay(4500, undefined, { signal: combined });
      }
    } catch {}
  })();
  return async () => {
    controller.abort();
    await task;
    if (ticket && !signal.aborted) {
      await api("sendtyping", { body: { ilink_user_id: user, typing_ticket: ticket, status: 2 } }).catch(() => {});
    }
  };
}

export async function runWeixin(config, context, fetcher = fetch) {
  const { signal, accept, log, status } = context;
  const api = createWeixinAPI({ origin: config.credentials.baseURL, token: config.credentials.secret, signal, fetcher });
  const cursor = await cursorStore(config);
  let pollingTimeout = 35_000;
  let failures = 0;
  let online = false;

  await api("msg/notifystart", { body: {} }).catch(() => {});
  try {
    while (!signal.aborted) {
      try {
        const updates = await api("getupdates", { body: { get_updates_buf: cursor.value }, timeout: pollingTimeout + 5000 });
        if (updates.msgs != null && !Array.isArray(updates.msgs)) throw new Error("微信消息接口返回格式无效。");
        if (!online) status("connected");
        online = true;
        failures = 0;
        if (Number.isFinite(updates.longpolling_timeout_ms)) pollingTimeout = Math.min(60_000, Math.max(1000, updates.longpolling_timeout_ms));
        for (const message of updates.msgs ?? []) {
          const event = weixinMessage(message, fetcher);
          if (!event) continue;
          const send = text => api("sendmessage", { body: newWeixinMessage(event.user, message.context_token, text) });
          const reply = async answer => {
            for (const chunk of splitText(answer, 2000)) if (chunk.trim()) await send(chunk);
          };
          accept({
            ...event,
            onStart: () => typingStatus(api, event.user, message.context_token, signal),
            reply,
            streaming: () => {
              let sent = "";
              return streamingReply(async text => {
                text = text.trimStart();
                if (!text.startsWith(sent)) return;
                const remaining = text.slice(sent.length);
                if (remaining.length < 200 && !/[。！？\n]$/u.test(remaining)) return;
                for (const chunk of splitText(remaining, 2000)) {
                  if (chunk.trim()) await send(chunk);
                  sent += chunk;
                }
              }, answer => reply(answer.startsWith(sent) ? answer.slice(sent.length) : answer), 3000);
            }
          });
        }
        await cursor.save(updates.get_updates_buf);
      } catch (error) {
        if (signal.aborted) break;
        if (error.code === -14) throw new Error("微信要求暂停该登录会话，请稍后重新连接或重新扫码。");
        if ([401, 403].includes(error.code)) throw new Error("个人微信登录已失效，请重新扫码。");
        if (error.name === "TimeoutError") continue;
        if (online || failures === 0) {
          status("reconnecting");
          log("个人微信消息接收暂时不可用，正在重试。");
        }
        online = false;
        failures++;
        await delay(Math.min(30_000, 1000 * 2 ** Math.min(failures, 5)), undefined, { signal }).catch(() => {});
      }
    }
  } finally {
    if (signal.aborted) {
      const shutdownAPI = createWeixinAPI({ origin: config.credentials.baseURL, token: config.credentials.secret,
        signal: AbortSignal.timeout(1500), fetcher });
      await shutdownAPI("msg/notifystop", { body: {} }).catch(() => {});
    }
  }
}
