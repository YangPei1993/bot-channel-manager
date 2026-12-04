import assert from "node:assert/strict";
import { renameSync, writeFileSync } from "node:fs";
import { spawn } from "node:child_process";
import { createCipheriv } from "node:crypto";
import { EventEmitter, once } from "node:events";
import { mkdtemp, readFile, rm, stat, writeFile } from "node:fs/promises";
import { createRequire } from "node:module";
import { homedir, tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { Readable } from "node:stream";
import { DatabaseSync } from "node:sqlite";
import { fileURLToPath } from "node:url";
import { setTimeout as delay } from "node:timers/promises";
import testFramework from "node:test";
import { agentArguments, parseAgentOutput, replyFromAgent } from "../Runtime/agents.mjs";
import { attachmentLimit } from "../Runtime/channels/attachments.mjs";
import { resetReply, sequenceConversation } from "../Runtime/channels/conversations.mjs";
import { prepareSessionPrompt, withChannelInstructions } from "../Runtime/channels/instructions.mjs";
import { wecomCommandPrompt } from "../Runtime/channels/wecom-commands.mjs";
import { connectFeishu } from "../Runtime/channels/feishu.mjs";
import { createRouter, runCommand, splitText } from "../Runtime/channels/router.mjs";
import { connectSlack } from "../Runtime/channels/slack.mjs";
import { runTelegram } from "../Runtime/channels/telegram.mjs";
import { openRequestLog } from "../Runtime/channels/request-log.mjs";

const { test } = testFramework;
const moduleRoot = process.env.BOT_CHANNEL_MODULE_ROOT
  ?? join(homedir(), "Library/Application Support/WeComBotManager/runtime/node_modules");
const disabledReply = '已暂停，稍后再试。\n自定义内容包含 "$&" 和 `引号`。';
const demoPNG = Buffer.from("iVBORw0KGgoAAAANSUhEUgAAAAgAAAAICAIAAABLbSncAAAAEUlEQVR4nGNYxXAXK2IYWhIAJUJhwd0MMi4AAAAASUVORK5CYII=", "base64");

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

test("纯附件也先判断权限，已授权文件按本机路径传给自定义 CLI", async () => {
  let downloads = 0;
  const attachment = { name: "../../报表.csv", load: async () => {
    downloads++;
    return { bytes: Buffer.from("商品,数量\nA,42") };
  } };
  const signal = new AbortController().signal;
  const workDir = tmpdir();
  const command = [process.execPath, "-e", "process.stdout.write(process.env.BOT_CHANNEL_ATTACHMENTS ?? '')"];
  const config = { workDir, allowedUsers: ["known"], disabledReply,
    generic: { command, promptVia: "stdin", timeoutMs: 3000 } };
  const send = (access, user, attachments = [attachment]) => new Promise(resolve => {
    createRouter({ ...config, access }, signal, assert.fail)({
      key: "attachment", user, private: true, attachments, reply: async answer => resolve(answer)
    });
  });
  assert.match(await send("allowlist", "unknown"), /尚未加入白名单/);
  assert.equal(await send("disabled", "known"), disabledReply);
  assert.equal(downloads, 0);
  assert.match(await send("everyone", "known", [{ ...attachment, size: attachmentLimit + 1 }]), /超过大小限制/);
  assert.equal(downloads, 0);
  const [file] = JSON.parse(await send("everyone", "known"));
  try {
    assert.equal(downloads, 1);
    assert.equal(file.name, "报表.csv");
    assert.equal(file.kind, "file");
    assert.equal(await readFile(file.path, "utf8"), "商品,数量\nA,42");
    assert.equal((await stat(file.path)).mode & 0o777, 0o600);
    assert.equal((await stat(dirname(file.path))).mode & 0o777, 0o700);
  } finally {
    await rm(dirname(file.path), { recursive: true, force: true });
  }
});

test("请求记录保存收发内容并区分后端、平台发送和会话重置", { timeout: 5000 }, async () => {
  const directory = await mkdtemp(join(tmpdir(), "bot-request-log-"));
  const path = join(directory, "history.sqlite");
  const settings = { path, channelId: "fixture", channelName: "演示渠道", platform: "telegram", backendName: "Codex" };
  let writer = openRequestLog(settings, ["dummy-credential"], assert.fail);
  const db = new DatabaseSync(path, { readOnly: true });
  try {
    const stop = new AbortController();
    const config = {
      workDir: directory, access: "allowlist", allowedUsers: ["permitted"],
      generic: {
        command: [process.execPath, "-e", `
          let text = "";
          process.stdin.setEncoding("utf8");
          for await (const chunk of process.stdin) text += chunk;
          if (text === "执行失败") process.exit(8);
          if (text === "执行超时") await new Promise(resolve => setTimeout(resolve, 15_000));
          process.stdout.write("答复 " + text);
        `],
        promptVia: "stdin", timeoutMs: 600, context: { directory, scope: "fixture", expiryHours: 24 }
      }
    };
    const accept = createRouter(config, stop.signal, () => {}, undefined, writer);
    function send(key, text, { user = "permitted", fails = false, attachments } = {}) {
      return new Promise(resolve => accept({ key, user, text, conversation: "chat", private: true, attachments,
        reply: async answer => {
          resolve(answer);
          if (fails) throw new Error("模拟平台拒绝发送");
        }
      }));
    }
    await send("one", "消息 dummy-credential");
    await send("two", "发送失败", { fails: true });
    await send("three", "执行失败");
    await send("four", "执行超时");
    await send("five", "/new");
    await send("six", "新会话");
    await send("seven", "白名单外消息", { user: "unknown" });
    await send("eight", "", { attachments: [{ name: "文档", load: async () => { throw new Error("模拟过期"); } }] });
    await delay(1);

    const rows = db.prepare("SELECT * FROM requests ORDER BY rowid").all();
    assert.deepEqual(rows.map(row => [row.backend_status, row.delivery_status]), [
      ["success", "sent"], ["success", "failed"], ["failed", "sent"], ["timeout", "sent"],
      ["reset", "sent"], ["success", "sent"], ["blocked", "sent"], ["attachment_failed", "sent"]
    ]);
    assert.equal(rows[0].input, "消息 [已隐藏]");
    assert.equal(rows[0].reply, "答复 消息 [已隐藏]");
    assert.equal(rows[0].user_id, "permitted");
    assert.equal(rows[0].chat_id, "chat");
    assert.equal(rows[0].session_id, rows[1].session_id);
    assert.notEqual(rows[0].session_id, rows[4].session_id);
    assert.equal(rows[4].session_id, rows[5].session_id);
    assert.equal(rows[6].input, null);
    assert.equal(rows[7].attachments, '["文档"]');
    assert.ok(rows[0].backend_duration_ms > 0);
    assert.equal((await stat(path)).mode & 0o777, 0o600);

    writer.begin({ user: "permitted", conversation: "chat", text: "关闭渠道前收到" });
    writer.close();
    writer = openRequestLog(settings, [], assert.fail);
    assert.equal(db.prepare("SELECT backend_status FROM requests WHERE input = ?").get("关闭渠道前收到").backend_status,
      "interrupted");
  } finally {
    writer?.close();
    db.close();
    await rm(directory, { recursive: true, force: true });
  }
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
      "  const images = args.filter(arg => arg.startsWith(\"--image=\"));",
      "  const output = images.length ? JSON.stringify({ images, prompt, resumed, input: args.at(-1) }) : prompt;",
      "  writeFileSync(args[args.indexOf(\"--output-last-message\") + 1], output);",
      "  console.log(JSON.stringify({ type: \"thread.started\", thread_id: id }));",
      "}"
    ].join("\n"), { mode: 0o700 });
    const original = "# 角色\n原始渠道角色";
    const updated = "# 角色\n更新后的渠道角色";
    for (const kind of ["openmausbot", "codex"]) {
      const args = kind === "openmausbot" ? ["Fixture Bot", "name"] : [""];
      const send = (prompt, instructions = original, attachments = []) => runCommand({
        workDir: directory,
        generic: {
          command: [process.execPath, backend, kind, cli, ...args],
          promptVia: "stdin", timeoutMs: 4000, context: { directory, scope: kind, expiryHours: 24, instructions }
        }
      }, prompt, signal, "fixtures", Date.now(), attachments);
      assert.match(await send("第一轮"), /原始渠道角色/u);
      assert.equal(await send("第二轮"), "第二轮");
      assert.match(await send("更新后首轮", updated), /更新后的渠道角色/u);
      assert.equal(await send("更新后续聊", updated), "更新后续聊");
      await writeFile(join(directory, "expired-cli-session"), "");
      assert.match(await send("后端丢失会话后首轮", updated), /更新后的渠道角色/u);
      assert.equal(await send("后端恢复后续聊", updated), "后端恢复后续聊");
      assert.equal(await send("/new", updated), resetReply);
      assert.match(await send("手动重开后首轮", updated), /更新后的渠道角色/u);
      if (kind === "codex") {
        const images = [{ name: "截图", load: async () => ({ bytes: demoPNG }) },
          { name: "截图", load: async () => ({ bytes: demoPNG }) }];
        for (const [caption, shouldResume] of [["/new", true], ["", false]]) {
          if (!shouldResume) assert.equal(await send("/new", updated), resetReply);
          const result = JSON.parse(await send(caption, updated, images));
          const paths = result.images.map(arg => arg.slice("--image=".length));
          try {
            assert.equal(paths.length, 2);
            assert.notEqual(paths[0], paths[1]);
            assert.equal(result.input, "-");
            assert.equal(Boolean(result.resumed), shouldResume);
            assert.match(result.prompt, shouldResume ? /^\/new/u : /请查看本条消息的附件/u);
            for (const path of paths) assert.deepEqual(await readFile(path), demoPNG);
          } finally {
            await rm(dirname(paths[0]), { recursive: true, force: true });
          }
        }
      }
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
  const cardUpdates = [];
  channel.stream = async (chat, input, opts) => {
    assert.equal(chat, "g");
    assert.deepEqual(opts, { replyTo: "m" });
    await input.markdown({ setContent: async text => cardUpdates.push(text) });
  };
  const downloads = [];
  channel.rawClient = { im: { v1: { messageResource: { get: async request => {
    downloads.push(request);
    return { getReadableStream: () => Readable.from([demoPNG]) };
  } } } } };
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
  const stream = events[0].streaming();
  stream.update("生成中");
  await delay(15);
  assert.deepEqual(cardUpdates, ["生成中"]);
  await stream.finish("生成中，已完成");
  assert.deepEqual(cardUpdates, ["生成中", "生成中，已完成"]);
  assert.equal(sent.length, 1);
  channel.emit("message", { ...message, messageId: "om_media", chatType: "p2p", rawContentType: "image",
    resources: [{ type: "image", fileKey: "img_v2_demo" }] });
  assert.equal(events[1].text, "");
  assert.equal(downloads.length, 0);
  assert.deepEqual((await events[1].attachments[0].load(new AbortController().signal, attachmentLimit)).bytes, demoPNG);
  assert.deepEqual(downloads, [{ path: { message_id: "om_media", file_key: "img_v2_demo" }, params: { type: "image" } }]);
  assert.deepEqual(options, [{ requireMention: true, dmMode: "open", respondToMentionAll: false }, "connected"]);
  await disconnect();
});

