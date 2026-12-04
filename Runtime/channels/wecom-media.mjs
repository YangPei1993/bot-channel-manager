import { createDecipheriv } from "node:crypto";
import { downloadAttachment } from "./attachments.mjs";

function wecomHost(host) {
  // 智能机器人也通过企微的腾讯云存储桶发放临时下载链接。
  if (/^ww-aibot-(?:img|file)-1258476243\.cos\.[a-z0-9-]+\.myqcloud\.com$/u.test(host)) return true;
  return ["work.weixin.qq.com", "wework.qpic.cn", "wework.qlogo.cn", "qyapi.weixin.qq.com"].some(
    domain => host === domain || host.endsWith("." + domain));
}

function decrypt(bytes, rawKey) {
  const key = /^[a-f0-9]{64}$/iu.test(rawKey)
    ? Buffer.from(rawKey, "hex") : Buffer.from(rawKey, "base64");
  if (key.length !== 32) throw new Error("企微附件密钥无效。");
  const cipher = createDecipheriv("aes-256-cbc", key, key.subarray(0, 16));
  cipher.setAutoPadding(false);
  const decoded = Buffer.concat([cipher.update(bytes), cipher.final()]);
  const padding = decoded.at(-1);
  if (!padding || padding > 32 || !decoded.subarray(-padding).equals(Buffer.alloc(padding, padding))) {
    throw new Error("企微附件解密失败。");
  }
  return decoded.subarray(0, -padding);
}

export function wecomAttachments(body, fetcher = fetch) {
  const items = [body, body.quote].flatMap(message => message?.msgtype === "mixed" &&
    Array.isArray(message.mixed?.msg_item) ? message.mixed.msg_item : [message]);
  const urls = new Set();
  return items.filter(item => {
    if (!["image", "file"].includes(item?.msgtype)) return false;
    const url = item[item.msgtype]?.url;
    if (url == null) return true;
    if (urls.has(url)) return false;
    urls.add(url);
    return true;
  }).map(item => {
    const media = item[item.msgtype];
    return {
      name: media?.filename ?? media?.file_name,
      load: async (signal, limit) => {
        if (typeof media?.url !== "string" || (media.aeskey != null && typeof media.aeskey !== "string")) {
          throw new Error("企微附件信息不完整。");
        }
        const data = await downloadAttachment(media.url, {
          allowHost: wecomHost, signal, limit: limit + (media.aeskey ? 32 : 0), fetcher
        });
        if (media.aeskey) data.bytes = decrypt(data.bytes, media.aeskey);
        return data;
      }
    };
  });
}
