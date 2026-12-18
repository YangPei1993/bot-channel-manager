import { randomBytes, randomUUID } from "node:crypto";
import { setTimeout as delay } from "node:timers/promises";

export const defaultOrigin = "https://ilinkai.weixin.qq.com";
const baseInfo = { channel_version: "3.0.0-beta-1/BotChannelManager-1.10.1", bot_agent: "BotChannelManager/1.10.1" };
const appHeaders = { "iLink-App-Id": "bot", "iLink-App-ClientVersion": String(3 << 16) };

export function weixinOrigin(value) {
  const url = new URL(value || defaultOrigin);
  const host = url.hostname;
  if (url.protocol !== "https:" || url.port || url.username || url.password ||
      url.pathname !== "/" || url.search || url.hash ||
      !(host === "ilinkai.weixin.qq.com" || /^(?:[a-z0-9-]+\.)+(?:weixin\.qq\.com|wechat\.com)$/u.test(host))) {
    throw new Error("个人微信 API 地址无效。");
  }
  return url.origin;
}

export class WeixinError extends Error {
  constructor(code) {
    super("个人微信接口请求失败。");
    this.code = code;
  }
}

export function createWeixinAPI({ origin, token, signal, fetcher = fetch }) {
  const base = weixinOrigin(origin);
  async function request(path, { body, query, timeout = 12_000, authenticated = true, requestSignal = signal } = {}) {
    const url = new URL("/ilink/bot/" + path, base);
    for (const [key, value] of Object.entries(query ?? {})) if (value != null) url.searchParams.set(key, value);
    const headers = { ...appHeaders };
    if (body !== undefined) {
      Object.assign(headers, {
        "Content-Type": "application/json", AuthorizationType: "ilink_bot_token",
        "X-WECHAT-UIN": Buffer.from(String(randomBytes(4).readUInt32BE())).toString("base64")
      });
    }
    if (authenticated && token) headers.Authorization = "Bearer " + token;
    const response = await fetcher(url.href, {
      method: body === undefined ? "GET" : "POST", headers, redirect: "manual",
      body: body === undefined ? undefined : JSON.stringify(authenticated ? { ...body, base_info: baseInfo } : body),
      signal: AbortSignal.any([signal, requestSignal, AbortSignal.timeout(timeout)])
    });
    if (!response.ok) {
      await response.body?.cancel();
      throw new WeixinError(response.status);
    }
    const result = await response.json().catch(() => { throw new WeixinError("invalid-response"); });
    if (!result || typeof result !== "object") throw new WeixinError("invalid-response");
    const failure = [result.ret, result.errcode].find(code => code != null && Number(code) !== 0);
    if (failure !== undefined) throw new WeixinError(Number(failure) || "invalid-response");
    return result;
  }
  return request;
}

async function requestRealNameAuthorization({ signal, showQR, showStatus, fetcher }) {
  async function request(step, params) {
    const url = new URL("https://weixin110.qq.com/security/acct/botrealnameverifycgi");
    url.searchParams.set("step", step);
    for (const [key, value] of Object.entries(params)) url.searchParams.set(key, value);
    const response = await fetcher(url.href, {
      method: "GET", headers: { Accept: "application/json" }, redirect: "manual",
      signal: AbortSignal.any([signal, AbortSignal.timeout(10_000)])
    });
    if (!response.ok) {
      await response.body?.cancel();
      throw new Error("微信实名授权接口暂时不可用。");
    }
    const result = await response.json().catch(() => { throw new Error("微信实名授权响应无效。"); });
    return result?.data && typeof result.data === "object" ? result.data : result;
  }

  for (let attempt = 0; attempt < 2; attempt++) {
    const result = await request("get_auth_url", { plugin_version: baseInfo.channel_version });
    const ticket = result?.bot_spam_ticket;
    const qr = result?.auth_url;
    const expiresAt = Number(result?.expire_time) * 1000;
    if (!/^[a-f0-9]{32}$/iu.test(ticket ?? "") || typeof qr !== "string" || !qr || qr.length > 8192 ||
        !Number.isFinite(expiresAt) || expiresAt <= Date.now()) {
      throw new Error("微信未返回有效的实名绑定凭证。");
    }
    showQR(qr, "authorization");
    const deadline = Math.min(Date.now() + 480_000, expiresAt);
    let refresh = false;
    while (Date.now() < deadline && !signal.aborted) {
      let status;
      try {
        const checked = await request("query_auth_result", { bot_spam_ticket: ticket });
        status = checked?.auth_status;
      } catch {
        signal.throwIfAborted();
        status = 0;
      }
      if (status === 1 || status === "1") return { ticket, expiresAt };
      if (status === 2 || status === "2") throw new Error("实名授权未通过，无法绑定好友。");
      if (status === 3 || status === "3") {
        refresh = true;
        break;
      }
      if (status !== 0 && status !== "0") throw new Error("微信返回了未知的实名授权状态。");
      await delay(1000, undefined, { signal });
    }
    signal.throwIfAborted();
    if (!refresh) throw new Error("实名授权超时，请重新开始连接。");
    showStatus("实名授权码已失效，正在重新获取。");
  }
  throw new Error("实名绑定凭证无效，请重新开始连接。");
}

