// POST /push: carries a jmux alert from your Mac to Apple, which delivers it to your iPhone.
// The text arrives sealed with a key only your Mac and phone have, so it can't be read here. Nothing is stored or logged.
const TOPIC = "com.jaybulb.jmux.ios";
const HOSTS = { production: "https://api.push.apple.com", development: "https://api.sandbox.push.apple.com" };

const b64url = (b) => btoa(String.fromCharCode(...new Uint8Array(b))).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
const text = (s) => new TextEncoder().encode(s);

// Apple wants the same token reused for 20 to 60 minutes.
let cached = { at: 0, jwt: "" };
async function jwt(env) {
  const now = Math.floor(Date.now() / 1000);
  if (cached.jwt && now - cached.at < 2400) return cached.jwt;
  const der = Uint8Array.from(atob(env.APNS_KEY.replace(/-----[^-]+-----|\s/g, "")), (c) => c.charCodeAt(0));
  const key = await crypto.subtle.importKey("pkcs8", der, { name: "ECDSA", namedCurve: "P-256" }, false, ["sign"]);
  const head = b64url(text(JSON.stringify({ alg: "ES256", kid: env.APNS_KEY_ID })));
  const body = b64url(text(JSON.stringify({ iss: env.APNS_TEAM_ID, iat: now })));
  const sig = await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, key, text(`${head}.${body}`));
  cached = { at: now, jwt: `${head}.${body}.${b64url(sig)}` };
  return cached.jwt;
}

export async function push(req, env) {
  const say = (status, s) => new Response(s + "\n", { status });
  if (req.method !== "POST") return say(405, "POST only");
  if (!env.APNS_KEY || !env.APNS_KEY_ID || !env.APNS_TEAM_ID) return say(503, "alerts aren't set up");
  const raw = await req.text();
  if (raw.length > 4000) return say(413, "too big");
  let m;
  try { m = JSON.parse(raw); } catch { return say(400, "not JSON"); }
  const ok = m && typeof m === "object" && /^[0-9a-f]{64,200}$/i.test(m.token) && Object.hasOwn(HOSTS, m.env)
    && typeof m.data === "string" && /^[A-Za-z0-9+/=]{40,3000}$/.test(m.data) && /^[0-9A-F-]{36}$/i.test(m.id);
  if (!ok) return say(400, "bad request");
  if (env.PUSH_LIMIT && !(await env.PUSH_LIMIT.limit({ key: m.token })).success) return say(429, "slow down");

  const res = await fetch(`${HOSTS[m.env]}/3/device/${m.token}`, {
    method: "POST",
    headers: {
      authorization: `bearer ${await jwt(env)}`,
      "apns-topic": TOPIC,
      "apns-push-type": "alert",
      "apns-priority": "10",
      "apns-expiration": String(Math.floor(Date.now() / 1000) + 3600),
      "apns-collapse-id": m.id, // a pane's newer question replaces its older one
    },
    // The phone swaps this wording for the real question once it has opened the sealed part.
    body: JSON.stringify({
      aps: { alert: { title: "jmux", body: "An agent needs you" }, sound: "default", category: "ASK", "mutable-content": 1, "thread-id": m.id },
      e: m.data,
    }),
  });
  if (res.ok) return say(200, "sent");
  const why = await res.json().then((j) => j.reason, () => "");
  if (res.status === 410 || why === "BadDeviceToken") return say(410, "that phone is gone");
  return say(502, why || "Apple said no");
}
