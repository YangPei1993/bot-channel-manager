import { readFile, realpath } from "node:fs/promises";
import { registerHooks } from "node:module";
import { pathToFileURL } from "node:url";
import { pausedReply } from "./channels/policy.mjs";
import { configureWecomRequestLog } from "./channels/request-log.mjs";

const [entry, access, ...args] = process.argv.slice(2);

function patchBridge(url, edits, preference, streamSource) {
  const imports = [
    ["sequenceConversation as bridgeSequence, resetReply as bridgeResetReply", "conversations"],
    ["wecomCommandPrompt", "wecom-commands"],
    ["withChannelInstructions", "instructions"],
    ["prepareAttachmentTurn", "attachments"],
    ["wecomAttachments", "wecom-media"],
    ["wecomRequestLog, backendFailure", "request-log"],
    ["observePreview, streamFlag, streamingEnabled", "streaming"],
    ["closeWecomStream, scheduleWecomStreamClose", "wecom-stream-lifecycle"]
  ].map(([names, module]) => "import { " + names + " } from " +
    JSON.stringify(new URL("./channels/" + module + ".mjs", import.meta.url).href) + ";\n").join("");
  registerHooks({
    load(moduleURL, context, nextLoad) {
      const loaded = nextLoad(moduleURL, context);
      if (moduleURL !== url) return loaded;
      let source = typeof loaded.source === "string" ? loaded.source : Buffer.from(loaded.source).toString("utf8");
      for (const [pattern, replacement] of edits) {
        if ([...source.matchAll(pattern)].length !== 1) {
          throw new Error("企微桥接版本与当前会话设置不兼容。");
        }
        source = source.replace(pattern, () => replacement);
      }
      return {
        ...loaded,
        source: source.replace(/^(?:#![^\n]*\n)?/, header => header + imports
          + "const streamingSettings = " + JSON.stringify(preference) + ";\n"
          + "const channelStreamSource = " + JSON.stringify(streamSource) + ";\n")
      };
    }
  });
}

const conversationEdits = [
  [/this\.onMessage\?\.\(\{\s*msgid,\s*prompt,/g,
    "this.onMessage?.({ msgid, prompt, attachments: wecomAttachments(body),"],
  [/if \(msg\.replyContext\.hasMedia && !prompt\) \{[^}]+\}\s*if \(!prompt\.trim\(\)\)/g,
    "if (!prompt.trim() && !msg.attachments.length)"],
  [/await orchestrator\.finish\("\\uFF08\\u7A7A\\u6D88\\u606F\\uFF09"\);/g,
    'msg.audit?.finish("skipped"); await orchestrator.finish("（空消息）");'],
  [/if \(msg\.replyContext\.chattype === "group"\) \{/g,
    'if (msg.replyContext.chattype === "group" && prompt.trim()) {'],
  [/await orchestrator\.sendPlaceholder\(\);/g,
    "const rawPrompt = wecomCommandPrompt(msg.prompt, msg.replyContext.chattype); "
      + 'if (msg.attachments.length || rawPrompt.trim() !== "/new") await orchestrator.sendPlaceholder();'],
  [/prompt,\s*sessionId: msg\.replyContext\.chatid,/g,
    "prompt, audit: msg.audit, attachments: msg.attachments, "
      + 'streamPreview: streamingEnabled(streamingSettings) ? (text, progress) => { '
      + 'const display = progress ? "**处理进度**\\n\\n" + text : text; '
      + "if (Buffer.byteLength(display) <= 20480) void orchestrator.pushChunk(display); } : undefined, "
      + "rawPrompt, sessionId: msg.replyContext.chatid,"],
  [/const args = this\.opts\.promptVia === "arg" \? this\.opts\.command\.map\([^\n]+\) : this\.opts\.command;/g,
    ""],
  [/this\.run\(args, msg\.workDir \?\? this\.opts\.workDir, msg\.prompt\)/g,
    "bridgeSequence(this.opts.context, msg.sessionId, msg.attachments?.length ? undefined : msg.rawPrompt ?? msg.prompt, "
      + "async (environment, reset) => { "
      + "msg.audit?.bindSession(environment); "
      + 'if (reset) { msg.audit?.finish("reset"); return { code: 0, stdout: bridgeResetReply, stderr: "" }; } '
      + "const turn = await prepareAttachmentTurn(msg.prompt, msg.attachments ?? [], environment, AbortSignal.timeout(this.opts.timeoutMs)); "
      + 'if (turn.reply) { msg.audit?.finish("attachment_failed"); return { code: 0, stdout: turn.reply, stderr: "" }; } '
      + "if (turn.files) msg.audit?.attachments(turn.files); "
      + "const prompt = withChannelInstructions(this.opts.instructions, turn.prompt); "
      + 'const args = this.opts.promptVia === "arg" ? this.opts.command.map(arg => arg.replaceAll("{prompt}", () => prompt)) : this.opts.command; '
      + "msg.audit?.start(); "
      + "const result = await this.run(args, msg.workDir ?? this.opts.workDir, prompt, turn.env, msg.streamPreview); "
      + 'msg.audit?.finish(result.code === 0 && result.stdout.trim() ? "success" : "failed"); '
      + 'if (result.code === 0 && turn.footer) result.stdout = result.stdout.trimEnd() + turn.footer; return result; })'],
  [/run\(args, cwd, stdinText\) \{\s*return new Promise\(\(resolve, reject\) => \{\s*const child = spawn2\(args\[0\], args\.slice\(1\), \{\s*cwd,\s*env: \{ \.\.\.process\.env, NO_COLOR: "1", TERM: "dumb" \},\s*shell: false\s*\}\);/g,
    "run(args, cwd, stdinText, environment, update) { return new Promise((resolve, reject) => { "
      + 'const events = update && channelStreamSource === "events"; '
      + "const child = spawn2(args[0], args.slice(1), { cwd, shell: false, "
      + 'env: { ...environment, [streamFlag]: events ? "1" : "0", NO_COLOR: "1", TERM: "dumb" }, '
      + 'stdio: ["pipe", "pipe", "pipe", events ? "pipe" : "ignore"] }); '
      + "observePreview(child, channelStreamSource, update, true);"],
  [/this\.log\.error\(`Message \$\{msg\.msgid\} failed: \$\{err\.message\}`\);/g,
    "msg.audit?.finish(backendFailure(err)); this.log.error(`Message ${msg.msgid} failed: ${err.message}`);"],
  [/this\.inflight\.add\(msg\.msgid\);\s*try \{\s*const orchestrator = new ReplyOrchestrator/g,
    "this.inflight.add(msg.msgid); let orchestrator; try { orchestrator = new ReplyOrchestrator"],
  [/try \{\s*const orchestrator = new ReplyOrchestrator\(this\.makeTransport\(\), msg, this\.log\);\s*await orchestrator\.finish\(`/g,
    "try { orchestrator ??= new ReplyOrchestrator(this.makeTransport(), msg, this.log); await orchestrator.finish(`"],
  [/this\.placeholderSent = true;/g,
    "this.placeholderSent = true; this.streamDeadline = scheduleWecomStreamClose(this, STREAM_SAFE_TIMEOUT_MS);"],
  [/if \(this\.finished \|\| fullText === this\.lastSentContent\) return;/g,
    "if (this.finished || !this.placeholderSent || fullText === this.lastSentContent) return;"],
  [/async finish\(content\) \{\s*if \(this\.finished\) return;\s*this\.finished = true;/g,
    "async finish(content) { if (this.finished) return; this.finished = true; "
      + "clearTimeout(this.streamDeadline); this.msg.audit?.prepareReply(content);"],
  [/const streamSafe = elapsed < STREAM_SAFE_TIMEOUT_MS;/g,
    "const streamSafe = elapsed < STREAM_SAFE_TIMEOUT_MS && Buffer.byteLength(content) <= 20480;"],
  [/await this\.sendAsyncWithRetry\(content\);/g,
    'await closeWecomStream(this, "完整回复将另发一条消息。"); await this.sendAsyncWithRetry(content);'],
  [/this\.lastSentContent = fullText;/g,
    'if (!this.lastSentContent) this.log.info("已发送首段流式内容。"); this.lastSentContent = fullText;'],
  [/this\.log\.info\(`Stream reply finished /g,
    'this.msg.audit?.deliver("submitted"); this.log.info(`Stream reply finished '],
  [/this\.log\.info\(`Async reply sent /g,
    'this.msg.audit?.deliver("sent"); this.log.info(`Async reply sent '],
  [/this\.log\.error\("Async reply exhausted all retries, giving up"\);/g,
    'this.msg.audit?.deliver("failed"); this.log.error("Async reply exhausted all retries, giving up");']
];

process.argv.splice(1, process.argv.length - 1, entry, ...args);
try {
  const url = pathToFileURL(await realpath(entry)).href;
  // 在固定版本的企微桥接里保留原始消息和会话标识。
  const allowed = access === "everyone"
    ? 'this.allowedUsers.includes("*") || this.allowedUsers.includes(userid)' : "this.allowedUsers.includes(userid)";
  const deniedStatus = access === "disabled" ? "paused" : "blocked";
  const edits = [...conversationEdits, [/if \(!this\.allowedUsers\.includes\(userid\)\) \{/g,
    "const allowed = " + allowed + "; "
      + "msg.audit = wecomRequestLog?.begin({ user: userid, conversation: msg.replyContext.chatid, "
      + "text: msg.prompt, attachments: msg.attachments }, allowed); "
      + "if (!allowed) { msg.audit?.finish(" + JSON.stringify(deniedStatus) + ");"]];
  let config;
  if (args[0] === "start" || access === "disabled") {
    config = JSON.parse(await readFile(args.at(-1), "utf8"));
    if (args[0] === "start") {
      const bot = config.bots?.[0];
      configureWecomRequestLog(config.requestLog, [bot?.botId, bot?.secret]);
    }
    if (access === "disabled") {
      edits.push([/await orchestrator\.finish\(\s*\x60\\u26D4[^\x60]*allowedUsers[^\x60]*\x60\s*\);/g,
        "await orchestrator.finish(" + JSON.stringify(pausedReply(config.disabledReply)) + ");"]);
    }
  }
  patchBridge(url, edits, { streamingReplies: config?.streamingReplies, streamingPreference: config?.streamingPreference },
    config?.bots?.[0]?.generic?.streamSource === "events" ? "events" : "stdout");
  await import(url);
} catch {
  console.error("配置错误：无法启动企微桥接，请核对已安装的桥接版本。");
  process.exitCode = 1;
}
