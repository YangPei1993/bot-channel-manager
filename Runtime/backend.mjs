import { spawn } from "node:child_process";
import { mkdtemp, readFile, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { attachmentEnvKey } from "./channels/attachments.mjs";
import { sessionStore } from "./channels/conversations.mjs";
import { prepareSessionPrompt } from "./channels/instructions.mjs";
import { replyFromAgent } from "./agents.mjs";

const [kind, cli, target, targetType] = process.argv.slice(2);
const store = sessionStore([kind, cli, target, targetType, process.cwd()]);
const channelInstructions = process.env.BOT_CHANNEL_SESSION_INSTRUCTIONS;
delete process.env.BOT_CHANNEL_SESSION_INSTRUCTIONS;

function run(file, args, input) {
  return new Promise((resolve, reject) => {
    const child = spawn(file, args, { stdio: ["pipe", "pipe", "pipe"], shell: false });
    let text = "";
    let errors = "";
    const stop = () => child.kill("SIGTERM");
    process.once("SIGTERM", stop);
    process.once("SIGINT", stop);
    child.stdout.setEncoding("utf8").on("data", chunk => { text += chunk; });
    child.stderr.setEncoding("utf8").on("data", chunk => { errors = (errors + chunk).slice(-16_000); });
    child.stdin.on("error", () => {});
    child.on("error", reject);
    child.on("close", code => {
      process.removeListener("SIGTERM", stop);
      process.removeListener("SIGINT", stop);
      resolve({ code, text, errors });
    });
    child.stdin.end(input);
  });
}

async function openMausTurn(text, thread) {
  const args = [cli, "run", "--json"];
  if (thread) args.push("--thread", thread);
  else if (targetType === "name") args.push(target);
  else args.push(targetType === "room" ? "--channel" : "--bot", target);
  args.push("--on-input", "exit", "--timeout", "12m", "-");
  const { code, text: output } = await run(process.execPath, args, text);
  return { code, response: JSON.parse(output) };
}

async function replyFromOpenMausBot(text) {
  const session = await store.get();
  const thread = session?.id;
  let turn = prepareSessionPrompt(channelInstructions, text, session?.instructionsRevision);
  let { code, response } = await openMausTurn(turn.prompt, thread);
  // CLI 在查找阶段明确没有找到旧会话时，原消息尚未投递。
  if (thread && code === 2 && response.error === "no conversation with id " + thread) {
    turn = prepareSessionPrompt(channelInstructions, text);
    ({ code, response } = await openMausTurn(turn.prompt));
  }
  await store.set(response.threadId, code === 0 || code === 3 ? turn.revision : undefined);
  if (code === 5 || /needs you signed in|token expired/i.test(response.error ?? "")) {
    throw new Error("OpenMausBot 会话需要授权，请在管理工具中重新连接。");
  }
  if (code === 3) return "OpenMausBot 正在等待电脑端确认，请打开应用查看。";
  if (code !== 0) throw new Error("OpenMausBot 未能完成回复，请在应用中检查目标和模型状态。");
  if (typeof response.reply?.text === "string" && response.reply.text.trim()) return response.reply.text.trim();
  throw new Error("OpenMausBot 完成了任务，但没有返回可发送的文本。");
}

function startedThread(events) {
  for (const line of events.split("\n")) {
    try {
      const event = JSON.parse(line);
      if (event?.type === "thread.started") return event.thread_id;
    } catch {
      // CLI 输出可能包含启动提示，只有结构化的 thread.started 用来绑定会话。
    }
  }
}

async function replyFromCodex(text) {
  const directory = await mkdtemp(join(tmpdir(), "wecom-codex-"));
  try {
    const lastMessage = join(directory, "reply.txt");
    const args = ["exec", "--sandbox", "read-only", "--skip-git-repo-check", "--json",
      "--output-last-message", lastMessage];
    if (target) args.push("--model", target);
    const attachments = JSON.parse(process.env[attachmentEnvKey] ?? "[]");
    const imageArgs = attachments.filter(file => file.kind === "image").map(file => "--image=" + file.path);
    const session = await store.get();
    let turn = prepareSessionPrompt(channelInstructions, text, session?.instructionsRevision);
    const imageOptions = imageArgs.length ? [...imageArgs, "--"] : [];
    let result = await run(cli, [...args, ...(session ? ["resume", session.id] : []), ...imageOptions, "-"], turn.prompt);
    if (session && result.code !== 0 && result.errors.includes("no rollout found for thread id " + session.id)) {
      turn = prepareSessionPrompt(channelInstructions, text);
      result = await run(cli, [...args, ...imageOptions, "-"], turn.prompt);
    }
    await store.set(startedThread(result.text), result.code === 0 ? turn.revision : undefined);
    if (result.code !== 0) throw new Error("Codex 未能完成回复，请检查登录、模型和工作目录。");
    const final = (await readFile(lastMessage, "utf8")).trim();
    if (!final) throw new Error("Codex 没有返回可发送的文本。");
    return final;
  } finally {
    await rm(directory, { recursive: true, force: true });
  }
}

try {
  process.stdin.setEncoding("utf8");
  let input = "";
  for await (const chunk of process.stdin) input += chunk;
  if (!input.trim()) throw new Error("收到的消息为空。");
  let reply;
  if (kind === "openmausbot") reply = await replyFromOpenMausBot(input);
  else if (kind === "codex") reply = await replyFromCodex(input);
  else reply = await replyFromAgent(kind, cli, target, input, store, run, channelInstructions);
  process.stdout.write(reply + "\n");
} catch (error) {
  const message = error instanceof SyntaxError ? "AI 返回的内容无法解析。" : error.message;
  process.stderr.write(message + "\n");
  process.exitCode = 1;
}
