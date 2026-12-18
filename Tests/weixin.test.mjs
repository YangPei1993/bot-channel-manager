import assert from "node:assert/strict";
import { createCipheriv } from "node:crypto";
import { mkdtemp, readdir, readFile, rm, stat } from "node:fs/promises";
import { join } from "node:path";
import { tmpdir } from "node:os";
import { test } from "node:test";
import { setTimeout as delay } from "node:timers/promises";
import { bindWeixin, defaultOrigin, weixinOrigin } from "../Runtime/channels/weixin-api.mjs";
import { runWeixin, weixinMessage } from "../Runtime/channels/weixin.mjs";
import { createRouter } from "../Runtime/channels/router.mjs";

const user = "demo@im.wechat";
const token = "fixture-token";
const baseMessage = { message_type: 1, from_user_id: user, context_token: "fixture-context" };

test("个人微信绑定支持扫码、验证码及腾讯域内跳转", async () => {
  const requests = [];
  const responses = [
    { qrcode: "qr-id", qrcode_img_content: "https://liteapp.weixin.qq.com/test" },
    { status: "need_verifycode" },
    { status: "scaned" },
    { status: "scaned_but_redirect", redirect_host: "ilinkai-alt.weixin.qq.com" },
    { status: "confirmed", bot_token: token, ilink_bot_id: "demo@im.bot", ilink_user_id: user, baseurl: defaultOrigin }
  ];
  const observed = [];
  const credentials = await bindWeixin({
    signal: new AbortController().signal, showQR: value => observed.push(value), showStatus: () => {},
    readPIN: async () => "123456", fetcher: async (url, options) => {
      requests.push({ url: new URL(url), options });
      return Response.json(responses.shift());
    }
  });
  assert.deepEqual(credentials, { token, botID: "demo@im.bot", ownerID: user, origin: defaultOrigin });
  assert.equal(observed.length, 1);
  assert.equal(requests[0].options.method, "POST");
  assert.deepEqual(JSON.parse(requests[0].options.body), { local_token_list: [] });
  assert.equal(requests[2].url.searchParams.get("verify_code"), "123456");
  assert.equal(requests[3].url.searchParams.has("verify_code"), false);
  assert.equal(requests[4].url.hostname, "ilinkai-alt.weixin.qq.com");
  assert.throws(() => weixinOrigin("https://ilinkai.weixin.qq.com.attacker.test"));
});

test("微信附件在下载后解密，过滤群消息与机器人自己的消息", async () => {
  const png = Buffer.from("89504e470d0a1a0a", "hex");
  const key = Buffer.alloc(16, 7);
  const cipher = createCipheriv("aes-128-ecb", key, null);
  const encrypted = Buffer.concat([cipher.update(png), cipher.final()]);
  const image = { type: 2, image_item: { aeskey: key.toString("hex"), media: { encrypt_query_param: "test/+==" } } };
  const message = { ...baseMessage, message_id: 1, item_list: [{ type: 1, text_item: { text: "看一下图片" } }, image] };
  const normalized = weixinMessage(message, async (url, options) => {
    const parsed = new URL(url);
    assert.equal(parsed.hostname, "novac2c.cdn.weixin.qq.com");
    assert.equal(parsed.searchParams.get("encrypted_query_param"), "test/+==");
    assert.equal(options.headers, undefined);
    return new Response(encrypted);
  });
  assert.equal(normalized.text, "看一下图片");
  assert.deepEqual((await normalized.attachments[0].load(new AbortController().signal, 100)).bytes, png);
  assert.equal(weixinMessage({ ...message, group_id: "group" }), undefined);
  assert.equal(weixinMessage({ ...message, message_type: 2 }), undefined);
  const unsafe = weixinMessage({ ...message, item_list: [
    { type: 2, image_item: { media: { full_url: "https://attacker.test/file" } } }
  ] }, () => assert.fail("不应下载非微信附件"));
  await assert.rejects(unsafe.attachments[0].load(new AbortController().signal, 100), /下载地址无效/);
});

test("微信长轮询保存游标并按用户配置权限，可分段发送及复用会话", async () => {
  const directory = await mkdtemp(join(tmpdir(), "channel-weixin-test-"));
  const stop = new AbortController();
  const requests = [];
  let reads = 0;
  const executed = [];
  const replies = [];
  const config = { credentials: { id: "demo@im.bot", secret: token }, weixinStateDirectory: directory,
    streamingReplies: true, access: "allowlist", allowedUsers: [user] };
  const accept = createRouter(config, stop.signal, assert.fail, async (_, prompt, signal, conversation, at, attachments, audit, update) => {
    executed.push([prompt, conversation]);
    update?.("第一段已完成。");
    await delay(30);
    return "第一段已完成。第二段";
  });
  const statuses = [];
  try {
    await runWeixin(config, { signal: stop.signal, status: s => statuses.push(s), log: assert.fail, accept },
      async (url, options) => {
        const method = new URL(url).pathname.split("/").at(-1);
        const body = JSON.parse(options.body);
        requests.push([method, body, options.headers]);
        if (method === "getconfig") return Response.json({ ret: 0, typing_ticket: "fixture-ticket" });
        if (method === "sendmessage") {
          replies.push(body.msg.item_list[0].text_item.text);
          return Response.json({ ret: 0 });
        }
        if (method !== "getupdates") return Response.json({ ret: 0 });
        if (reads++ === 0) {
          assert.equal(body.get_updates_buf, "");
          return Response.json({ ret: 0, msgs: [
            { ...baseMessage, message_id: 1, item_list: [{ type: 1, text_item: { text: "hello" } }] },
            { ...baseMessage, from_user_id: "blocked@im.wechat", message_id: 2,
              item_list: [{ type: 1, text_item: { text: "不允许" } }] }
          ], get_updates_buf: "cursor-1" });
        }
        assert.equal(body.get_updates_buf, "cursor-1");
        await delay(150);
        stop.abort();
        return Response.json({ ret: 0, msgs: [], get_updates_buf: "cursor-1" });
      });
    assert.deepEqual(statuses, ["connected"]);
    assert.deepEqual(executed, [["hello", user]]);
    assert.ok(replies.some(text => text.includes("尚未加入白名单")));
    assert.ok(replies.includes("第一段已完成。"));
    assert.ok(replies.includes("第二段"));
    assert.equal(replies.some(text => text.includes("第一段已完成。第二段")), false);
    const sends = requests.filter(row => row[0] === "sendmessage");
    assert.ok(sends.every(([,body,headers]) => body.msg.context_token === "fixture-context" &&
      headers.Authorization === "Bearer " + token));
    const files = await readdir(directory);
    assert.equal(files.length, 1);
    const cursorPath = join(directory, files[0]);
    assert.equal(JSON.parse(await readFile(cursorPath, "utf8")), "cursor-1");
    assert.equal((await stat(cursorPath)).mode & 0o777, 0o600);
    assert.ok(requests.some(([method, body]) => method === "sendtyping" && body.status === 1));
    assert.ok(requests.some(([method, body]) => method === "sendtyping" && body.status === 2));
  } finally {
    stop.abort();
    await rm(directory, { recursive: true, force: true });
  }
});
