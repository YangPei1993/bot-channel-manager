import { prepareSessionPrompt } from "./channels/instructions.mjs";

const names = {
  claude: "Claude Code",
  gemini: "Gemini CLI",
  opencode: "OpenCode",
  cursor: "Cursor Agent"
};

export function agentArguments(kind, model, session, prompt, streaming = false) {
  const selectedModel = model ? ["--model", model] : [];
  switch (kind) {
    case "claude":
      return ["--print", "--output-format", streaming ? "stream-json" : "json", "--permission-mode", "plan",
        ...(streaming ? ["--verbose", "--include-partial-messages"] : []),
        ...selectedModel, ...(session ? ["--resume", session] : []), "--", prompt];
    case "gemini":
      return ["--output-format", "stream-json", "--approval-mode", "plan",
        ...selectedModel, ...(session ? ["--resume", session] : []), "--prompt=" + prompt];
    case "opencode":
      return ["run", "--format", "json", "--agent", "plan",
        ...selectedModel, ...(session ? ["--session", session] : []), "--", prompt];
    case "cursor":
      return ["--print", "--output-format", "json", "--mode", "ask",
        ...selectedModel, ...(session ? ["--resume", session] : []), "--", prompt];
    default:
      throw new Error("不支持的 AI 后端。");
  }
}

function readEvents(output) {
  try {
    return [JSON.parse(output)];
  } catch {
    return output.split("\n").flatMap(line => {
      try { return [JSON.parse(line)]; } catch { return []; }
    });
  }
}

export function parseAgentOutput(kind, output) {
  const events = readEvents(output).filter(event => event && typeof event === "object");
  const result = events.findLast(event => event.type === "result");
  if (kind === "claude" || kind === "cursor") {
    return {
      id: result?.session_id,
      text: result?.result,
      failed: result?.is_error || (result?.subtype && result.subtype !== "success")
    };
  }
  if (kind === "gemini") {
    const init = events.find(event => event.type === "init");
    return {
      id: init?.session_id ?? events[0]?.session_id,
      text: events.filter(event => event.type === "message" && event.role === "assistant")
        .map(event => event.content ?? "").join("") || events[0]?.response,
      failed: result?.status === "error" || result?.is_error || Boolean(events[0]?.error)
    };
  }
  if (kind === "opencode") {
    return {
      id: events.find(event => typeof event.sessionID === "string")?.sessionID,
      text: events.filter(event => event.type === "text" && typeof event.part?.text === "string")
        .map(event => event.part.text).join("\n\n"),
      failed: events.some(event => event.type === "error")
    };
  }
  throw new Error("不支持的 AI 后端。");
}

function observeAgent(kind, preview) {
  let text = "";
  return event => {
    let delta;
    if (kind === "gemini" && event?.type === "message" && event.role === "assistant") {
      if (typeof event.content === "string") delta = event.content;
    } else if (kind === "opencode" && event?.type === "text" && typeof event.part?.text === "string") {
      delta = (text ? "\n\n" : "") + event.part.text;
    } else if (kind === "claude" && event?.type === "stream_event" && event.event?.type === "content_block_delta" &&
               event.event.delta?.type === "text_delta") {
      delta = event.event.delta.text;
    }
    if (typeof delta !== "string" || !delta || text.length >= 24_000) return;
    text += delta;
    preview(text);
  };
}

export async function replyFromAgent(kind, cli, model, prompt, store, run, instructions, preview) {
  const session = await store.get();
  const turn = prepareSessionPrompt(instructions, prompt, session?.instructionsRevision);
  const { code, text: output, errors = "" } = await run(cli,
    agentArguments(kind, model, session?.id, turn.prompt, Boolean(preview)), "", preview && observeAgent(kind, preview));
  const { id, text, failed } = parseAgentOutput(kind, output);
  const needsTrust = /Workspace Trust Required|Approval mode overridden.*not trusted/i.test(errors);
  const succeeded = code === 0 && !failed && !needsTrust && typeof text === "string" && text.trim().length > 0;
  await store.set(id, succeeded ? turn.revision : undefined);
  if (needsTrust) {
    throw new Error(names[kind] + " 需要先在终端确认所选工作目录。");
  }
  if (kind === "gemini" && /UNSUPPORTED_CLIENT|IneligibleTierError/i.test(errors)) {
    throw new Error("Gemini CLI 当前登录方式与这个客户端不兼容。请在终端升级 CLI 或重新选择验证方式。");
  }
  if (!succeeded) {
    throw new Error(names[kind] + " 未返回有效回复。请在终端检查登录、模型和工作目录。");
  }
  return text.trim();
}
