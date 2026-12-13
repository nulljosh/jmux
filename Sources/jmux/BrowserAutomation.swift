import AppKit
import WebKit

/// `jmux browser …`: agents drive a browser pane. A snapshot lists the page's controls with refs
/// (e1, e2…) that click and fill take, like a person reading the page and pointing.
extension AppDelegate {
    func browserCommand(_ f: [String], reply: @escaping (String) -> Void) {
        // browser <sub> <pane> <timeout> <base64 arg>…  (args are base64 so scripts can hold tabs and newlines)
        let sub = f.count > 1 ? f[1] : ""
        let paneArg = f.count > 2 ? f[2] : ""
        let given = f.count > 3 ? Double(f[3]) : nil
        let args = f.dropFirst(4).map { Data(base64Encoded: $0).map { String(decoding: $0, as: UTF8.self) } ?? $0 }
        func arg(_ i: Int) -> String { args.indices.contains(i) ? args[i] : "" }

        if sub == "open" {
            var s = arg(0).trimmingCharacters(in: .whitespaces)
            guard !s.isEmpty else { return reply("error: browser open <url>") }
            if !s.contains("://") { s = s.hasPrefix("/") ? "file://" + s : (s.hasPrefix("localhost") || s.first?.isNumber == true ? "http://" : "https://") + s }
            guard let u = URL(string: s) else { return reply("error: bad url") }
            if let ws = workspace(paneArg), state.selected !== ws { state.select(ws) }
            state.openBrowser(u)
            guard let p = state.selected?.panes.first(where: { $0.url == u }), let b = p.view.browser else { return reply("error: no browser pane") }
            b.whenLoaded(timeout: 20) { reply(p.id.uuidString) }
            return
        }

        guard let p = browserPane(paneArg), let b = p.view.browser else { return reply("error: no browser pane (jmux browser open <url> first)") }
        let timeout = given ?? 10

        switch sub {
        case "snapshot":
            b.run(Self.snapshotJS, timeout: 10, reply: reply)
        case "click":
            b.run(Self.findJS + """
                const el = find(target); if (!el) return 'error: nothing matches ' + target + closest(target);
                el.scrollIntoView({block: 'center'}); el.focus && el.focus();
                const r = el.getBoundingClientRect(), o = {bubbles: true, cancelable: true, clientX: r.x + r.width / 2, clientY: r.y + r.height / 2};
                el.dispatchEvent(new PointerEvent('pointerdown', o)); el.dispatchEvent(new MouseEvent('mousedown', o));
                el.dispatchEvent(new PointerEvent('pointerup', o)); el.dispatchEvent(new MouseEvent('mouseup', o));
                el.click(); return 'ok';
                """, args: ["target": arg(0)], timeout: 10, reply: reply)
        case "fill":
            b.run(Self.findJS + """
                const el = find(target); if (!el) return 'error: nothing matches ' + target + closest(target);
                el.scrollIntoView({block: 'center'}); el.focus();
                if (el.isContentEditable) { el.textContent = text; }
                else if (el.tagName === 'SELECT') { el.value = [...el.options].find(o => o.text === text || o.value === text)?.value ?? text; }
                else {
                  // The native setter, so frameworks that track the value (React) see the change.
                  const proto = el.tagName === 'TEXTAREA' ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype;
                  Object.getOwnPropertyDescriptor(proto, 'value').set.call(el, text);
                }
                el.dispatchEvent(new Event('input', {bubbles: true})); el.dispatchEvent(new Event('change', {bubbles: true}));
                return 'ok';
                """, args: ["target": arg(0), "text": arg(1)], timeout: 10, reply: reply)
        case "press":
            b.run(Self.findJS + """
                const el = document.activeElement || document.body;
                const k = {Enter: 13, Tab: 9, Escape: 27, Backspace: 8, ArrowDown: 40, ArrowUp: 38}[key] || 0;
                for (const t of ['keydown', 'keypress', 'keyup']) el.dispatchEvent(new KeyboardEvent(t, {key, keyCode: k, which: k, bubbles: true, cancelable: true}));
                if (key === 'Enter' && el.form) { el.form.requestSubmit ? el.form.requestSubmit() : el.form.submit(); }
                return 'ok';
                """, args: ["key": arg(0)], timeout: 10, reply: reply)
        case "eval":
            b.run("const v = await (async () => { return eval(code) })(); return v === undefined ? '' : (typeof v === 'string' ? v : JSON.stringify(v));",
                  args: ["code": arg(0)], timeout: timeout, reply: reply)
        case "console":
            b.run("const l = window.__jmuxConsole || []; const out = l.map(e => e.level + '\\t' + e.text).join('\\n'); if (clear === '1') l.length = 0; return out;",
                  args: ["clear": arg(0) == "--clear" ? "1" : "0"], timeout: 5, reply: reply)
        case "wait":
            // wait text <t> | wait selector <css> | wait load
            if arg(0) == "load" { b.whenLoaded(timeout: timeout) { reply(b.isLoading ? "error: timed out" : "ok") }; return }
            b.run(Self.findJS + """
                const end = Date.now() + ms;
                while (Date.now() < end) {
                  if (kind === 'text' ? (document.body?.innerText || '').includes(what) : document.querySelector(what)) return 'ok';
                  await new Promise(r => setTimeout(r, 100));
                }
                return 'error: timed out waiting for ' + kind + ' ' + what;
                """, args: ["kind": arg(0), "what": arg(1), "ms": timeout * 1000], timeout: timeout + 2, reply: reply)
        case "expect":
            // expect text <t> | value <target> <v> | count <selector> <n>: a check, now (flows retry it)
            guard ["text", "value", "count"].contains(arg(0)), !arg(1).isEmpty else { return reply("error: browser expect text <text> | value <field> <value> | count <selector> <n>") }
            b.run(Self.findJS + """
                if (kind === 'text') return (document.body?.innerText || '').includes(a) ? 'ok' : 'error: expected the page to say ' + JSON.stringify(a);
                if (kind === 'count') {
                  let c; try { c = document.querySelectorAll(a).length; } catch (e) { return 'error: ' + a + " isn't a CSS selector"; }
                  return String(c) === b ? 'ok' : 'error: expected ' + b + ' matching ' + a + ', there ' + (c === 1 ? 'is ' : 'are ') + c;
                }
                const el = find(a); if (!el) return 'error: nothing matches ' + a + closest(a);
                const v = 'value' in el ? String(el.value) : (el.innerText || '').trim();
                return v === b ? 'ok' : 'error: expected ' + a + ' to be ' + JSON.stringify(b) + ", it's " + JSON.stringify(v);
                """, args: ["kind": arg(0), "a": arg(1), "b": arg(2)], timeout: 10, reply: reply)
        case "url":
            reply(b.url?.absoluteString ?? "")
        case "back": b.goBack(); b.whenLoaded(timeout: 10) { reply("ok") }
        case "forward": b.goForward(); b.whenLoaded(timeout: 10) { reply("ok") }
        case "reload": b.reload(); b.whenLoaded(timeout: 15) { reply("ok") }
        case "screenshot":
            let path = (arg(0) as NSString).expandingTildeInPath
            guard !path.isEmpty else { return reply("error: browser screenshot <file.png>") }
            b.takeSnapshot(with: nil) { img, err in
                guard let img, let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
                      let png = rep.representation(using: .png, properties: [:]) else { return reply("error: \(err?.localizedDescription ?? "no image")") }
                do { try png.write(to: URL(fileURLWithPath: path)); reply(path) } catch { reply("error: \(error.localizedDescription)") }
            }
        default:
            reply("error: browser open|snapshot|click|fill|press|eval|console|wait|expect|url|back|forward|reload|screenshot")
        }
    }

