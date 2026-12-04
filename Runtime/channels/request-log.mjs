import { randomUUID } from "node:crypto";
import { closeSync, lstatSync, mkdirSync, openSync } from "node:fs";
import { dirname } from "node:path";
import { DatabaseSync } from "node:sqlite";

const retentionMs = 30 * 24 * 60 * 60 * 1000;

export let wecomRequestLog;

export function configureWecomRequestLog(settings, credentials) {
  wecomRequestLog = openRequestLog(settings, credentials);
}

export function backendFailure(error) {
  if (error?.name === "TimeoutError" || error?.cause?.name === "TimeoutError" ||
      /^command timed out after \d+ms$/u.test(error?.message ?? "")) return "timeout";
  if (error?.name === "AbortError") return "interrupted";
  return "failed";
}

export function openRequestLog(settings, credentials = [], warn = console.error) {
  if (!settings?.path || !settings.channelId) return;
  const secrets = credentials.filter(value => typeof value === "string" && value.length);
  let db;
  let reported = false;
  function report() {
    if (reported) return;
    reported = true;
    warn("无法保存本机请求记录，请检查应用数据目录和磁盘空间。");
  }

  function write(action) {
    try { return action(); } catch { report(); }
  }

  function clean(value, limit = 32_000) {
    let text = String(value ?? "");
    for (const secret of secrets) text = text.replaceAll(secret, "[已隐藏]");
    return text.length <= limit ? text : text.slice(0, limit) + "\n[已截断]";
  }

  try {
    mkdirSync(dirname(settings.path), { recursive: true, mode: 0o700 });
    try {
      closeSync(openSync(settings.path, "wx", 0o600));
    } catch (error) {
      if (error.code !== "EEXIST") throw error;
    }
    const info = lstatSync(settings.path);
    if (!info.isFile() || info.uid !== process.getuid() || (info.mode & 0o077)) {
      throw new Error("请求记录文件权限不正确。");
    }
    db = new DatabaseSync(settings.path, { timeout: 1500 });
    db.exec(`PRAGMA journal_mode = WAL;
      PRAGMA secure_delete = ON;
      CREATE TABLE IF NOT EXISTS requests (
        id TEXT PRIMARY KEY, channel_id TEXT NOT NULL, channel_name TEXT NOT NULL,
        platform TEXT NOT NULL, backend_name TEXT NOT NULL, user_id TEXT NOT NULL,
        chat_id TEXT NOT NULL, session_id TEXT, received_at INTEGER NOT NULL,
        input TEXT, attachments TEXT NOT NULL, reply TEXT,
        backend_status TEXT NOT NULL, delivery_status TEXT NOT NULL,
        backend_started_at INTEGER, backend_duration_ms INTEGER
      );
      CREATE INDEX IF NOT EXISTS requests_received_at ON requests(received_at DESC, id DESC);
      CREATE INDEX IF NOT EXISTS requests_channel_time ON requests(channel_id, received_at DESC, id DESC);
      CREATE INDEX IF NOT EXISTS requests_session ON requests(session_id);`);
    const insert = db.prepare(`INSERT INTO requests (
      id, channel_id, channel_name, platform, backend_name, user_id, chat_id,
      received_at, input, attachments, backend_status, delivery_status
    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 'queued', 'none')`);
    const bind = db.prepare("UPDATE requests SET session_id = ? WHERE id = ?");
    const start = db.prepare("UPDATE requests SET backend_status = 'running', backend_started_at = ? WHERE id = ? AND backend_status = 'queued'");
    const finish = db.prepare(`UPDATE requests SET backend_status = ?,
      backend_duration_ms = max(0, ? - backend_started_at)
      WHERE id = ? AND backend_status IN ('queued', 'running')`);
    const attach = db.prepare("UPDATE requests SET attachments = ? WHERE id = ?");
    const prepareReply = db.prepare("UPDATE requests SET reply = ?, delivery_status = 'pending' WHERE id = ?");
    const deliver = db.prepare("UPDATE requests SET delivery_status = ? WHERE id = ? AND delivery_status = 'pending'");
    const interrupt = db.prepare(`UPDATE requests SET
      backend_status = CASE WHEN backend_status IN ('queued', 'running') THEN 'interrupted' ELSE backend_status END,
      delivery_status = CASE WHEN delivery_status = 'pending' THEN 'interrupted' ELSE delivery_status END
      WHERE channel_id = ? AND (backend_status IN ('queued', 'running') OR delivery_status = 'pending')`);
    const prune = db.prepare("DELETE FROM requests WHERE received_at < ?");
    let nextCleanup = 0;

    function cleanup(now) {
      if (now < nextCleanup) return;
      write(() => prune.run(now - retentionMs));
      nextCleanup = now + 3_600_000;
    }

    interrupt.run(settings.channelId);
    cleanup(Date.now());
    function close() {
      process.removeListener("exit", close);
      write(() => interrupt.run(settings.channelId));
      write(() => db.close());
    }
    process.once("exit", close);

    return {
      close,
      begin(message, includeContent = true) {
        const id = randomUUID();
        const receivedAt = message.receivedAt ?? Date.now();
        cleanup(receivedAt);
        const names = (message.attachments ?? []).slice(0, 4).map(file => clean(file.name || "附件", 256));
        if ((message.attachments?.length ?? 0) > names.length) names.push("另有未处理的附件");
        const recorded = write(() => insert.run(id, settings.channelId, clean(settings.channelName, 256),
          settings.platform, clean(settings.backendName, 256), clean(message.user, 512),
          clean(message.conversation, 1024), receivedAt,
          includeContent ? clean(message.receivedText ?? message.text) : null,
          JSON.stringify(includeContent ? names : [])));
        if (!recorded) return;
        return {
          bindSession: env => write(() => bind.run(env.BOT_CHANNEL_SESSION_KEY ?? null, id)),
          attachments(files) {
            if (!files.length) return;
            write(() => attach.run(JSON.stringify(files.map(file => clean(file.name, 256))), id));
          },
          start: () => write(() => start.run(Date.now(), id)),
          finish: status => write(() => finish.run(status, Date.now(), id)),
          prepareReply: text => write(() => prepareReply.run(clean(text), id)),
          deliver: status => write(() => deliver.run(status, id))
        };
      }
    };
  } catch {
    db?.close();
    report();
  }
}
