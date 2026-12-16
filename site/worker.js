// jmux.jaybulb.com is static files. This only runs for /push (push.js), and for /film/* and the hero clips, so Safari,
// which needs byte ranges to play a video, gets a 206 for the part it asks for.
import { push } from "./push.js";

export default {
  async fetch(req, env) {
    if (new URL(req.url).pathname === "/push") return push(req, env);
    const res = await env.ASSETS.fetch(req);
    const range = req.headers.get("Range");
    if (!range || req.method !== "GET" || res.status !== 200 || res.headers.get("Content-Range")) {
      if (res.status !== 200) return res;
      const h = new Headers(res.headers);
      h.set("Accept-Ranges", "bytes");
      return new Response(res.body, { status: res.status, headers: h });
    }
    const m = /^bytes=(\d*)-(\d*)$/.exec(range.trim());
    if (!m || (m[1] === "" && m[2] === "")) return res;
    const buf = await res.arrayBuffer();
    const size = buf.byteLength;
    let start, end;
    if (m[1] === "") { start = Math.max(0, size - Number(m[2])); end = size - 1; }
    else { start = Number(m[1]); end = m[2] === "" ? size - 1 : Math.min(Number(m[2]), size - 1); }
    if (start > end || start >= size) {
      return new Response(null, { status: 416, headers: { "Content-Range": `bytes */${size}` } });
    }
    const h = new Headers(res.headers);
    h.set("Content-Range", `bytes ${start}-${end}/${size}`);
    h.set("Content-Length", String(end - start + 1));
    h.set("Accept-Ranges", "bytes");
    return new Response(buf.slice(start, end + 1), { status: 206, headers: h });
  },
};