test("Slack 先确认事件、过滤普通群聊和自身消息，再在原线程回复", async () => {
  const order = [];
  const received = [];
  const replies = [];
  const streamCalls = [];
  const socket = new EventEmitter();
  const downloads = [];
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
        chatStream(options) {
          streamCalls.push(options);
          return {
            append: async ({ markdown_text }) => streamCalls.push(markdown_text),
            stop: async () => streamCalls.push("结束")
          };
        }
      }
    },
    async (url, options) => {
      downloads.push({ url, authorization: options.headers.Authorization });
      if (url.endsWith("/redirect")) return new Response(null, { status: 302, headers: { location: "https://example.test/file" } });
      return new Response(demoPNG);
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
  const stream = received[0].streaming();
  stream.update("第一段");
  await delay(15);
  assert.equal(streamCalls[1], "第一段");
  await stream.finish("第一段第二段");
  assert.deepEqual(streamCalls, [
    { channel: "C123", thread_ts: "123", buffer_size: 1, recipient_team_id: "T", recipient_user_id: "USER" },
    "第一段", "第二段", "结束"
  ]);
  assert.equal(replies.length, 1);
  send("message", { ...base, text: "", channel: "D123", ts: "456", subtype: "file_share", files: [
    { id: "F1", name: "image.png", url_private: "https://files.slack.com/image.png" },
    { id: "F2", url_private: "https://files.slack.com.example.test/file" },
    { id: "F3", url_private: "https://files.slack.com/redirect" }
  ] });
  await delay(1);
  assert.equal(downloads.length, 0);
  const [image, offsite, redirect] = received[1].attachments;
  const signal = new AbortController().signal;
  assert.deepEqual((await image.load(signal, attachmentLimit)).bytes, demoPNG);
  await assert.rejects(offsite.load(signal, attachmentLimit), /地址无效/);
  await assert.rejects(redirect.load(signal, attachmentLimit), /授权站点/);
  assert.deepEqual(downloads, [
    { url: "https://files.slack.com/image.png", authorization: "Bearer xoxb-test" },
    { url: "https://files.slack.com/redirect", authorization: "Bearer xoxb-test" }
  ]);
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
    if (url.includes("/file/")) return new Response(demoPNG);
    const method = url.split("/").at(-1);
    const data = JSON.parse(options.body);
    requests.push({ method, data });
    if (method === "getMe") return Response.json({ ok: true, result: { id: 1, username: "TestBot" } });
    if (method === "sendMessage") return Response.json({ ok: true, result: { message_id: 99 } });
    if (method === "editMessageText" || method === "sendMessageDraft") return Response.json({ ok: true, result: {} });
    if (method === "getFile") return Response.json({ ok: true, result: { file_path: "photos/image.png" } });
    if (polling++ > 0) {
      await events[0].reply("answer");
      assert.deepEqual((await events[1].attachments[0].load(stop.signal, attachmentLimit)).bytes, demoPNG);
      for (const event of [events[0], events[2]]) {
        const stream = event.streaming();
        stream.update("正在生成");
        await delay(15);
        await stream.finish("已完成");
      }
      stop.abort();
      return Response.json({ ok: true, result: [] });
    }
    return Response.json({ ok: true, result: [
      { update_id: 1, message: { ...message, text: "@TestBotOther ignored" } },
      { update_id: 2, message: { ...message, text: "@TestBot hello" } },
      { update_id: 3, message: { ...message, text: "@TestBot self", from: { id: 1, is_bot: true } } },
      { update_id: 4, message: { ...message, caption: "@TestBot 看图", photo: [
        { file_id: "small" }, { file_id: "large" }
      ] } },
      { update_id: 5, message: { ...message, chat: { id: 32, type: "private" }, text: "私聊" } }
    ] });
  };
  await runTelegram({ credentials: { secret: "123:dummy" } },
    { signal: stop.signal, accept: message => events.push(message), log: assert.fail,
      status: status => statuses.push(status) }, fetchAPI);
  assert.deepEqual(statuses, ["connected"]);
  assert.equal(events.length, 3);
  assert.equal(events[0].text, "hello");
  assert.equal(events[1].text, "看图");
  assert.equal(requests.filter(r => r.method === "getUpdates")[1].data.offset, 6);
  assert.equal(requests.find(r => r.method === "getFile").data.file_id, "large");
  const reply = requests.find(r => r.method === "sendMessage").data;
  assert.equal(reply.chat_id, -45);
  assert.equal(reply.reply_parameters.message_id, 19);
  assert.deepEqual(requests.find(r => r.method === "editMessageText").data,
    { chat_id: -45, message_id: 99, text: "已完成" });
  assert.deepEqual(requests.find(r => r.method === "sendMessageDraft").data,
    { chat_id: 32, draft_id: 6, text: "正在生成" });
  assert.ok(requests.some(r => r.method === "sendMessage" && r.data.chat_id === 32 && r.data.text === "已完成"));
});