    private func workspace(_ id: String) -> Workspace? {
        guard !id.isEmpty else { return nil }
        for ws in state.workspaces where ws.id.uuidString == id || ws.panes.contains(where: { $0.id.uuidString == id }) { return ws }
        return Int(id).flatMap { state.workspaces.indices.contains($0 - 1) ? state.workspaces[$0 - 1] : nil }
            ?? state.workspaces.first { $0.displayName == id }
    }

    /// A browser pane by id; else the one in that workspace (or the current one), focused first.
    private func browserPane(_ id: String) -> Pane? {
        // A terminal pane's id (a flow's, an agent's) means the browser pane in its workspace.
        if let p = state.workspaces.flatMap(\.panes).first(where: { $0.id.uuidString == id }), p.url != nil { return p }
        let ws = workspace(id) ?? state.selected
        guard let ws else { return nil }
        if ws.focused.url != nil { return ws.focused }
        return ws.panes.first { $0.url != nil }
    }

    /// `find(target)`: a snapshot ref (e12), else a CSS selector, else the control whose text or label matches.
    static let findJS = """
        function find(t) {
          if (/^e\\d+$/.test(t)) return document.querySelector('[data-jmux-ref="' + t + '"]');
          try { const q = document.querySelector(t); if (q) return q; } catch (e) {}
          const all = [...document.querySelectorAll('a,button,input,textarea,select,[role=button],[role=link],[role=tab],[role=menuitem],label,summary')];
          const norm = s => (s || '').replace(/\\s+/g, ' ').trim().toLowerCase(), want = norm(t);
          const hit = all.find(e => norm(e.innerText || e.value || e.getAttribute('aria-label') || e.placeholder) === want)
              || all.find(e => norm(e.innerText || e.getAttribute('aria-label') || e.placeholder).includes(want)) || null;
          // A label means the field it names.
          return hit && hit.tagName === 'LABEL' ? (hit.control || hit.querySelector('input,textarea,select') || hit) : hit;
        }
        // '; did you mean "Log in"?' when a control's name is close to what was asked for (a label that changed).
        function closest(t) {
          const lev = (a, b) => { let p = [...Array(b.length + 1).keys()];
            for (let i = 1; i <= a.length; i++) { const c = [i]; for (let j = 1; j <= b.length; j++) c[j] = Math.min(p[j] + 1, c[j - 1] + 1, p[j - 1] + (a[i - 1] === b[j - 1] ? 0 : 1)); p = c; }
            return p[b.length]; };
          const norm = s => (s || '').replace(/\\s+/g, ' ').trim(), q = norm(t).toLowerCase();
          const names = [...new Set([...document.querySelectorAll('a,button,input,textarea,select,[role=button],[role=link],[role=tab],[role=menuitem],label,summary')]
            .map(e => norm(e.innerText || e.getAttribute('aria-label') || e.placeholder || (e.type === 'submit' ? e.value : ''))).filter(s => s && s.length < 60))].sort();
          let best = null, score = 0;
          for (const n of names) {
            const l = n.toLowerCase(); if (l === q) continue;
            const s = Math.max(1 - lev(q, l) / Math.max(q.length, l.length), (l.includes(q) || q.includes(l)) && Math.min(q.length, l.length) >= 3 ? 0.75 : 0);
            if (s > score) { best = n; score = s; }
          }
          return score > 0.5 ? '; did you mean "' + best + '"?' : '';
        }

        """

