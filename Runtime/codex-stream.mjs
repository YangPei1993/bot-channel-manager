import { spawn } from "node:child_process";
import { jsonLines } from "./channels/streaming.mjs";
import { prepareSessionPrompt } from "./channels/instructions.mjs";

function connect(executable, notification) {
  const child = spawn(executable, ["app-server", "--listen", "stdio://"], {
    stdio: ["pipe", "pipe", "ignore"], shell: false
  });
  const requests = new Map();
  let nextID = 0;
  let ended;
  let finish;
  const finished = new Promise(resolve => { finish = resolve; });

  function disconnect(error) {
    if (ended) return;
    ended = error;
    for (const waiter of requests.values()) waiter.reject(error);
    requests.clear();
    finish();
  }

  function write(message) {
    if (ended) throw ended;
    child.stdin.write(JSON.stringify(message) + "\n");
  }

  const lines = jsonLines(child.stdout, message => {
    if (!message || typeof message !== "object") return;
    if (message.id != null && message.method) {
      // 渠道不处理需要客户端交互的授权请求。
      if (!ended) write({ id: message.id, error: { code: -32601, message: "Unavailable in channel mode" } });
      return;
    }
    if (message.id != null) {
      const waiter = requests.get(message.id);
      if (!waiter) return;
      if (message.error) waiter.reject(new Error(String(message.error.message ?? "Codex 请求失败。")));
      else waiter.resolve(message.result);
      return;
    }
    if (message.method) notification(message.method, message.params);
  });

  const stop = () => child.kill("SIGTERM");
  process.once("SIGTERM", stop);
  process.once("SIGINT", stop);
  child.stdin.on("error", disconnect);
  child.on("error", disconnect);
  child.on("close", () => disconnect(new Error("Codex 流式进程连接已关闭。")));

  return {
    finished,
    send: write,
    async request(method, params) {
      const id = ++nextID;
      let timer;
      try {
        return await new Promise((resolve, reject) => {
          requests.set(id, { resolve, reject });
          timer = setTimeout(() => reject(new Error("Codex 流式接口等待超时。")), 15_000);
          timer.unref();
          write({ id, method, params });
        });
      } finally {
        clearTimeout(timer);
        requests.delete(id);
      }
    },
    close() {
      process.removeListener("SIGTERM", stop);
      process.removeListener("SIGINT", stop);
      lines.close();
      child.stdin.end();
      stop();
    }
  };
}

export async function streamCodex({ cli, model, text, images, store, instructions, preview, sandbox = "read-only" }) {
  let threadID;
  let turnID;
  let submitted = false;
  let answerStarted = false;
  const items = new Map();
  let done;
  const completed = new Promise(resolve => { done = resolve; });

  function publish(item) {
    if (!item.text.trim()) return;
    if (item.phase === "commentary") {
      if (!answerStarted) preview(item.text, true);
    } else {
      answerStarted = true;
      preview(item.text);
    }
  }

  const client = connect(cli, (method, params) => {
    if (!submitted || params?.threadId !== threadID || (turnID && params.turnId && turnID !== params.turnId)) return;
    if (method === "turn/completed") {
      const turn = params.turn;
      if (!turnID || turn?.id === turnID) done(turn);
      return;
    }
    if ((method === "item/started" || method === "item/completed") && params.item?.type === "agentMessage") {
      const item = params.item;
      const previous = items.get(item.id);
      const completed = method === "item/completed";
      const message = { phase: item.phase ?? previous?.phase, text: item.text ?? previous?.text ?? "", completed };
      items.set(item.id, message);
      if (completed && (message.text !== previous?.text || message.phase !== previous?.phase)) publish(message);
      return;
    }
    if (method === "item/agentMessage/delta" && typeof params.delta === "string") {
      const item = items.get(params.itemId) ?? { text: "" };
      item.text += params.delta;
      items.set(params.itemId, item);
      publish(item);
    }
  });

  let turn;
  let success = false;
  try {
    const config = { cwd: process.cwd(), sandbox, approvalPolicy: "never", ...(model ? { model } : {}) };
    await client.request("initialize", {
      clientInfo: { name: "bot_channel_manager", title: "Bot Channel Manager", version: "1.9.5" }
    });
    client.send({ method: "initialized" });

    const session = await store.get();
    let thread;
    if (session) {
      try {
        thread = await client.request("thread/resume", { ...config, threadId: session.id });
      } catch (error) {
        if (!/no rollout found|(?:no )?thread (?:not )?found|thread (?:is )?not loaded/iu.test(error.message)) throw error;
      }
    }
    if (!thread) thread = await client.request("thread/start", config);
    threadID = thread?.thread?.id;
    if (!threadID) throw new Error("Codex 未返回会话编号。");
    turn = prepareSessionPrompt(instructions, text, threadID === session?.id ? session.instructionsRevision : undefined);

    submitted = true;
    const started = await client.request("turn/start", {
      threadId: threadID, approvalPolicy: "never",
      sandboxPolicy: { type: sandbox === "danger-full-access" ? "dangerFullAccess" : "readOnly" },
      input: [{ type: "text", text: turn.prompt }, ...images.map(path => ({ type: "localImage", path }))]
    });
    turnID = started?.turn?.id;
    const result = await Promise.race([completed, client.finished]);
    if (result?.status !== "completed") throw new Error("Codex 未能完成流式回复。");
    const reported = (Array.isArray(result.items) ? result.items : []).filter(item => item?.type === "agentMessage");
    const arrived = [...reported, ...[...items.values()].filter(item => item.completed)]
      .filter(item => typeof item.text === "string" && item.text.trim());
    const final = arrived.findLast(item => item.phase === "final_answer") ?? arrived.at(-1);
    if (!final) throw new Error("Codex 没有返回可发送的文本。");
    success = true;
    return final.text.trim();
  } catch (error) {
    // 发出 turn/start 后无法确定服务端是否已开始执行，不能重投同一条消息。
    if (submitted) throw error;
    return undefined;
  } finally {
    client.close();
    if (submitted) await store.set(threadID, success ? turn.revision : undefined);
  }
}
