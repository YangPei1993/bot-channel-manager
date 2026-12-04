import { createWriteStream, readFileSync } from "node:fs";
import { createInterface } from "node:readline";

export const streamFlag = "BOT_CHANNEL_STREAM";

export function streamingEnabled(config) {
  const preference = config.streamingPreference;
  if (preference?.path && preference.channelID) {
    try {
      const workspace = JSON.parse(readFileSync(preference.path, "utf8"));
      const channel = workspace.channels.find(item => item.id?.toLowerCase() === preference.channelID);
      return channel?.replyStreaming === true;
    } catch {
      // 工作区暂时无法读取时继续使用启动时的设置。
    }
  }
  return config.streamingReplies === true;
}

export function jsonLines(input, onEvent) {
  const lines = createInterface({ input, crlfDelay: Infinity });
  lines.on("line", line => {
    if (line.length > 512_000) return;
    let event;
    try { event = JSON.parse(line); } catch { return; }
    onEvent(event);
  });
  return lines;
}

export function observePreview(child, source, update, includeProgress = false) {
  if (!update) return;
  if (source === "events") {
    jsonLines(child.stdio[3], event => {
      if (typeof event?.text === "string" && (includeProgress || event.progress !== true)) {
        update(event.text, event.progress === true);
      }
    });
    return;
  }
  let text = "";
  child.stdout.setEncoding("utf8").on("data", chunk => {
    if (text.length >= 24_000) return;
    text = (text + chunk).slice(0, 24_000);
    if (text.trim()) update(text);
  });
}

// 使用独立描述符传输正文快照，标准输出仍只保存最终回复。
export function outputPreview() {
  if (process.env[streamFlag] !== "1") return;
  const output = createWriteStream("", { fd: 3, autoClose: false });
  let enabled = true;
  output.on("error", () => { enabled = false; });
  return (text, progress = false) => {
    if (enabled && !output.writableNeedDrain && typeof text === "string" && text.trim()) {
      output.write(JSON.stringify({ text: text.slice(0, 24_000), progress }) + "\n");
    }
  };
}

export function streamingReply(sendPreview, sendFinal, interval = 850) {
  let next;
  let timer;
  let sending;
  let last = 0;
  let stopped = false;
  let unavailable = false;

  function schedule() {
    if (stopped || unavailable || timer || sending || next == null) return;
    timer = setTimeout(() => {
      timer = undefined;
      const text = next;
      next = undefined;
      last = Date.now();
      sending = Promise.resolve().then(() => sendPreview(text))
        .catch(() => { unavailable = true; }).finally(() => {
          sending = undefined;
          schedule();
        });
    }, Math.max(0, interval - (Date.now() - last)));
    timer.unref();
  }

  return {
    update(text) {
      if (typeof text !== "string" || !text.trim()) return;
      next = text;
      schedule();
    },
    async finish(text) {
      stopped = true;
      clearTimeout(timer);
      await sending;
      return sendFinal(text);
    },
    cancel() {
      stopped = true;
      clearTimeout(timer);
    }
  };
}