for (const [access, streaming] of [["everyone", true], ["everyone", false], ["allowlist", true], ["disabled", true]]) {
  test("企微使用已安装的通用桥接验证 " + access + " 流式 " + streaming, { timeout: 7000 }, async () => {
    const require = createRequire(join(moduleRoot, "resolve.cjs"));
    const { WebSocketServer } = require("ws");
    const dir = await mkdtemp(join(tmpdir(), "wecom-routing-test-"));
    const server = new WebSocketServer({ host: "127.0.0.1", port: 0 });
    const sockets = new Set();
    const downloadedPaths = [];
    const previewFrames = [];
    let resetAttempts = 0;
    let resetDestination;
    const key = Buffer.alloc(32, 9);
    const report = Buffer.from("姓名,数量\n样例,42");
    function encrypt(bytes) {
      const padding = 32 - bytes.length % 32;
      const cipher = createCipheriv("aes-256-cbc", key, key.subarray(0, 16));
      cipher.setAutoPadding(false);
      return Buffer.concat([cipher.update(Buffer.concat([bytes, Buffer.alloc(padding, padding)])), cipher.final()]);
    }
    const origin = "https://ww-aibot-img-1258476243.cos.ap-guangzhou.myqcloud.com";
    const image = { msgtype: "image", image: { url: origin + "/mock-image", aeskey: key.toString("hex") } };
    const file = { msgtype: "file", file: { url: origin + "/mock-file", aeskey: key.toString("base64") } };
    let bridge;
    let timeout;
    try {
      await once(server, "listening");
      const configuration = join(dir, "channel.json");
      const workspaceFile = join(dir, "workspace.json");
      function setStreaming(enabled) {
        const temporary = workspaceFile + ".tmp";
        writeFileSync(temporary, JSON.stringify({ channels: [{ id: "TEST", replyStreaming: enabled }] }), { mode: 0o600 });
        renameSync(temporary, workspaceFile);
      }
      setStreaming(false);
      const preload = join(dir, "media-fetch.mjs");
      const downloadLog = join(dir, "downloaded.log");
      const requestLogPath = join(dir, "requests", "history.sqlite");
      await writeFile(preload, `import { appendFileSync } from "node:fs";
globalThis.fetch = async url => {
  appendFileSync(${JSON.stringify(downloadLog)}, url + "\\n");
  if (url === ${JSON.stringify(image.image.url)}) return new Response(Buffer.from("${encrypt(demoPNG).toString("base64")}", "base64"));
  if (url === ${JSON.stringify(file.file.url)}) return new Response(Buffer.from("${encrypt(report).toString("base64")}", "base64"), {
    headers: { "content-disposition": "attachment; filename*=UTF-8''%E6%8A%A5%E8%A1%A8.csv" }
  });
  throw new Error("意外的下载地址");
};
`);
      await writeFile(configuration, JSON.stringify({
        logLevel: "error",
        disabledReply,
        streamingReplies: streaming,
        streamingPreference: { path: workspaceFile, channelID: "test" },
        requestLog: {
          path: requestLogPath, channelId: "fixture", channelName: "企微回环", platform: "wecom", backendName: "自定义 CLI"
        },
        bots: [{
          id: "test", botId: "test", secret: "not-a-secret", adapter: "generic",
          allowedUsers: access === "everyone" ? ["*"] : access === "allowlist" ? ["known"] : [],
          wsUrl: "ws://127.0.0.1:" + server.address().port,
          generic: { command: [process.execPath, "-e", `
            import { writeSync } from "node:fs";
            const streaming = process.env.BOT_CHANNEL_STREAM === "1";
            const preview = value => writeSync(3, JSON.stringify(value) + "\\n");
            if (streaming) {
              preview({ text: "正在查资料", progress: true });
              setTimeout(() => preview({ text: "input" }), 900);
            }
            setTimeout(() => process.stdout.write(process.argv[1]), streaming ? 1050 : 100);
          `, "--", "input {prompt}"],
            promptVia: "arg", streamSource: "events", instructions: "# 企微专用规则\n保留字面值 $&",
            context: { directory: dir, scope: "wecom-fixture", expiryHours: 24 } }
        }]
      }), { mode: 0o600 });
      const answer = new Promise((resolve, reject) => {
        timeout = setTimeout(() => reject(new Error("企微模拟连接未返回回复。")), 5000);
        server.on("connection", socket => {
          let activeRequest = "msg";
          sockets.add(socket);
          socket.on("message", payload => {
            const frame = JSON.parse(payload);
            const requestID = frame.cmd === "aibot_send_msg" ? activeRequest : frame.headers.req_id;
            if (requestID === "reset" && frame.cmd === "aibot_send_msg") {
              resetAttempts++;
              resetDestination = [frame.body.chatid, frame.body.chat_type];
              if (streaming && resetAttempts === 1) {
                socket.send(JSON.stringify({
                  headers: { req_id: frame.headers.req_id }, errcode: 45009, errmsg: "fixture retry"
                }));
                return;
              }
            }
            socket.send(JSON.stringify({ headers: { req_id: frame.headers.req_id }, errcode: 0 }));
            if (frame.cmd === "aibot_subscribe") {
              socket.send(JSON.stringify({ cmd: "aibot_msg_callback", headers: { req_id: "msg" },
                body: { msgid: "msg", chattype: "single", from: { userid: "unknown" },
                  ...(access === "everyone" ? { msgtype: "text", text: { content: "hello" } } : image) } }));
            }
            if (frame.body?.stream && !frame.body.stream.finish) {
              previewFrames.push({ requestID, text: frame.body.stream.content });
            }
            if (frame.body?.stream?.finish || frame.cmd === "aibot_send_msg") {
              const reply = frame.body.stream?.content ?? frame.body.markdown?.content;
              if (requestID === "msg" && access === "everyone" &&
                  reply === "input " + withChannelInstructions("# 企微专用规则\n保留字面值 $&", "hello")) {
                setStreaming(streaming);
                activeRequest = "media";
                socket.send(JSON.stringify({ cmd: "aibot_msg_callback", headers: { req_id: "media" },
                  body: { msgid: "media", chattype: "group", chatid: "group", from: { userid: "unknown" }, msgtype: "mixed",
                    mixed: { msg_item: [{ msgtype: "text", text: { content: "@Test Bot 看附件" } }, image] },
                    quote: file } }));
              } else if (requestID === "media") {
                try {
                  assert.match(reply, /@Test Bot 看附件/);
                  const attachments = reply.split("\n").filter(line => line.startsWith('> {"name"'))
                    .map(line => JSON.parse(line.slice(2)));
                  downloadedPaths.push(...attachments.map(attachment => dirname(attachment.path)));
                  assert.deepEqual(attachments.map(attachment => [attachment.name, attachment.kind]),
                    [["attachment.png", "image"], ["报表.csv", "file"]]);
                } catch (error) {
                  reject(error);
                  return;
                }
                setStreaming(false);
                activeRequest = "pure";
                socket.send(JSON.stringify({ cmd: "aibot_msg_callback", headers: { req_id: "pure" },
                  body: { msgid: "pure", chattype: "group", chatid: "group", from: { userid: "unknown" }, ...image } }));
              } else if (requestID === "pure") {
                try {
                  assert.match(reply, /请查看本条消息的附件/);
                  const json = reply.split("\n").find(line => line.startsWith('> {"name"'));
                  downloadedPaths.push(dirname(JSON.parse(json.slice(2)).path));
                } catch (error) {
                  reject(error);
                  return;
                }
                activeRequest = "reset";
                socket.send(JSON.stringify({ cmd: "aibot_msg_callback", headers: { req_id: "reset" },
                  body: { msgid: "reset", chattype: streaming ? "group" : "single",
                    chatid: streaming ? "group" : undefined, from: { userid: "unknown" },
                    msgtype: "text", text: { content: streaming ? "@Test Bot /new" : "/new" } } }));
              } else resolve(reply);
            }
          });
        });
      });
      bridge = spawn(process.execPath,
        ["--import", preload, fileURLToPath(new URL("../Runtime/wecom-entry.mjs", import.meta.url)),
          join(moduleRoot, "wecom-agent-bridge/dist/index.js"), access, "start", "--config", configuration],
        { stdio: "ignore" });
      const result = await answer;
      if (access === "everyone") {
        assert.equal(result, resetReply);
        for (const requestID of ["msg", "media", "pure"]) {
          assert.equal(previewFrames.find(frame => frame.requestID === requestID)?.text, " ");
        }
        assert.ok(previewFrames.every(frame => frame.requestID !== "reset"));
        assert.equal(resetAttempts, streaming ? 2 : 1);
        assert.deepEqual(resetDestination, streaming ? ["group", 2] : ["unknown", 1]);
        assert.deepEqual(previewFrames.filter(frame => frame.text.trim()), streaming ? [
          { requestID: "media", text: "**处理进度**\n\n正在查资料" },
          { requestID: "media", text: "input" }
        ] : []);
        assert.equal(await readFile(downloadLog, "utf8"), [image.image.url, file.file.url, image.image.url, ""].join("\n"));
        assert.deepEqual(await readFile(join(downloadedPaths[0], "1-attachment.png")), demoPNG);
        assert.deepEqual(await readFile(join(downloadedPaths[1], "2-报表.csv")), report);
      } else {
        assert.equal(previewFrames.length, 0);
        if (access === "disabled") assert.equal(result, disabledReply);
        else assert.match(result, /没有使用这个 bot 的权限/);
        await assert.rejects(stat(downloadLog), { code: "ENOENT" });
      }
      const db = new DatabaseSync(requestLogPath, { readOnly: true });
      try {
        const query = db.prepare("SELECT input, reply, backend_status, delivery_status, session_id, attachments FROM requests ORDER BY rowid");
        let rows = query.all();
        for (let attempt = 0; rows.some(row => row.delivery_status === "pending") && attempt < 50; attempt++) {
          await delay(10);
          rows = query.all();
        }
        assert.ok(rows.every(row => row.delivery_status === (
          access === "everyone" && row.backend_status !== "reset" ? "submitted" : "sent"
        )));
        if (access === "everyone") {
          assert.deepEqual(rows.map(row => row.backend_status), ["success", "success", "success", "reset"]);
          assert.equal(rows[1].input, "@Test Bot 看附件");
          assert.deepEqual(JSON.parse(rows[1].attachments), ["attachment.png", "报表.csv"]);
          assert.equal(rows[1].session_id, rows[2].session_id);
          assert.notEqual(rows[streaming ? 2 : 0].session_id, rows[3].session_id);
          assert.equal(rows[3].reply, resetReply);
        } else {
          assert.equal(rows.length, 1);
          assert.equal(rows[0].input, null);
          assert.equal(rows[0].reply, result);
          assert.equal(rows[0].backend_status, access === "disabled" ? "paused" : "blocked");
        }
      } finally {
        db.close();
      }
    } finally {
      clearTimeout(timeout);
      const exiting = bridge && bridge.exitCode == null && bridge.signalCode == null ? once(bridge, "exit") : undefined;
      bridge?.kill("SIGTERM");
      for (const connection of sockets) connection.terminate();
      server.close();
      if (exiting) await exiting;
      for (const path of new Set(downloadedPaths)) await rm(path, { recursive: true, force: true });
      await rm(dir, { recursive: true, force: true });
    }
  });
}

