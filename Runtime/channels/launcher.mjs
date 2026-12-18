import { access, readFile, stat } from "node:fs/promises";
import { constants } from "node:fs";
import { createRequire } from "node:module";
import { join } from "node:path";
import { connectFeishu } from "./feishu.mjs";
import { createRouter } from "./router.mjs";
import { connectSlack } from "./slack.mjs";
import { runTelegram } from "./telegram.mjs";
import { runWeixin } from "./weixin.mjs";
import { weixinOrigin } from "./weixin-api.mjs";
import { openRequestLog } from "./request-log.mjs";

const libraries = {
  telegram: [],
  weixin: [],
  feishu: ["@larksuiteoapi/node-sdk"],
  slack: ["@slack/socket-mode", "@slack/web-api"]
};

async function readConfig(file) {
  const config = JSON.parse(await readFile(file, "utf8"));
  if (!Object.hasOwn(libraries, config.platform)) throw new Error("渠道类型无效。");
  if (!["everyone", "allowlist", "disabled"].includes(config.access) ||
      !Array.isArray(config.allowedUsers) || !config.allowedUsers.every(user => typeof user === "string")) {
    throw new Error("访问权限无效。");
  }
  const { id, secret, appToken, baseURL } = config.credentials ?? {};
  const credentialsOK = {
    telegram: typeof secret === "string" && /^\d+:[a-zA-Z0-9_-]+$/.test(secret),
    weixin: typeof id === "string" && !!id.trim() && typeof secret === "string" && !!secret.trim(),
    feishu: typeof id === "string" && id.trim() !== "" && typeof secret === "string" && secret.trim() !== "",
    slack: typeof secret === "string" && secret.startsWith("xoxb-") &&
           typeof appToken === "string" && appToken.startsWith("xapp-")
  };
  if (!credentialsOK[config.platform]) throw new Error("凭证格式不正确，请检查对应渠道的配置。");
  if (config.platform === "weixin") {
    weixinOrigin(baseURL);
    if (!config.weixinStateDirectory) throw new Error("缺少个人微信数据目录。");
  }
  const { command, promptVia, timeoutMs } = config.generic ?? {};
  if (!Array.isArray(command) || !command[0] || !command.every(value => typeof value === "string") ||
      !["stdin", "arg"].includes(promptVia) || !Number.isSafeInteger(timeoutMs) || timeoutMs <= 0 ||
      (promptVia === "arg" && !command.slice(1).some(argument => argument.includes("{prompt}")))) {
    throw new Error("AI 后端命令或消息参数无效。");
  }
  try {
    await access(command[0], constants.X_OK);
    if (!(await stat(config.workDir)).isDirectory()) throw new Error();
  } catch {
    throw new Error("AI 后端程序不可执行，或工作目录不存在。");
  }
  return config;
}

async function main() {
  const [action, flag, file] = process.argv.slice(2);
  if (!["start", "check"].includes(action) || flag !== "--config" || !file) throw new Error("缺少渠道配置文件。");
  const config = await readConfig(file);
  const require = createRequire(join(config.moduleRoot, "resolve.cjs"));
  let modules;
  try {
    modules = libraries[config.platform].map(name => require(name));
  } catch {
    throw new Error("渠道依赖不可用，请重新安装运行时依赖。");
  }
  if (action === "check") {
    console.log("配置和本机运行时校验通过。");
    return;
  }

  const stop = new AbortController();
  const shutdown = () => stop.abort();
  process.once("SIGTERM", shutdown);
  process.once("SIGINT", shutdown);
  const signal = stop.signal;
  const log = message => console.log(message);
  const status = state => { if (!signal.aborted) log("status=" + state); };
  const { id, secret, appToken } = config.credentials;
  const requestLog = openRequestLog(config.requestLog, [id, secret, appToken], log);
  const context = { signal, log, status, accept: createRouter(config, signal, log, undefined, requestLog) };

  try {
    if (config.platform === "telegram") {
      await runTelegram(config, context);
      return;
    }
    if (config.platform === "weixin") {
      await runWeixin(config, context);
      return;
    }
    const disconnect = config.platform === "feishu"
      ? await connectFeishu(config, context, modules[0])
      : await connectSlack(config, context, { ...modules[0], ...modules[1] });
    try {
      if (!signal.aborted) await new Promise(resolve => signal.addEventListener("abort", resolve, { once: true }));
    } finally {
      await disconnect();
    }
  } catch (error) {
    if (!signal.aborted) throw error;
  } finally {
    shutdown();
    process.removeListener("SIGTERM", shutdown);
    process.removeListener("SIGINT", shutdown);
  }
}

try {
  await main();
} catch (error) {
  const readable = error instanceof SyntaxError || error instanceof TypeError || error.code === "ENOENT"
    ? "无法读取渠道配置文件。" : error.message;
  console.error("配置错误：" + readable);
  process.exitCode = 1;
}
