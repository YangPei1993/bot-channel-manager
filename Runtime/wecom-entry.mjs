import { readFile, realpath } from "node:fs/promises";
import { registerHooks } from "node:module";
import { pathToFileURL } from "node:url";
import { pausedReply } from "./channels/policy.mjs";

const [entry, access, ...args] = process.argv.slice(2);

function patchBridge(url, edits) {
  const conversationModule = new URL("./channels/conversations.mjs", import.meta.url).href;
  const commandsModule = new URL("./channels/wecom-commands.mjs", import.meta.url).href;
  const instructionsModule = new URL("./channels/instructions.mjs", import.meta.url).href;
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
        source: source.replace(/^(?:#![^\n]*\n)?/, header => header
          + "import { sequenceConversation as bridgeSequence, resetReply as bridgeResetReply } from "
          + JSON.stringify(conversationModule) + ";\n"
          + "import { wecomCommandPrompt } from " + JSON.stringify(commandsModule) + ";\n"
          + "import { withChannelInstructions } from " + JSON.stringify(instructionsModule) + ";\n")
      };
    }
  });
}

const conversationEdits = [
  [/prompt,\s*sessionId: msg\.replyContext\.chatid,/g,
    "prompt, rawPrompt: wecomCommandPrompt(msg.prompt, msg.replyContext.chattype), sessionId: msg.replyContext.chatid,"],
  [/async handleMessage\(msg, _onDelta\) \{/g,
    "async handleMessage(msg, _onDelta) { "
      + "msg = { ...msg, rawPrompt: msg.rawPrompt ?? msg.prompt, "
      + "prompt: withChannelInstructions(this.opts.instructions, msg.prompt) };"],
  [/a\.replaceAll\("\{prompt\}", msg\.prompt\)/g, 'a.replaceAll("{prompt}", () => msg.prompt)'],
  [/this\.run\(args, msg\.workDir \?\? this\.opts\.workDir, msg\.prompt\)/g,
    "bridgeSequence(this.opts.context, msg.sessionId, msg.rawPrompt ?? msg.prompt, (environment, reset) => "
      + 'reset ? { code: 0, stdout: bridgeResetReply, stderr: "" } '
      + ": this.run(args, msg.workDir ?? this.opts.workDir, msg.prompt, environment))"],
  [/run\(args, cwd, stdinText\) \{\s*return new Promise\(\(resolve, reject\) => \{\s*const child = spawn2\(args\[0\], args\.slice\(1\), \{\s*cwd,\s*env: \{ \.\.\.process\.env,/g,
    "run(args, cwd, stdinText, environment) { return new Promise((resolve, reject) => { "
      + "const child = spawn2(args[0], args.slice(1), { cwd, env: { ...environment,"]
];

process.argv.splice(1, process.argv.length - 1, entry, ...args);
try {
  const url = pathToFileURL(await realpath(entry)).href;
  // 在固定版本的企微桥接里保留原始消息和会话标识。
  const edits = [...conversationEdits];
  if (access === "everyone") {
    edits.push([/if \(!this\.allowedUsers\.includes\(userid\)\) \{/g,
      'if (!this.allowedUsers.includes("*") && !this.allowedUsers.includes(userid)) {']);
  } else if (access === "disabled") {
    const config = JSON.parse(await readFile(args.at(-1), "utf8"));
    edits.push([/await orchestrator\.finish\(\s*\x60\\u26D4[^\x60]*allowedUsers[^\x60]*\x60\s*\);/g,
      "await orchestrator.finish(" + JSON.stringify(pausedReply(config.disabledReply)) + ");"]);
  }
  patchBridge(url, edits);
  await import(url);
} catch {
  console.error("配置错误：无法启动企微桥接，请核对已安装的桥接版本。");
  process.exitCode = 1;
}
