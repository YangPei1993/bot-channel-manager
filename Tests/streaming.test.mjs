import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { once } from "node:events";
import { mkdtemp, readFile, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { setTimeout as delay } from "node:timers/promises";
import { fileURLToPath } from "node:url";
import { test } from "node:test";
import { createRouter, runCommand } from "../Runtime/channels/router.mjs";

const backend = fileURLToPath(new URL("../Runtime/backend.mjs", import.meta.url));

test("渠道关闭时一次发送，开启时转发同一条请求的 stdout 增量", async () => {
  for (const enabled of [false, true]) {
    const config = {
      access: "everyone", allowedUsers: [], streamingReplies: enabled, workDir: tmpdir(),
      generic: {
        command: [process.execPath, "-e",
          "process.stdout.write('第一段'); setTimeout(() => process.stdout.write('第二段'), 60)"],
        promptVia: "stdin", streamSource: "stdout", timeoutMs: 3000
      }
    };
    const observed = [];
    const result = await new Promise(resolve => {
      createRouter(config, new AbortController().signal, assert.fail)({
        key: "message", user: "known", text: "示例", conversation: "会话",
        reply: async text => resolve(text),
        streaming: () => ({ update: text => observed.push(text), finish: async text => resolve(text) })
      });
    });
    assert.equal(result, "第一段第二段");
    assert.deepEqual(observed, enabled ? ["第一段", "第一段第二段"] : []);
  }
});

test("Codex 流式运行应用渠道权限，保留图片及续聊，忽略工具输出", async () => {
  const directory = await mkdtemp(join(tmpdir(), "channel-codex-stream-"));
  const cli = join(directory, "cli.mjs");
  const imageLog = join(directory, "image");
  try {
    await writeFile(cli, `#!/usr/bin/env node
import assert from "node:assert/strict";
import { createInterface } from "node:readline";
import { appendFileSync, existsSync, readFileSync, writeFileSync } from "node:fs";
assert.ok(process.argv.includes("app-server"));
const sandbox = readFileSync("sandbox-mode", "utf8");
const threadId = "cabefdec-41c7-4c8c-a39d-13518b8fdb91";
const turnId = "turn-1";
const item = { id: "assistant", type: "agentMessage", phase: "final_answer", text: "" };
const emit = value => console.log(JSON.stringify(value));
for await (const line of createInterface({ input: process.stdin })) {
  const { id, method, params } = JSON.parse(line);
  if (method === "initialize") emit({ id, result: {} });
  if (method === "thread/start" || method === "thread/resume") {
    assert.equal(params.sandbox, sandbox);
    assert.equal(params.approvalPolicy, "never");
    if (method === "thread/resume") assert.equal(params.threadId, threadId);
    appendFileSync("calls", method + "\\n");
    emit({ id, result: { thread: { id: threadId } } });
  }
  if (method === "turn/start") {
    assert.equal(params.threadId, threadId);
    assert.equal(params.sandboxPolicy.type, sandbox === "danger-full-access" ? "dangerFullAccess" : "readOnly");
    assert.equal(params.approvalPolicy, "never");
    assert.equal(params.input[0].type, "text");
    if (params.input.length > 1) {
      assert.equal(params.input[1].type, "localImage");
      assert.ok(existsSync(params.input[1].path));
      writeFileSync("image", params.input[1].path);
    }
    emit({ id, result: { turn: { id: turnId } } });
    const progress = { ...item, id: "progress", phase: "commentary" };
    emit({ method: "item/started", params: { threadId, turnId, item: progress } });
    emit({ method: "item/agentMessage/delta", params: { threadId, turnId, itemId: progress.id, delta: "正在查资料" } });
    emit({ method: "item/completed", params: { threadId, turnId, item: { ...progress, text: "正在查资料" } } });
    emit({ method: "item/started", params: { threadId, turnId, item } });
    emit({ method: "item/agentMessage/delta", params: { threadId, turnId, itemId: item.id, delta: "第一段" } });
    emit({ method: "item/reasoning/textDelta", params: { threadId, turnId, delta: "不可发出" } });
    await new Promise(resolve => setTimeout(resolve, 40));
    emit({ method: "item/agentMessage/delta", params: { threadId, turnId, itemId: item.id, delta: "第二段" } });
    emit({ method: "item/completed", params: { threadId, turnId, item: { ...item, text: "第一段第二段" } } });
    emit({ method: "turn/completed", params: { threadId, turn: { id: turnId, status: "completed" } } });
  }
}
`, { mode: 0o700 });
    await writeFile(join(directory, "sandbox-mode"), "read-only");
    const config = {
      workDir: directory,
      generic: { command: [process.execPath, backend, "codex", cli, ""], streamSource: "events",
        promptVia: "stdin", timeoutMs: 3500, context: { directory, scope: "codex-stream", expiryHours: 24 } }
    };
    const signal = new AbortController().signal;
    for (const prompt of ["首轮", "续聊"]) {
      const events = [];
      const files = prompt === "首轮" ? [{
        name: "截图.png", load: async () => ({ bytes: Buffer.from("89504e470d0a1a0a", "hex") })
      }] : [];
      const answer = await runCommand(config, prompt, signal, "chat", Date.now(), files, undefined, text => events.push(text));
      assert.equal(answer, "第一段第二段");
      assert.deepEqual(events, ["第一段", "第一段第二段"]);
    }
    assert.equal(await readFile(join(directory, "calls"), "utf8"), "thread/start\nthread/resume\n");
    assert.match(await readFile(imageLog, "utf8"), /截图\.png$/u);
    const child = spawn(process.execPath, [backend, "codex", cli], {
      cwd: directory, env: { ...process.env, BOT_CHANNEL_STREAM: "1" },
      stdio: ["pipe", "pipe", "inherit", "pipe"]
    });
    let delivered = "";
    child.stdio[3].setEncoding("utf8").on("data", data => { delivered += data; });
    child.stdout.resume();
    child.stdin.end("查看进展");
    assert.deepEqual(await once(child, "close"), [0, null]);
    assert.deepEqual(delivered.trim().split("\n").map(line => JSON.parse(line)), [
      { text: "正在查资料", progress: true },
      { text: "第一段", progress: false },
      { text: "第一段第二段", progress: false }
    ]);
    await writeFile(join(directory, "sandbox-mode"), "danger-full-access");
    const fullConfig = { ...config, generic: { ...config.generic,
      command: [...config.generic.command, "", "danger-full-access"] } };
    const previews = [];
    const fullAnswer = await runCommand(fullConfig, "切换权限后续聊", signal, "chat", Date.now(), [], undefined,
      text => previews.push(text));
    assert.equal(fullAnswer, "第一段第二段");
    assert.deepEqual(previews, ["第一段", "第一段第二段"]);
    assert.equal(await readFile(join(directory, "calls"), "utf8"), "thread/start\nthread/resume\nthread/start\nthread/resume\n");
  } finally {
    const storedImage = await readFile(imageLog, "utf8").catch(() => "");
    if (storedImage) await rm(dirname(storedImage), { recursive: true, force: true });
    await rm(directory, { recursive: true, force: true });
  }
});

test("Codex 完整访问在普通回复中关闭沙箱审批", async () => {
  const directory = await mkdtemp(join(tmpdir(), "channel-codex-full-"));
  const cli = join(directory, "cli.mjs");
  try {
    await writeFile(cli, `#!/usr/bin/env node
import assert from "node:assert/strict";
import { writeFileSync } from "node:fs";
const args = process.argv.slice(2);
assert.equal(args[0], "exec");
assert.equal(args[args.indexOf("--sandbox") + 1], "danger-full-access");
assert.equal(args[args.indexOf("-c") + 1], 'approval_policy="never"');
for await (const chunk of process.stdin) {}
writeFileSync(args[args.indexOf("--output-last-message") + 1], "普通回复");
`, { mode: 0o700 });
    const config = { workDir: directory, generic: {
      command: [process.execPath, backend, "codex", cli, "", "", "danger-full-access"],
      promptVia: "stdin", timeoutMs: 2500
    } };
    assert.equal(await runCommand(config, "示例", new AbortController().signal), "普通回复");
  } finally {
    await rm(directory, { recursive: true, force: true });
  }
});

test("OpenMausBot 只转发本次任务的正文事件，最终回复从原命令取得", async () => {
  const directory = await mkdtemp(join(tmpdir(), "channel-openmaus-stream-"));
  const cli = join(directory, "cli.mjs");
  try {
    await writeFile(cli, `
const threadId = "aaaafdec-41c7-4c8c-a39d-13518b8fdb91";
if (process.argv[2] === "run") {
  for await (const _ of process.stdin) {}
  console.error(JSON.stringify({ event: "started", threadId, since: Date.now() }));
  await new Promise(resolve => setTimeout(resolve, 400));
  console.log(JSON.stringify({ threadId, reply: { text: "正式结果" } }));
} else if (process.argv[2] === "events") {
  const event = { type: "content.delta", streamKind: "assistant_text", threadId, turnId: "turn-1", eventId: "e1" };
  const send = event => console.log(JSON.stringify({ kind: "runtime", event }));
  send({ ...event, threadId: "另一个会话", delta: "其他会话正文" });
  send({ ...event, streamKind: "reasoning_text", delta: "内部推理" });
  send({ ...event, delta: "正文片段" });
  send({ ...event, delta: "重复正文" });
  await new Promise(resolve => setTimeout(resolve, 3000));
}
`);
    const config = { workDir: directory,
      generic: { command: [process.execPath, backend, "openmausbot", cli, "Bot", "name"], streamSource: "events",
        promptVia: "stdin", timeoutMs: 2500 } };
    const events = [];
    const answer = await runCommand(config, "模拟消息", new AbortController().signal, "chat", Date.now(), [],
      undefined, text => events.push(text));
    assert.equal(answer, "正式结果");
    assert.deepEqual(events, ["正文片段"]);
  } finally {
    await rm(directory, { recursive: true, force: true });
  }
});