    /// The page as text: title, URL, headings and every visible control with a ref.
    static let snapshotJS = """
        let n = 0; const out = ['# ' + document.title, location.href, ''];
        const vis = e => { const r = e.getBoundingClientRect(), s = getComputedStyle(e); return r.width > 0 && r.height > 0 && s.visibility !== 'hidden' && s.display !== 'none'; };
        const clip = s => { s = (s || '').replace(/\\s+/g, ' ').trim(); return s.length > 80 ? s.slice(0, 77) + '…' : s; };
        const label = e => {
          if (e.labels && e.labels[0]) return e.labels[0].innerText;
          return e.getAttribute('aria-label') || e.placeholder || e.title || e.alt || e.innerText || e.value || e.name || '';
        };
        const role = e => {
          const r = e.getAttribute('role'); if (r) return r;
          const t = e.tagName.toLowerCase();
          if (t === 'a') return 'link'; if (t === 'button' || t === 'summary') return 'button';
          if (t === 'select') return 'combobox'; if (t === 'textarea') return 'textbox';
          if (t === 'input') return ({checkbox: 'checkbox', radio: 'radio', submit: 'button', button: 'button', range: 'slider'})[e.type] || 'textbox';
          if (/^h[1-6]$/.test(t)) return 'heading ' + t[1];
          return t;
        };
        document.querySelectorAll('[data-jmux-ref]').forEach(e => e.removeAttribute('data-jmux-ref'));
        const sel = 'h1,h2,h3,a[href],button,input:not([type=hidden]),textarea,select,summary,[role=button],[role=link],[role=tab],[role=checkbox],[role=menuitem],[contenteditable=true],[onclick]';
        for (const e of document.querySelectorAll(sel)) {
          if (!vis(e)) continue;
          const r = role(e);
          if (r.startsWith('heading')) { out.push(r + ' "' + clip(e.innerText) + '"'); continue; }
          const ref = 'e' + (++n); e.setAttribute('data-jmux-ref', ref);
          let line = ref + ' ' + r + ' "' + clip(label(e)) + '"';
          if (r === 'textbox' || r === 'combobox') line += ' value="' + clip(e.value) + '"';
          if (r === 'checkbox' || r === 'radio') line += e.checked ? ' checked' : '';
          if (e.disabled) line += ' disabled';
          if (r === 'link') line += ' → ' + e.getAttribute('href');
          out.push(line);
          if (n >= 400) { out.push('… more controls not listed'); break; }
        }
        out.push('', 'text: ' + (document.body?.innerText || '').replace(/\\n{3,}/g, '\\n\\n').trim().slice(0, 4000));
        return out.join('\\n');
        """
}

extension BrowserView {
    /// Run an async function body in the page and reply with its result as text.
    func run(_ body: String, args: [String: Any] = [:], timeout: Double, reply: @escaping (String) -> Void) {
        var done = false
        let finish: (String) -> Void = { s in if !done { done = true; reply(s) } }
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { finish("error: timed out") }
        callAsyncJavaScript(body, arguments: args, in: nil, in: .page) { r in
            switch r {
            case .success(let v):
                if let s = v as? String { finish(s) }
                else if let n = v as? NSNumber { finish(n.stringValue) }
                else if v is NSNull { finish("") }
                else if JSONSerialization.isValidJSONObject(v), let d = try? JSONSerialization.data(withJSONObject: v, options: [.sortedKeys]) {
                    finish(String(decoding: d, as: UTF8.self))
                } else { finish(String(describing: v)) }
            case .failure(let e):
                let msg = (e as NSError).userInfo["WKJavaScriptExceptionMessage"] as? String ?? e.localizedDescription
                finish("error: " + msg)
            }
        }
    }
}