export async function bindWeixin({ signal, showQR, showStatus, readPIN, otherOwner = false, fetcher = fetch }) {
  const api = createWeixinAPI({ signal, fetcher });
  const authorization = otherOwner
    ? await requestRealNameAuthorization({ signal, showQR, showStatus, fetcher }) : undefined;
  if (authorization) showStatus("实名授权成功，正在生成好友绑定码。");
  for (let attempt = 0; attempt < 3; attempt++) {
    if (authorization && authorization.expiresAt <= Date.now() + (attempt > 0 ? 60_000 : 0)) {
      throw new Error("实名授权凭证即将过期，请重新开始连接。");
    }
    const qr = await api("get_bot_qrcode", {
      query: { bot_type: "3" },
      body: { local_token_list: [], ...(authorization ? { bot_spam_ticket: authorization.ticket } : {}) },
      authenticated: false
    });
    if (typeof qr.qrcode !== "string" || !qr.qrcode ||
        typeof qr.qrcode_img_content !== "string" || !qr.qrcode_img_content || qr.qrcode_img_content.length > 8192) {
      throw new Error("微信没有返回有效的绑定二维码。");
    }
    showQR(qr.qrcode_img_content, "binding");
    let origin = defaultOrigin;
    let pin;
    const deadline = Date.now() + 5 * 60_000;
    while (Date.now() < deadline && !signal.aborted) {
      const poll = createWeixinAPI({ origin, signal, fetcher });
      let result;
      try {
        result = await poll("get_qrcode_status", {
          authenticated: false, query: { qrcode: qr.qrcode, verify_code: pin }, timeout: 36_000
        });
      } catch {
        signal.throwIfAborted();
        await delay(1000, undefined, { signal });
        continue;
      }
      if (result.status === "confirmed") {
        if (!result.bot_token || !result.ilink_bot_id || !result.ilink_user_id) throw new Error("微信返回的绑定凭证不完整。");
        return { token: result.bot_token, botID: result.ilink_bot_id,
          ownerID: result.ilink_user_id, origin: weixinOrigin(result.baseurl) };
      }
      if (result.status === "expired" || result.status === "verify_code_blocked") break;
      if (result.status === "binded_redirect") throw new Error("该机器人已有绑定，请在微信中检查绑定状态后重试。");
      if (result.status === "scaned_but_redirect" && result.redirect_host) {
        origin = weixinOrigin("https://" + result.redirect_host);
      } else if (result.status === "scaned") {
        pin = undefined;
        showStatus("已扫码，请在手机上确认。");
      } else if (typeof result.status === "string" && result.status.includes("need_verifycode")) {
        pin = await readPIN();
        if (!/^\d{4,12}$/u.test(pin)) throw new Error("请输入微信手机上显示的数字验证码。");
      }
      await delay(400, undefined, { signal });
    }
    signal.throwIfAborted();
    showStatus("二维码已过期，正在刷新。");
  }
  throw new Error("扫码超时，请重新绑定。");
}

export function newWeixinMessage(user, contextToken, text) {
  return {
    msg: { from_user_id: "", to_user_id: user, client_id: "bcm-" + randomUUID(),
      message_type: 2, message_state: 2, context_token: contextToken,
      item_list: [{ type: 1, text_item: { text } }] }
  };
}
