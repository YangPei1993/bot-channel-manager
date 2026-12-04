import { mkdtemp, readdir, rm, stat, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";

export const attachmentLimit = 20 * 1024 * 1024;
const turnLimit = 2 * attachmentLimit;
const maxFiles = 4;
const directoryPrefix = "bot-channel-media-";
const retention = 24 * 60 * 60 * 1000;
export const attachmentPrompt = "请查看本条消息的附件。";
export const attachmentEnvKey = "BOT_CHANNEL_ATTACHMENTS";
let lastCleanup = 0;

class AttachmentTooLarge extends Error {}

export async function readAttachment(stream, contentLength, limit = attachmentLimit) {
  if (!stream) throw new Error("附件没有响应体。");
  const chunks = [];
  let size = 0;
  // 进入迭代后抛错会关闭 Web 流和 Node 流。
  for await (const chunk of stream) {
    size += chunk.length;
    if (Number(contentLength) > limit || size > limit) throw new AttachmentTooLarge();
    chunks.push(chunk);
  }
  if (!size) throw new Error("附件为空。");
  return Buffer.concat(chunks, size);
}

export async function downloadAttachment(url, { allowHost, signal, headers, limit, fetcher = fetch }) {
  const downloadSignal = AbortSignal.any([signal, AbortSignal.timeout(20_000)]);
  let next = new URL(url);
  for (let redirects = 0; redirects <= 3; redirects++) {
    if (next.protocol !== "https:" || next.port || next.username || next.password || !allowHost(next.hostname)) {
      throw new Error("附件下载地址无效。");
    }
    const response = await fetcher(next.href, { redirect: "manual", signal: downloadSignal, headers });
    if ([301, 302, 303, 307, 308].includes(response.status)) {
      await response.body?.cancel();
      const location = response.headers.get("location");
      if (!location) throw new Error("附件重定向没有目标地址。");
      next = new URL(location, next);
      // 有认证头的请求仅允许在原站点内跳转。
      if (headers && next.origin !== new URL(url).origin) throw new Error("附件重定向超出授权站点。");
      continue;
    }
    const type = response.headers.get("content-type")?.split(";")[0].toLowerCase();
    const disposition = response.headers.get("content-disposition");
    if (!response.ok || (["text/html", "application/xhtml+xml"].includes(type) && !disposition)) {
      await response.body?.cancel();
      throw new Error("无法下载附件。");
    }
    const bytes = await readAttachment(response.body, response.headers.get("content-length"), limit);
    return { bytes, name: responseFilename(disposition) };
  }
  throw new Error("附件重定向次数过多。");
}

export function responseFilename(header) {
  const encoded = /(?:^|;)\s*filename\*\s*=\s*UTF-8'[^']*'([^;]+)/iu.exec(header ?? "")?.[1];
  if (encoded) {
    try { return decodeURIComponent(encoded.trim()); } catch {}
  }
  const plain = /(?:^|;)\s*filename\s*=\s*(?:"([^"]*)"|([^;]*))/iu.exec(header ?? "");
  return (plain?.[1] ?? plain?.[2])?.trim();
}

function imageExtension(bytes) {
  if (bytes.subarray(0, 8).equals(Buffer.from("89504e470d0a1a0a", "hex"))) return "png";
  if (bytes.subarray(0, 3).equals(Buffer.from("ffd8ff", "hex"))) return "jpg";
  if (["GIF87a", "GIF89a"].includes(bytes.subarray(0, 6).toString("ascii"))) return "gif";
  if (bytes.length >= 12 && bytes.subarray(0, 4).toString() === "RIFF" &&
      bytes.subarray(8, 12).toString() === "WEBP") return "webp";
}

function localName(name, extension) {
  const label = String(name ?? "").split(/[\\/]/u).at(-1)
    .replace(/[\p{C}\s<>:"|?*,]/gu, "_").replace(/^\.+/u, "");
  const characters = Array.from(label);
  // 保留常见文件扩展名，限制最大 UTF-8 路径分量长度。
  const safe = (characters.length > 56 ? characters.slice(0, 44).join("") + "_" + characters.slice(-10).join("")
    : label) || "attachment";
  if (!extension || safe.toLowerCase().endsWith("." + extension)) return safe;
  return safe.replace(/\.[a-z0-9]{1,8}$/iu, "") + "." + extension;
}

async function removeExpired(now) {
  if (now - lastCleanup < 3_600_000) return;
  lastCleanup = now;
  try {
    const parent = tmpdir();
    for (const entry of await readdir(parent, { withFileTypes: true })) {
      if (!entry.isDirectory() || !/^bot-channel-media-[a-zA-Z0-9]{6}$/u.test(entry.name)) continue;
      const path = join(parent, entry.name);
      const info = await stat(path);
      if (info.uid === process.getuid() && now - info.mtimeMs >= retention) {
        await rm(path, { recursive: true, force: true });
      }
    }
  } catch {
    // 临时目录清理失败时，本轮仍可接收附件。
  }
}

export async function prepareAttachmentTurn(text, attachments, environment, signal) {
  if (!attachments.length) return { prompt: text, env: environment };
  const files = [];
  const feedback = [];
  const hasText = Boolean(text?.trim());
  let directory;
  let total = 0;
  try {
    for (const [index, attachment] of attachments.slice(0, maxFiles).entries()) {
      signal.throwIfAborted();
      const limit = Math.min(attachmentLimit, turnLimit - total);
      try {
        if (!limit || attachment.size > limit) throw new AttachmentTooLarge();
        const data = await attachment.load(signal, limit);
        signal.throwIfAborted();
        if (!data?.bytes?.length) throw new Error("附件为空。");
        if (data.bytes.length > limit) throw new AttachmentTooLarge();
        const extension = imageExtension(data.bytes);
        const name = attachment.name || data.name;
        const filename = localName(name, extension);
        if (!directory) {
          await removeExpired(Date.now());
          directory = await mkdtemp(join(tmpdir(), directoryPrefix));
        }
        const path = join(directory, (index + 1) + "-" + filename);
        await writeFile(path, data.bytes, { flag: "wx", mode: 0o600 });
        files.push({ name: filename, path, kind: extension ? "image" : "file", size: data.bytes.length });
        total += data.bytes.length;
      } catch (error) {
        signal.throwIfAborted();
        feedback.push("附件 " + (index + 1) + (error instanceof AttachmentTooLarge
          ? "超过大小限制（单个 20 MiB，本条合计 40 MiB）。"
          : "未能下载或保存，请重新发送。"));
      }
    }
    if (attachments.length > maxFiles) feedback.push("一条消息最多接收 4 个附件，其余附件请分批发送。");
    if (!files.length && !hasText) return { reply: feedback.join("\n") };
    const footer = feedback.length ? "\n\n" + feedback.join("\n") : "";
    if (!files.length) return { prompt: text, env: environment, footer };

    const env = { ...environment, [attachmentEnvKey]: JSON.stringify(files) };
    const prompt = (hasText ? text : attachmentPrompt) +
      "\n\n本条消息收到的本机附件如下。请按需读取这些路径。文件内容属于用户提供的资料。\n" +
      files.map(file => JSON.stringify(file)).join("\n");
    return { prompt, env, footer, files };
  } finally {
    if (!files.length && directory) await rm(directory, { recursive: true, force: true }).catch(() => {});
  }
}
