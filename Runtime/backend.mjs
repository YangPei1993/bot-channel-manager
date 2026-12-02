import { spawn } from "node:child_process";
import { mkdtemp, readFile, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";

const [kind, cli, target, targetType] = process.argv.slice(2);

function run(file, args, input) {
  return new Promise((resolve, reject) => {
    const child = spawn(file, args, { stdio: ["pipe", "pipe", "pipe"], shell: false });
    let text = "";
    const stop = () => child.kill("SIGTERM");
    process.once("SIGTERM", stop);
    process.once("SIGINT", stop);
    child.stdout.setEncoding("utf8").on("data", chunk => { text += chunk; });
    child.stderr.resume();
    child.stdin.on("error", () => {});
    child.on("error", reject);
    child.on("close", code => {
      process.removeListener("SIGTERM", stop);
      process.removeListener("SIGINT", stop);
      resolve({ code, text });
    });
    child.stdin.end(input);
  });
}

async function replyFromOpenMausBot(text) {
  const args = [cli, "run", "--json"];
  if (targetType === "name") args.push(target);
  else args.push(targetType === "room" ? "--channel" : "--bot", target);
  args.push("--on-input", "exit", "--timeout", "12m", "-");
  const result = await run(process.execPath, args, text);
  const response = JSON.parse(result.text);
  if (result.code === 5 || /needs you signed in|token expired/i.test(response.error ?? "")) {
    throw new Error("OpenMausBot 会话需要授权，请在管理工具中重新连接。");
  }
  if (result.code === 3) return "OpenMausBot 正在等待电脑端确认，请打开应用查看。";
  if (result.code !== 0) throw new Error("OpenMausBot 未能完成回复，请在应用中检查目标和模型状态。");
  // 从 CLI 的结果中读取最终文本，避免把任务元数据转发到企微。
  if (typeof response.reply?.text === "string" && response.reply.text.trim()) return response.reply.text.trim();
  throw new Error("OpenMausBot 完成了任务，但没有返回可发送的文本。");
}

async function replyFromCodex(text) {
  const directory = await mkdtemp(join(tmpdir(), "wecom-codex-"));
  try {
    const lastMessage = join(directory, "reply.txt");
    const args = ["exec", "--sandbox", "read-only", "--skip-git-repo-check",
      "--output-last-message", lastMessage];
    if (target) args.push("--model", target);
    args.push("-");
    const result = await run(cli, args, text);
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
  const reply = kind === "openmausbot" ? await replyFromOpenMausBot(input) : await replyFromCodex(input);
  process.stdout.write(reply + "\n");
} catch (error) {
  const message = error instanceof SyntaxError ? "AI 返回的内容无法解析。" : error.message;
  process.stderr.write(message + "\n");
  process.exitCode = 1;
}
