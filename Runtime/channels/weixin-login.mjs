import { writeFile } from "node:fs/promises";
import { createInterface } from "node:readline";
import { bindWeixin } from "./weixin-api.mjs";

const [file, owner = "self"] = process.argv.slice(2);
const stop = new AbortController();
const input = createInterface({ input: process.stdin });
const emit = (type, value) => console.log(JSON.stringify({ type, value }));
let resolvePIN;
input.on("line", line => {
  if (resolvePIN) {
    const resolve = resolvePIN;
    resolvePIN = undefined;
    resolve(line.trim());
  }
});
const cancel = () => { stop.abort(); resolvePIN?.(""); };
process.once("SIGTERM", cancel);
process.once("SIGINT", cancel);
try {
  if (!file) throw new Error("缺少绑定结果文件。");
  if (!["self", "other"].includes(owner)) throw new Error("微信绑定对象无效。");
  const credentials = await bindWeixin({
    signal: stop.signal, otherOwner: owner === "other",
    showQR: (qr, phase) => emit(phase === "authorization" ? "ownerQR" : "qr", qr),
    showStatus: status => emit("status", status),
    readPIN: () => new Promise(resolve => {
      stop.signal.throwIfAborted();
      resolvePIN = resolve;
      emit("pin", "请输入手机微信显示的数字验证码。");
    })
  });
  await writeFile(file, JSON.stringify(credentials), { mode: 0o600, flag: "wx" });
  emit("bound", "绑定完成。");
} catch (error) {
  if (!stop.signal.aborted) emit("error", error.message);
  process.exitCode = 1;
} finally {
  input.close();
  process.stdin.pause();
  process.removeListener("SIGTERM", cancel);
  process.removeListener("SIGINT", cancel);
}
