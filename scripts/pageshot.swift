// pageshot <file.html> <css selector> <out.png> [width] [height]: render a local page headless and snapshot from an element down.
import AppKit
import WebKit

let a = CommandLine.arguments
let url = URL(fileURLWithPath: a[1]), sel = a[2], out = a[3]
let w = a.count > 4 ? Double(a[4])! : 1280, h = a.count > 5 ? Double(a[5])! : 1100

final class D: NSObject, WKNavigationDelegate {
    func webView(_ v: WKWebView, didFinish _: WKNavigation!) {
        // Reveal-on-scroll content starts hidden; show it all, then scroll the element to the top.
        let js = """
        const st=document.createElement('style');st.textContent='*{transition:none!important;animation:none!important;scroll-behavior:auto!important}';document.head.appendChild(st);
        document.querySelectorAll('.reveal').forEach(e=>e.classList.add('in','visible','shown'));
        document.querySelectorAll('.reveal').forEach(e=>{e.style.opacity=1;e.style.transform='none'});
        const el=document.querySelector('\(sel)'); window.scrollTo(0,0);
        """
        v.frame = NSRect(x: 0, y: 0, width: w, height: 16000); v.window?.setContentSize(v.frame.size)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
        v.evaluateJavaScript(js + "const r=document.querySelector('\(sel)').getBoundingClientRect();[r.top+window.scrollY,r.height]") { res, _ in
            let a = (res as? [Double]) ?? [0, h]
            let top = a[0], hh = min(a[1], 2400)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                let c = WKSnapshotConfiguration(); c.rect = CGRect(x: 0, y: top, width: w, height: hh)
                v.takeSnapshot(with: c) { img, err in
                    guard let img, let t = img.tiffRepresentation, let r = NSBitmapImageRep(data: t),
                          let png = r.representation(using: .png, properties: [:]) else { print("snapshot failed: \(String(describing: err))"); exit(1) }
                    try? png.write(to: URL(fileURLWithPath: out)); print("wrote \(out) top=\(top) h=\(hh)"); exit(0)
                }
            }
        }
        }
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
let win = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: w, height: h), styleMask: [.borderless], backing: .buffered, defer: false)
let v = WKWebView(frame: NSRect(x: 0, y: 0, width: w, height: h))
let d = D()
v.navigationDelegate = d
win.contentView = v
win.orderBack(nil)
v.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent().deletingLastPathComponent())
DispatchQueue.main.asyncAfter(deadline: .now() + 20) { print("timeout"); exit(2) }
app.run()