test("企微长回复在流式窗口结束前收起旧气泡，再单独发送完整结果", { timeout: 5000 }, async () => {
  const require = createRequire(join(moduleRoot, "resolve.cjs"));
  const { WebSocketServer } = require("ws");
  const directory = await mkdtemp(join(tmpdir(), "wecom-long-reply-test-"));
  const server = new WebSocketServer({ host: "127.0.0.1", port: 0 });
  const frames = [];
  let bridge;
  let timeout;
  try {
    await once(server, "listening");
    const config = join(directory, "channel.json");
    const preload = join(directory, "clock.mjs");
    // 缩短回环测试的等待时间，保留真实桥接源码和发送流程。
    await writeFile(preload, `
const original = globalThis.setTimeout;
globalThis.setTimeout = (fn, ms, ...args) =>
  original(fn, ms > 270000 && ms <= 285000 ? 180 : ms, ...args);
`);
    await writeFile(config, JSON.stringify({
      logLevel: "error", streamingReplies: true,
      bots: [{
        id: "test", botId: "test", secret: "fixture", adapter: "generic", allowedUsers: ["*"],
        wsUrl: "ws://127.0.0.1:" + server.address().port,
        generic: {
          command: [process.execPath, "-e", `
            import { writeSync } from "node:fs";
            const preview = text => writeSync(3, JSON.stringify({ text, progress: true }) + "\\n");
            preview("已开始查找");
            setTimeout(() => preview("此增量发生在收尾之后"), 330);
            setTimeout(() => process.stdout.write("最终回答"), 450);
          `, "--", "{prompt}"],
          promptVia: "arg", streamSource: "events", timeoutMs: 3500
        }
      }]
    }));
    const complete = new Promise((resolve, reject) => {
      timeout = setTimeout(() => reject(new Error("未收到模拟长任务的最终回复。")), 3000);
      server.on("connection", socket => {
        socket.on("message", payload => {
          const frame = JSON.parse(payload);
          socket.send(JSON.stringify({ headers: { req_id: frame.headers.req_id }, errcode: 0 }));
          if (frame.cmd === "aibot_subscribe") {
            socket.send(JSON.stringify({
              cmd: "aibot_msg_callback", headers: { req_id: "long-reply" },
              body: { msgid: "long-reply", chattype: "single", from: { userid: "user" },
                msgtype: "text", text: { content: "示例长任务" } }
            }));
          } else if (frame.body?.stream) {
            const stream = frame.body.stream;
            frames.push({ finish: stream.finish, text: stream.content });
          } else if (frame.cmd === "aibot_send_msg") {
            frames.push({ complete: frame.body.markdown.content });
            resolve();
          }
        });
      });
    });
    bridge = spawn(process.execPath, [
      "--import", preload, fileURLToPath(new URL("../Runtime/wecom-entry.mjs", import.meta.url)),
      join(moduleRoot, "wecom-agent-bridge/dist/index.js"), "everyone", "start", "--config", config
    ], { stdio: "ignore" });
    await complete;
    assert.deepEqual(frames, [
      { finish: false, text: " " },
      { finish: false, text: "**处理进度**\n\n已开始查找" },
      { finish: true, text: "**处理进度**\n\n已开始查找\n\n仍在处理。完成后会另发完整回复。" },
      { complete: "最终回答" }
    ]);
  } finally {
    clearTimeout(timeout);
    const exiting = bridge && bridge.exitCode == null && bridge.signalCode == null ? once(bridge, "exit") : undefined;
    bridge?.kill("SIGTERM");
    for (const socket of server.clients) socket.terminate();
    server.close();
    if (exiting) await exiting;
    await rm(directory, { recursive: true, force: true });
  }
});
