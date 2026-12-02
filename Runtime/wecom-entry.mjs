import { readFile, realpath } from "node:fs/promises";
import { registerHooks } from "node:module";
import { pathToFileURL } from "node:url";
import { pausedReply } from "./channels/policy.mjs";

const [entry, access, ...args] = process.argv.slice(2);
function patchBridge(url, pattern, replacement) {
  registerHooks({
    load(moduleURL, context, nextLoad) {
      const loaded = nextLoad(moduleURL, context);
      if (moduleURL !== url) return loaded;
      const source = typeof loaded.source === "string" ? loaded.source : Buffer.from(loaded.source).toString("utf8");
      if ([...source.matchAll(pattern)].length !== 1) {
        throw new Error("企微桥接版本与当前访问权限不兼容。");
      }
      return {
        ...loaded,
        source: source.replace(pattern, () => replacement)
      };
    }
  });
}

process.argv.splice(1, process.argv.length - 1, entry, ...args);
try {
  const url = pathToFileURL(await realpath(entry)).href;
  // 上游 0.1.0 仅支持白名单。起进程时只扩展当前所选模式。
  if (access === "everyone") {
    patchBridge(url, /if \(!this\.allowedUsers\.includes\(userid\)\) \{/g,
      'if (!this.allowedUsers.includes("*") && !this.allowedUsers.includes(userid)) {');
  } else if (access === "disabled") {
    const config = JSON.parse(await readFile(args.at(-1), "utf8"));
    const denial = /await orchestrator\.finish\(\s*\x60\\u26D4[^\x60]*allowedUsers[^\x60]*\x60\s*\);/g;
    patchBridge(url, denial, "await orchestrator.finish(" + JSON.stringify(pausedReply(config.disabledReply)) + ");");
  }
  await import(url);
} catch {
  console.error("配置错误：无法启动企微桥接，请核对已安装的桥接版本。");
  process.exitCode = 1;
}
