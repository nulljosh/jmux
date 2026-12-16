// node --test qa/push.test.mjs: the alert relay (site/push.js) against a stand-in for Apple.
import test from "node:test";
import assert from "node:assert/strict";
import { generateKeyPairSync, verify } from "node:crypto";
import worker from "../site/worker.js";

const { privateKey, publicKey } = generateKeyPairSync("ec", { namedCurve: "P-256" });
const env = { APNS_KEY: privateKey.export({ type: "pkcs8", format: "pem" }), APNS_KEY_ID: "KEY1234567", APNS_TEAM_ID: "TEAM123456" };
const good = { token: "ab".repeat(32), env: "production", data: "QUJD".repeat(20), id: "0F0E0D0C-0B0A-4908-8706-050403020100" };
let calls = [], answer = () => new Response("", { status: 200 });
globalThis.fetch = async (url, o) => { calls.push({ url, ...o }); return answer(); };
const post = (body, e = env) => worker.fetch(new Request("https://x.test/push", { method: "POST", body: typeof body === "string" ? body : JSON.stringify(body) }), e);

test("a good alert reaches Apple, signed, with the text still sealed", async () => {
  calls = [];
  assert.equal((await post(good)).status, 200);
  const [c] = calls;
  assert.equal(c.url, `https://api.push.apple.com/3/device/${good.token}`);
  assert.equal(c.headers["apns-topic"], "com.jaybulb.jmux.ios");
  assert.equal(c.headers["apns-collapse-id"], good.id);
  const b = JSON.parse(c.body);
  assert.equal(b.e, good.data);
  assert.equal(b.aps["mutable-content"], 1);
  const [h, p, s] = c.headers.authorization.replace("bearer ", "").split(".");
  assert.deepEqual(JSON.parse(Buffer.from(h, "base64url")), { alg: "ES256", kid: "KEY1234567" });
  assert.equal(JSON.parse(Buffer.from(p, "base64url")).iss, "TEAM123456");
  assert.ok(verify("sha256", Buffer.from(`${h}.${p}`), { key: publicKey, dsaEncoding: "ieee-p1363" }, Buffer.from(s, "base64url")));
});
test("development tokens go to Apple's sandbox", async () => {
  calls = [];
  await post({ ...good, env: "development" });
  assert.match(calls[0].url, /^https:\/\/api\.sandbox\.push\.apple\.com\//);
});
test("anything malformed stops here", async () => {
  calls = [];
  for (const bad of ["nope", "null", { ...good, token: "../../x" }, { ...good, env: "toString" }, { ...good, data: "{}" }, { ...good, id: "a\r\nb" }, {}])
    assert.equal((await post(bad)).status, 400, JSON.stringify(bad));
  assert.equal((await post({ ...good, data: "A".repeat(5000) })).status, 413);
  assert.equal((await worker.fetch(new Request("https://x.test/push"), env)).status, 405);
  assert.equal(calls.length, 0);
});
test("a phone that's gone is 410, so the Mac forgets it; other refusals are 502", async () => {
  answer = () => new Response('{"reason":"Unregistered"}', { status: 410 });
  assert.equal((await post(good)).status, 410);
  answer = () => new Response('{"reason":"BadDeviceToken"}', { status: 400 });
  assert.equal((await post(good)).status, 410);
  answer = () => new Response('{"reason":"InvalidProviderToken"}', { status: 403 });
  const r = await post(good);
  assert.deepEqual([r.status, await r.text()], [502, "InvalidProviderToken\n"]);
});
test("too many to one phone are refused, and no key means not set up", async () => {
  answer = () => new Response("", { status: 200 });
  assert.equal((await post(good, { ...env, PUSH_LIMIT: { limit: async () => ({ success: false }) } })).status, 429);
  assert.equal((await post(good, {})).status, 503);
});
