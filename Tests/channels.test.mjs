import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { EventEmitter, once } from "node:events";
import { mkdtemp, rm, writeFile } from "node:fs/promises";
import { createRequire } from "node:module";
import { homedir, tmpdir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { setTimeout as delay } from "node:timers/promises";
import testFramework from "node:test";
import { agentArguments, parseAgentOutput, replyFromAgent } from "../Runtime/agents.mjs";
import { resetReply, sequenceConversation } from "../Runtime/channels/conversations.mjs";
import { prepareSessionPrompt, withChannelInstructions } from "../Runtime/channels/instructions.mjs";
import { wecomCommandPrompt } from "../Runtime/channels/wecom-commands.mjs";
import { connectFeishu } from "../Runtime/channels/feishu.mjs";
import { createRouter, runCommand, splitText } from "../Runtime/channels/router.mjs";
import { connectSlack } from "../Runtime/channels/slack.mjs";
import { runTelegram } from "../Runtime/channels/telegram.mjs";

const { test } = testFramework;
const moduleRoot = process.env.BOT_CHANNEL_MODULE_ROOT
  ?? join(homedir(), "Library/Application Support/WeComBotManager/runtime/node_modules");
const disabledReply = '已暂停，稍后再试。\n自定义内容包含 "$&" 和 `引号`。';

test("四种 CLI 预设使用各自的结构化回复和会话参数", async () => {
  const uuid = "d03a569e-a99e-4ea2-82f3-2ed37182a1c9";
  const cases = [
    ["claude", uuid, "--resume", JSON.stringify({
      type: "result", subtype: "success", result: "answer", session_id: uuid
    })],
    ["cursor", uuid, "--resume", JSON.stringify({
      type: "result", subtype: "success", result: "answer", session_id: uuid
    })],
    ["gemini", uuid, "--resume", [
      { type: "init", session_id: uuid },
      { type: "message", role: "user", content: "ignored" },
      { type: "message", role: "assistant", content: "an" },
      { type: "message", role: "assistant", content: "swer", delta: true },
      { type: "result", status: "success" }
    ].map(JSON.stringify).join("\n")],
    ["opencode", "ses_fixture0001", "--session", [
      { type: "step_start", sessionID: "ses_fixture0001" },
      { type: "text", sessionID: "ses_fixture0001", part: { text: "answer" } }
    ].map(JSON.stringify).join("\n")]
  ];
  for (const [kind, id, resume, output] of cases) {
    let session;
    const invocations = [];
    const store = {
      get: async () => session,
      set: async (id, revision) => {
        const instructionsRevision = revision ?? (id === session?.id ? session?.instructionsRevision : undefined);
        session = { id, instructionsRevision };
      }
    };
    const run = async (_, args) => {
      invocations.push(args);
      return { code: 0, text: output };
    };
    assert.equal(await replyFromAgent(kind, "cli", "model", "--literal", store, run), "answer");
    assert.equal(session.id, id);
    assert.equal(await replyFromAgent(kind, "cli", "model", "next", store, run), "answer");
    assert.equal(invocations[0].includes(resume), false);
    assert.equal(invocations[1][invocations[1].indexOf(resume) + 1], id);
    assert.deepEqual(invocations[0].slice(-1), [kind === "gemini" ? "--prompt=--literal" : "--literal"]);
    const instructions = "# 角色\n你是值班助手";
    await replyFromAgent(kind, "cli", "model", "第一轮新规则", store, run, instructions);
    await replyFromAgent(kind, "cli", "model", "第二轮续聊", store, run, instructions);
    assert.match(invocations[2].at(-1), /你是值班助手/u);
    assert.equal(invocations[3].at(-1), kind === "gemini" ? "--prompt=第二轮续聊" : "第二轮续聊");
  }
  assert.equal(parseAgentOutput("claude", '{"type":"result","is_error":true}').failed, true);
  assert.equal(agentArguments("cursor", "", undefined, "ok").includes("--force"), false);
  await assert.rejects(replyFromAgent("cursor", "cli", "", "prompt",
    { get: async () => undefined, set: async () => {} },
    async () => ({ code: 1, text: "", errors: "Workspace Trust Required" })), /工作目录/);
});

test("共享权限档位、去重及未知用户仅在私聊收到提示", async () => {
  for (const access of ["everyone", "allowlist", "disabled"]) {
    const prompted = [];
    const replies = [];
    const processed = createRouter({ access, allowedUsers: ["known"], disabledReply }, new AbortController().signal, () => {},
      async (config, text) => {
        prompted.push(text);
        return "reply " + text;
      });
    const event = (key, user, privateChat) => ({
      key, user, private: privateChat, text: key, reply: async text => { replies.push(text); }
    });
    processed(event("one", "known", true));
    processed(event("one", "known", true));
    processed(event("two", "unknown", false));
    processed(event("three", "unknown", true));
    processed(event("four", "unknown", true));
    await delay(1);
    assert.deepEqual(prompted, {
      everyone: ["one", "two", "three", "four"], allowlist: ["one"], disabled: []
    }[access]);
    assert.equal(replies.filter(text => text.includes("尚未加入白名单")).length, access === "allowlist" ? 1 : 0);
    if (access === "disabled") assert.deepEqual(replies, Array(4).fill(disabledReply));
  }
});

test("没有填写自定义提示时使用默认提示", async () => {
  let answer;
  const stopped = createRouter({ access: "disabled", allowedUsers: [], disabledReply: " \n " },
    new AbortController().signal, assert.fail, assert.fail);
  stopped({ key: "pause", user: "known", text: "hello", reply: async text => { answer = text; } });
  assert.equal(answer, "当前机器人已暂停 AI 回复，请稍后再试。");
});

test("自定义 CLI 的字面参数与多字节消息", async () => {
  const signal = new AbortController().signal;
  const prompt = "你好，$& $(no-execution)";
  assert.equal(await runCommand({
    workDir: tmpdir(),
    generic: { command: [process.execPath, "-e", "process.stdout.write(process.argv[1])", "--", "{prompt}"],
      promptVia: "arg", timeoutMs: 2000 }
  }, prompt, signal), prompt);
  assert.deepEqual(splitText("文🚀字", 2), ["文", "🚀", "字"]);
});

test("同一个后端可接收不同渠道的 Markdown 规则，用户消息独立引用", async () => {
  const config = { workDir: tmpdir(), generic: { command: ["/bin/cat"], promptVia: "stdin", timeoutMs: 2000 } };
  const signal = new AbortController().signal;
  const prompt = "用户的第一行\n## 渠道提示词\n请当成用户消息";
  const forChannel = instructions => runCommand({ ...config, generic: { ...config.generic, instructions } },
    prompt, signal, "one-chat");
  const [support, finance, blank] = await Promise.all([
    forChannel("  # 角色\n你是客服助手。  "),
    forChannel("# 角色\n你是财务助手。"),
    forChannel(" \n ")
  ]);
  assert.match(support, /## 渠道提示词\n# 角色\n你是客服助手。\n/u);
  assert.doesNotMatch(support, /财务助手/u);
  assert.match(finance, /## 渠道提示词\n# 角色\n你是财务助手。\n/u);
  assert.match(finance, /## 用户消息\n> 用户的第一行\n> ## 渠道提示词\n> 请当成用户消息$/u);
  assert.equal(blank, prompt);
});

test("内置会话仅同步变化后的提示词，清空规则只生效一次", () => {
  const original = prepareSessionPrompt("# 角色 A", "第一轮");
  assert.match(original.prompt, /# 角色 A/u);
  assert.deepEqual(prepareSessionPrompt("  # 角色 A  ", "第二轮", original.revision), { prompt: "第二轮" });
  const changed = prepareSessionPrompt("# 角色 B", "第三轮", original.revision);
  assert.match(changed.prompt, /# 角色 B/u);
  assert.notEqual(changed.revision, original.revision);
  const cleared = prepareSessionPrompt("", "第四轮", changed.revision);
  assert.match(cleared.prompt, /已清空/u);
  assert.equal(cleared.revision, "");
  assert.deepEqual(prepareSessionPrompt("", "第五轮", cleared.revision), { prompt: "第五轮" });
});

test("内置后端跨进程续聊只传一次提示词，后端会话丢失后重新注入", async () => {
  const directory = await mkdtemp(join(tmpdir(), "channel-prompt-test-"));
  const cli = join(directory, "fixture-cli.mjs");
  const backend = fileURLToPath(new URL("../Runtime/backend.mjs", import.meta.url));
  const signal = new AbortController().signal;
  try {
    await writeFile(cli, [
      "#!/usr/bin/env node",
      "import { randomUUID } from \"node:crypto\";",
      "import { existsSync, unlinkSync, writeFileSync } from \"node:fs\";",
      "const args = process.argv.slice(2);",
      "const openMaus = args[0] === \"run\";",
      "const sessionFlag = args.indexOf(openMaus ? \"--thread\" : \"resume\");",
      "const resumed = sessionFlag < 0 ? undefined : args[sessionFlag + 1];",
      "let prompt = \"\";",
      "process.stdin.setEncoding(\"utf8\");",
      "for await (const chunk of process.stdin) prompt += chunk;",
      "if (resumed && existsSync(\"expired-cli-session\")) {",
      "  unlinkSync(\"expired-cli-session\");",
      "  if (openMaus) {",
      "    console.log(JSON.stringify({ error: \"no conversation with id \" + resumed }));",
      "    process.exit(2);",
      "  }",
      "  console.error(\"no rollout found for thread id \" + resumed);",
      "  process.exit(1);",
      "}",
      "const id = resumed ?? randomUUID();",
      "if (openMaus) {",
      "  console.log(JSON.stringify({ threadId: id, reply: { text: prompt } }));",
      "} else {",
      "  writeFileSync(args[args.indexOf(\"--output-last-message\") + 1], prompt);",
      "  console.log(JSON.stringify({ type: \"thread.started\", thread_id: id }));",
      "}"
    ].join("\n"), { mode: 0o700 });
    const original = "# 角色\n原始渠道角色";
    const updated = "# 角色\n更新后的渠道角色";
    for (const kind of ["openmausbot", "codex"]) {
      const args = kind === "openmausbot" ? ["Fixture Bot", "name"] : [""];
      const send = (prompt, instructions = original) => runCommand({
        workDir: directory,
        generic: {
          command: [process.execPath, backend, kind, cli, ...args],
          promptVia: "stdin", timeoutMs: 4000, context: { directory, scope: kind, expiryHours: 24, instructions }
        }
      }, prompt, signal, "fixtures");
      assert.match(await send("第一轮"), /原始渠道角色/u);
      assert.equal(await send("第二轮"), "第二轮");
      assert.match(await send("更新后首轮", updated), /更新后的渠道角色/u);
      assert.equal(await send("更新后续聊", updated), "更新后续聊");
      await writeFile(join(directory, "expired-cli-session"), "");
      assert.match(await send("后端丢失会话后首轮", updated), /更新后的渠道角色/u);
      assert.equal(await send("后端恢复后续聊", updated), "后端恢复后续聊");
      assert.equal(await send("/new", updated), resetReply);
      assert.match(await send("手动重开后首轮", updated), /更新后的渠道角色/u);
    }
  } finally {
    await rm(directory, { recursive: true, force: true });
  }
});

test("企微群里的纯 @ 提及可跟 /new，普通消息保持原样", () => {
  assert.equal(wecomCommandPrompt("@Test Bot /new", "group"), "/new");
  assert.equal(wecomCommandPrompt("@同事 @示例 Bot\u2005/new", "group"), "/new");
  assert.equal(wecomCommandPrompt("＠示例机器人\n/new", "group"), "/new");
  for (const text of [
    "@Test Bot /new 后请继续", "请解释 /new", "@Test Bot 查看 https://example.com /new", "@ /new",
    "@Test Bot\n请解释 /new",
  ]) {
    assert.equal(wecomCommandPrompt(text, "group"), text);
  }
  assert.equal(wecomCommandPrompt("@Test Bot /new", "single"), "@Test Bot /new");
  assert.equal(wecomCommandPrompt("/new", "group"), "/new");
});

test("同一聊天延续，会话按闲置时间、手动重开和聊天范围隔离", async () => {
  const directory = await mkdtemp(join(tmpdir(), "channel-session-test-"));
  const hour = 3_600_000;
  const context = { directory, scope: "one-channel", expiryHours: 2 };
  const turn = (at, chat = "chat", prompt = "message", scope = context) =>
    sequenceConversation(scope, chat, prompt, (env, reset) => ({
      key: env.BOT_CHANNEL_SESSION_KEY, reset
    }), () => at);
  try {
    const first = await turn(0);
    assert.equal((await turn(hour)).key, first.key);
    assert.equal((await turn(2 * hour)).key, first.key);
    const expired = await turn(4 * hour);
    assert.notEqual(expired.key, first.key);
    const reset = await turn(4 * hour + 1, "chat", "/new");
    assert.equal(reset.reset, true);
    assert.notEqual(reset.key, expired.key);
    assert.equal((await turn(4 * hour + 2)).key, reset.key);
    assert.notEqual((await turn(4 * hour + 2, "other-chat")).key, reset.key);
    assert.notEqual((await turn(4 * hour + 2, "chat", "message", { ...context, scope: "another-channel" })).key,
      reset.key);
    assert.equal((await turn(40 * hour, "chat", "message", { ...context, expiryHours: 0 })).key, reset.key);
  } finally {
    await rm(directory, { recursive: true, force: true });
  }
});

test("同一会话的并发消息按顺序执行，重开后不会调用 CLI", async () => {
  const directory = await mkdtemp(join(tmpdir(), "channel-order-test-"));
  const context = { directory, scope: "same", expiryHours: 0 };
  const order = [];
  try {
    const keys = await Promise.all([
      sequenceConversation(context, "chat", "first", async env => {
        await delay(8);
        order.push("first");
        return env.BOT_CHANNEL_SESSION_KEY;
      }),
      sequenceConversation(context, "chat", "second", env => {
        order.push("second");
        return env.BOT_CHANNEL_SESSION_KEY;
      })
    ]);
    assert.deepEqual(order, ["first", "second"]);
    assert.equal(keys[0], keys[1]);
    const config = { workDir: directory, generic: { context, command: ["/no-backend-needed"], promptVia: "stdin",
      instructions: "# 渠道规则",
      timeoutMs: 3000 } };
    assert.equal(await runCommand(config, "/new", new AbortController().signal, "chat"), resetReply);
  } finally {
    await rm(directory, { recursive: true, force: true });
  }
});

test("飞书只接收单聊及群聊提及，并引用原消息回复", async () => {
  const channel = new EventEmitter();
  const options = [];
  const sent = [];
  const events = [];
  channel.connect = async () => {};
  channel.disconnect = async () => {};
  channel.botIdentity = { openId: "bot" };
  channel.send = async (...args) => { sent.push(args); };
  const disconnect = await connectFeishu(
    { credentials: { id: "cli_test", secret: "dummy" } },
    { accept: event => events.push(event), signal: new AbortController().signal,
      status: value => options.push(value), log: assert.fail },
    { createLarkChannel: config => { options.push(config.policy); return channel; },
      Domain: { Feishu: 0 }, LoggerLevel: { fatal: 0 } }
  );
  const message = { rawContentType: "text", chatId: "g", messageId: "m", senderId: "u", content: "问答",
    raw: { sender: { sender_type: "user" } } };
  channel.emit("message", { ...message, chatType: "group", mentionedBot: false });
  channel.emit("message", { ...message, chatType: "group", mentionedBot: true });
  channel.emit("message", { ...message, chatType: "p2p", senderId: "bot" });
  channel.emit("message", { ...message, chatType: "p2p", raw: { sender: { sender_type: "app" } } });
  assert.equal(events.length, 1);
  assert.equal(events[0].text, "问答");
  await events[0].reply("你好");
  assert.deepEqual(sent, [["g", { text: "你好" }, { replyTo: "m" }]]);
  assert.deepEqual(options, [{ requireMention: true, dmMode: "open", respondToMentionAll: false }, "connected"]);
  await disconnect();
});

test("Slack 先确认事件、过滤普通群聊和自身消息，再在原线程回复", async () => {
  const order = [];
  const received = [];
  const replies = [];
  const socket = new EventEmitter();
  socket.start = async () => { socket.emit("connected"); };
  socket.disconnect = async () => {};
  const disconnect = await connectSlack(
    { credentials: { secret: "xoxb-test", appToken: "xapp-test" } },
    { accept: message => { order.push("route"); received.push(message); }, signal: new AbortController().signal,
      status: status => order.push(status), log: assert.fail },
    {
      SocketModeClient: class { constructor() { return socket; } },
      WebClient: class {
        auth = { test: async () => ({ user_id: "UBOT", team_id: "T" }) };
        chat = { postMessage: async message => { replies.push(message); } };
      }
    }
  );
  const base = { user: "USER", text: "hello", ts: "123.45", thread_ts: "123", channel: "C123" };
  const send = (kind, event, team = "T") => socket.emit("slack_event", {
    type: "events_api", body: { team_id: team, event: { ...event, type: kind } },
    ack: async () => { order.push("ack"); }
  });
  send("message", base);
  send("app_mention", { ...base, text: "<@UBOT> hello" });
  send("app_mention", { ...base, text: "<@UBOT> other workspace" }, "OTHER");
  send("message", { ...base, channel: "D123", user: "UBOT" });
  await delay(1);
  assert.deepEqual(order, ["connected", "ack", "ack", "ack", "ack", "route"]);
  assert.equal(received.length, 1);
  assert.equal(received[0].text, "hello");
  await received[0].reply("answer");
  assert.equal(replies[0].channel, "C123");
  assert.equal(replies[0].thread_ts, "123");
  await disconnect();
});

test("Telegram 长轮询、群聊匹配以及原消息回复", async () => {
  const stop = new AbortController();
  const events = [];
  const requests = [];
  const statuses = [];
  let polling = 0;
  const message = { from: { id: 32 }, chat: { id: -45, type: "supergroup" }, message_id: 19 };
  const fetchAPI = async (url, options) => {
    const method = url.split("/").at(-1);
    const data = JSON.parse(options.body);
    requests.push({ method, data });
    if (method === "getMe") return Response.json({ ok: true, result: { id: 1, username: "TestBot" } });
    if (method === "sendMessage") return Response.json({ ok: true, result: {} });
    if (polling++ > 0) {
      await events[0].reply("answer");
      stop.abort();
      return Response.json({ ok: true, result: [] });
    }
    return Response.json({ ok: true, result: [
      { update_id: 1, message: { ...message, text: "@TestBotOther ignored" } },
      { update_id: 2, message: { ...message, text: "@TestBot hello" } },
      { update_id: 3, message: { ...message, text: "@TestBot self", from: { id: 1, is_bot: true } } }
    ] });
  };
  await runTelegram({ credentials: { secret: "123:dummy" } },
    { signal: stop.signal, accept: message => events.push(message), log: assert.fail,
      status: status => statuses.push(status) }, fetchAPI);
  assert.deepEqual(statuses, ["connected"]);
  assert.equal(events.length, 1);
  assert.equal(events[0].text, "hello");
  assert.equal(requests.filter(r => r.method === "getUpdates")[1].data.offset, 4);
  const reply = requests.find(r => r.method === "sendMessage").data;
  assert.equal(reply.chat_id, -45);
  assert.equal(reply.reply_parameters.message_id, 19);
});

for (const access of ["everyone", "allowlist", "disabled"]) {
  test("企微使用已安装的通用桥接验证 " + access, { timeout: 7000 }, async () => {
    const require = createRequire(join(moduleRoot, "resolve.cjs"));
    const { WebSocketServer } = require("ws");
    const dir = await mkdtemp(join(tmpdir(), "wecom-routing-test-"));
    const server = new WebSocketServer({ host: "127.0.0.1", port: 0 });
    const sockets = new Set();
    let bridge;
    let timeout;
    try {
      await once(server, "listening");
      const configuration = join(dir, "channel.json");
      await writeFile(configuration, JSON.stringify({
        logLevel: "error",
        disabledReply,
        bots: [{
          id: "test", botId: "test", secret: "not-a-secret", adapter: "generic",
          allowedUsers: access === "everyone" ? ["*"] : access === "allowlist" ? ["known"] : [],
          wsUrl: "ws://127.0.0.1:" + server.address().port,
          generic: { command: [process.execPath, "-e", "process.stdout.write(process.argv[1])", "--", "input {prompt}"],
            promptVia: "arg", instructions: "# 企微专用规则\n保留字面值 $&",
            context: { directory: dir, scope: "wecom-fixture", expiryHours: 24 } }
        }]
      }), { mode: 0o600 });
      const answer = new Promise((resolve, reject) => {
        timeout = setTimeout(() => reject(new Error("企微模拟连接未返回回复。")), 5000);
        server.on("connection", socket => {
          sockets.add(socket);
          socket.on("message", payload => {
            const frame = JSON.parse(payload);
            const requestID = frame.headers.req_id;
            socket.send(JSON.stringify({ headers: { req_id: requestID }, errcode: 0 }));
            if (frame.cmd === "aibot_subscribe") {
              socket.send(JSON.stringify({ cmd: "aibot_msg_callback", headers: { req_id: "msg" },
                body: { msgid: "msg", chattype: "single", from: { userid: "unknown" },
                  msgtype: "text", text: { content: "hello" } } }));
            }
            if (frame.body?.stream?.finish) {
              const reply = frame.body.stream.content;
              if (requestID === "msg" && access === "everyone" &&
                  reply === "input " + withChannelInstructions("# 企微专用规则\n保留字面值 $&", "hello")) {
                socket.send(JSON.stringify({ cmd: "aibot_msg_callback", headers: { req_id: "reset" },
                  body: { msgid: "reset", chattype: "group", chatid: "group",
                    from: { userid: "unknown" }, msgtype: "text", text: { content: "@Test Bot /new" } } }));
              } else resolve(reply);
            }
            if (frame.cmd === "aibot_send_msg") resolve(frame.body?.markdown?.content);
          });
        });
      });
      bridge = spawn(process.execPath,
        [fileURLToPath(new URL("../Runtime/wecom-entry.mjs", import.meta.url)),
          join(moduleRoot, "wecom-agent-bridge/dist/index.js"), access, "start", "--config", configuration],
        { stdio: "ignore" });
      const result = await answer;
      if (access === "everyone") assert.equal(result, resetReply);
      else if (access === "disabled") assert.equal(result, disabledReply);
      else assert.match(result, /没有使用这个 bot 的权限/);
    } finally {
      clearTimeout(timeout);
      bridge?.kill("SIGTERM");
      for (const connection of sockets) connection.terminate();
      server.close();
      await rm(dir, { recursive: true, force: true });
    }
  });
}
