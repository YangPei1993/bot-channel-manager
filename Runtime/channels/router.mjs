import { spawn } from "node:child_process";
import { prepareAttachmentTurn } from "./attachments.mjs";
import { resetReply, sequenceConversation } from "./conversations.mjs";
import { withChannelInstructions } from "./instructions.mjs";
import { pausedReply } from "./policy.mjs";
import { backendFailure } from "./request-log.mjs";
import { observePreview, streamFlag, streamingEnabled } from "./streaming.mjs";

export function splitText(text, limit = 3500) {
  const replies = [];
  let chunk = "";
  for (const character of text) {
    if (chunk.length + character.length > limit) {
      replies.push(chunk);
      chunk = "";
    }
    chunk += character;
  }
  if (chunk) replies.push(chunk);
  return replies;
}

export function runCommand(config, prompt, stopSignal, conversation, receivedAt = Date.now(), attachments = [], audit, update) {
  return sequenceConversation(config.generic.context, conversation, attachments.length ? undefined : prompt, async (env, reset) => {
    audit?.bindSession(env);
    if (reset) {
      audit?.finish("reset");
      return resetReply;
    }
    const turn = await prepareAttachmentTurn(prompt, attachments, env, stopSignal);
    if (turn.reply) {
      audit?.finish("attachment_failed");
      return turn.reply;
    }
    if (turn.files) audit?.attachments(turn.files);
    audit?.start();
    const answer = await spawnCommand(config, withChannelInstructions(config.generic.instructions, turn.prompt),
      stopSignal, turn.env, update);
    audit?.finish("success");
    return answer + (turn.footer ?? "");
  }, () => receivedAt);
}

function spawnCommand(config, prompt, stopSignal, env, update) {
  const { command, promptVia, timeoutMs, streamSource } = config.generic;
  const previews = update && streamSource === "events";
  const args = promptVia === "stdin"
    ? command.slice(1) : command.slice(1).map(argument => argument.replaceAll("{prompt}", () => prompt));
  const signal = AbortSignal.any([stopSignal, AbortSignal.timeout(timeoutMs)]);
  return new Promise((resolve, reject) => {
    const child = spawn(command[0], args, {
      cwd: config.workDir,
      env: { ...env, [streamFlag]: previews ? "1" : "0" },
      shell: false,
      signal,
      stdio: ["pipe", "pipe", "ignore", previews ? "pipe" : "ignore"]
    });
    let output = "";
    child.stdout.setEncoding("utf8").on("data", chunk => {
      output += chunk.slice(0, Math.max(0, 24_000 - output.length));
    });
    observePreview(child, streamSource, update);
    child.stdin.on("error", () => {});
    child.on("error", reject);
    child.on("close", code => {
      if (code === 0 && output.trim()) resolve(output.trim());
      else reject(new Error("AI 后端未返回有效回复。"));
    });
    child.stdin.end(promptVia === "stdin" ? prompt : undefined);
  });
}

export function createRouter(config, signal, log, execute = runCommand, requestLog) {
  const allowed = new Set(config.allowedUsers);
  const processed = new Set();
  const notified = new Set();
  const pending = [];
  let active = false;

  function remember(set, key) {
    if (set.has(key)) return false;
    if (set.size === 2048) set.delete(set.values().next().value);
    set.add(key);
    return true;
  }

  async function reply(message, text, streaming) {
    if (signal.aborted) {
      streaming?.cancel();
      return;
    }
    message.audit?.prepareReply(text);
    try {
      if (streaming) await streaming.finish(text);
      else await message.reply(text);
      message.audit?.deliver("sent");
    } catch (error) {
      message.audit?.deliver(signal.aborted || error?.name === "AbortError" ? "interrupted" : "failed");
      if (!signal.aborted) log("回复发送失败，请检查机器人发消息的权限与网络。");
    }
  }

  async function drain() {
    if (active) return;
    active = true;
    try {
      while (pending.length && !signal.aborted) {
        const message = pending.shift();
        const streaming = message.streaming && streamingEnabled(config) ? message.streaming() : undefined;
        const isReset = !message.attachments?.length && message.text?.trim() === "/new";
        const stopTyping = isReset ? undefined : message.onStart?.();
        let answer;
        try {
          answer = await execute(config, message.text ?? "", signal, message.conversation,
            message.receivedAt, message.attachments, message.audit, streaming?.update);
        } catch (error) {
          message.audit?.finish(signal.aborted ? "interrupted" : backendFailure(error));
          if (signal.aborted) {
            streaming?.cancel();
            break;
          }
          log("AI 后端执行失败，请检查机器人配置、授权和运行状态。");
          answer = "AI 暂时无法回答，请让管理员检查后端配置。";
        } finally {
          await stopTyping?.();
        }
        await reply(message, answer, streaming);
      }
    } finally {
      active = false;
    }
  }

  return function accept(message) {
    if (signal.aborted || (!message.text?.trim() && !message.attachments?.length) ||
        !message.key || !message.user || !remember(processed, message.key)) return;
    const blocked = config.access === "allowlist" && !allowed.has(message.user);
    const paused = config.access === "disabled";
    const receivedAt = Date.now();
    message = { ...message, receivedAt, audit: requestLog?.begin({ ...message, receivedAt }, !blocked && !paused) };
    if (paused) {
      message.audit?.finish("paused");
      void reply(message, pausedReply(config.disabledReply));
      return;
    }
    if (blocked) {
      message.audit?.finish("blocked");
      if (message.private && remember(notified, message.user)) {
        void reply(message, "当前账号尚未加入白名单。你的用户 ID 为 " + message.user + "。");
      }
      return;
    }
    if (pending.length >= 24) {
      message.audit?.finish("busy");
      void reply(message, "当前请求较多，请稍后再试。");
      return;
    }
    pending.push(message);
    void drain();
  };
}
