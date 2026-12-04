import { createHash, randomUUID } from "node:crypto";
import { mkdir, readFile, rename, rm, writeFile } from "node:fs/promises";
import { join } from "node:path";

function digest(parts) {
  return createHash("sha256").update(JSON.stringify(parts)).digest("hex");
}

function cleanEnvironment(instructions) {
  const env = { ...process.env };
  delete env.BOT_CHANNEL_SESSION_KEY;
  delete env.BOT_CHANNEL_CONVERSATION_KEY;
  delete env.BOT_CHANNEL_SESSION_DIRECTORY;
  delete env.BOT_CHANNEL_SESSION_INSTRUCTIONS;
  delete env.BOT_CHANNEL_ATTACHMENTS;
  if (instructions) env.BOT_CHANNEL_SESSION_INSTRUCTIONS = instructions;
  return env;
}

const pending = new Map();
export const resetReply = "已开始新会话。下一条消息会使用新的上下文。";

async function readPrivate(file) {
  try {
    return JSON.parse(await readFile(file, "utf8"));
  } catch (error) {
    if (error.code !== "ENOENT") throw new Error("无法读取本机会话状态。");
    return undefined;
  }
}

async function writePrivate(directory, file, value) {
  const temp = join(directory, "." + randomUUID() + ".tmp");
  try {
    await mkdir(directory, { recursive: true, mode: 0o700 });
    await writeFile(temp, JSON.stringify(value), { flag: "wx", mode: 0o600 });
    await rename(temp, file);
  } catch {
    throw new Error("无法保存本机会话状态。");
  } finally {
    await rm(temp, { force: true }).catch(() => {});
  }
}

async function enter(context, key, prompt, invoke, at) {
  const directory = join(context.directory, "conversations");
  const file = join(directory, key + ".json");
  const previous = await readPrivate(file);
  const reset = prompt?.trim() === "/new";
  const expired = context.expiryHours > 0 && at - previous?.lastActiveAt >= context.expiryHours * 3_600_000;
  const generation = reset || expired || !validID(previous?.generation) ? randomUUID() : previous.generation;
  await writePrivate(directory, file, { generation, lastActiveAt: Math.max(at, previous?.lastActiveAt ?? 0) });
  const environment = cleanEnvironment(context.instructions);
  environment.BOT_CHANNEL_CONVERSATION_KEY = key;
  environment.BOT_CHANNEL_SESSION_KEY = digest([key, generation]);
  environment.BOT_CHANNEL_SESSION_DIRECTORY = context.directory;
  return invoke(environment, reset);
}

export function sequenceConversation(context, conversation, prompt, invoke, now = Date.now) {
  if (!context?.scope || !context.directory || !conversation) return invoke(cleanEnvironment(context?.instructions), false);
  const key = digest([context.scope, conversation]);
  const at = now();
  const execute = () => enter(context, key, prompt, invoke, at);
  const last = pending.get(key) ?? Promise.resolve();
  const current = last.then(execute, execute);
  pending.set(key, current);
  function clear() {
    if (pending.get(key) === current) pending.delete(key);
  }
  current.then(clear, clear);
  return current;
}

function validID(id) {
  return typeof id === "string" && /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(id);
}

function validBackendID(id) {
  return validID(id) || (typeof id === "string" && /^ses_[A-Za-z0-9_-]{6,120}$/.test(id));
}

export function sessionStore(backend) {
  const directory = process.env.BOT_CHANNEL_SESSION_DIRECTORY;
  const key = process.env.BOT_CHANNEL_CONVERSATION_KEY;
  const generation = process.env.BOT_CHANNEL_SESSION_KEY;
  if (!directory || !key || !generation) return { async get() {}, async set() {} };
  const fileDirectory = join(directory, "backends");
  const file = join(fileDirectory, digest([key, ...backend]) + ".json");
  return {
    async get() {
      const saved = await readPrivate(file);
      return saved?.generation === generation && validBackendID(saved.id)
        ? { id: saved.id, instructionsRevision: saved.instructionsRevision } : undefined;
    },
    async set(id, revision) {
      if (!validBackendID(id)) return;
      const previous = await readPrivate(file);
      const sameSession = previous?.generation === generation && previous.id === id;
      const instructionsRevision = revision ?? (sameSession ? previous.instructionsRevision : undefined);
      if (sameSession && previous.instructionsRevision === instructionsRevision) return;
      await writePrivate(fileDirectory, file, { generation, id, instructionsRevision });
    }
  };
}
