// jmux-ax: reads and drives Mac apps through the Accessibility API, for `jmux mac`.
// jmux starts it once and keeps it. It prints "ready", then answers one command per line:
//   apps                    running apps: [{name, bundle, pid, front, hidden, menubar}]
//   ui PID [menus]          the app's windows (or its menu bar) as a flat list of elements
//   press PID:N             element N of that app's last `ui`: press it, else select or focus it
//   set PID:N TEXT          put TEXT in that element (a text field)
//   type PID TEXT           insert TEXT at the app's cursor
//   key PID CODE FLAGS      one key (a Mac virtual key code); flags: 1 cmd, 2 shift, 4 option, 8 control
//   menu PID A > B > C      choose a menu item by its path
//   shot PID FILE           a PNG of the app's front window
//   trusted                 "ok yes" when jmux has Accessibility access
// Replies: "ok", "ok <data>", "soft <why>" (jmux keeps the helper), "error <why>" (it starts a new one).
// Nothing here moves the mouse or brings the app to the front.
import AppKit
import ApplicationServices

setvbuf(stdout, nil, _IOLBF, 0)
func say(_ s: String) { print(s); fflush(stdout) }

/// The elements of each app's last `ui`, so `press N` and `set N` reach the same one.
var walked: [pid_t: [AXUIElement]] = [:]

func attr(_ e: AXUIElement, _ a: String) -> CFTypeRef? {
    var v: CFTypeRef?
    return AXUIElementCopyAttributeValue(e, a as CFString, &v) == .success ? v : nil
}

func text(_ v: CFTypeRef?) -> String {
    if let s = v as? String { return s }
    if let a = v as? NSAttributedString { return a.string }
    if let n = v as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() { return n.stringValue }
    if let n = v as? NSNumber { return n.boolValue ? "1" : "0" }
    return ""
}

func axValue<T>(_ v: CFTypeRef?, _ type: AXValueType, _ zero: T) -> T {
    var out = zero
    guard let v, CFGetTypeID(v) == AXValueGetTypeID() else { return out }
    AXValueGetValue(unsafeBitCast(v, to: AXValue.self), type, &out)
    return out
}

func elements(_ v: CFTypeRef?) -> [AXUIElement] {
    guard let a = v as? [AnyObject] else { return [] }
    return a.compactMap { CFGetTypeID($0) == AXUIElementGetTypeID() ? unsafeBitCast($0, to: AXUIElement.self) : nil }
}

func oneLine(_ s: String, max: Int = 200) -> String {
    let t = s.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
    return t.count > max ? String(t.prefix(max)) + "…" : t
}

func json(_ o: Any) -> String {
    String(decoding: (try? JSONSerialization.data(withJSONObject: o)) ?? Data("[]".utf8), as: UTF8.self)
}

let fields = ["AXRole", "AXSubrole", "AXTitle", "AXDescription", "AXValue", "AXIdentifier", "AXPosition", "AXSize",
              "AXChildren", "AXPlaceholderValue", "AXEnabled", "AXFocused"]
let subroles: Set<String> = ["AXSearchField", "AXSecureTextField", "AXSwitch"]
let windowButtons = ["AXCloseButton": "close", "AXMinimizeButton": "minimize", "AXZoomButton": "zoom", "AXFullScreenButton": "full screen"]
let entry: Set<String> = ["TextField", "TextArea", "ComboBox", "SearchField", "SecureTextField", "PopUpButton", "Slider"]

/// Every element under the roots, depth first, as JSON rows; the AXUIElements in the same order.
func walk(_ roots: [AXUIElement]) -> ([[String: Any]], [AXUIElement]) {
    var rows: [[String: Any]] = [], els: [AXUIElement] = []
    let started = Date()
    func visit(_ e: AXUIElement, _ depth: Int) {
        guard els.count < 3000, depth <= 60, Date().timeIntervalSince(started) < 8 else { return }
        var raw: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(e, fields as CFArray, AXCopyMultipleAttributeOptions(rawValue: 0), &raw) == .success,
              let vals = raw as? [AnyObject], vals.count == fields.count else { return }
        func v(_ i: Int) -> CFTypeRef? {
            let x = vals[i]
            return CFGetTypeID(x) == AXValueGetTypeID() && AXValueGetType(unsafeBitCast(x, to: AXValue.self)) == .axError ? nil : x
        }
        var role = text(v(0)), sub = text(v(1))
        if subroles.contains(sub) { role = sub }
        if role.hasPrefix("AX") { role.removeFirst(2) }
        var label = text(v(2)); if label.isEmpty { label = text(v(3)) }
        if label.isEmpty, let w = windowButtons[sub] { label = w }
        var value = (role == "SecureTextField") ? "" : text(v(4))
        if role == "StaticText", label.isEmpty { label = value; value = "" }
        if label.isEmpty, entry.contains(role) {
            // A field's label is often a text beside it (AXTitleUIElement), else its placeholder.
            if let t = attr(e, "AXTitleUIElement"), CFGetTypeID(t) == AXUIElementGetTypeID() {
                let te = unsafeBitCast(t, to: AXUIElement.self)
                label = text(attr(te, "AXValue")); if label.isEmpty { label = text(attr(te, "AXTitle")) }
            }
            if label.isEmpty { label = text(v(9)) }
        }
        let p = axValue(v(6), .cgPoint, CGPoint.zero), s = axValue(v(7), .cgSize, CGSize.zero)
        var row: [String: Any] = ["role": role, "label": oneLine(label), "value": oneLine(value), "id": text(v(5)),
                                  "frame": [p.x, p.y, s.width, s.height].map { Double($0) }, "depth": depth]
        if (v(10) as? Bool) == false { row["enabled"] = false }
        if (v(11) as? Bool) == true { row["focused"] = true }
        rows.append(row); els.append(e)
        for c in elements(v(8)) { visit(c, depth + 1) }
    }
    for r in roots { visit(r, 0) }
    return (rows, els)
}

func app(_ pidArg: Substring?) -> (pid_t, AXUIElement)? {
    guard let s = pidArg, let pid = pid_t(s), pid > 0 else { return nil }
    return (pid, AXUIElementCreateApplication(pid))
}

/// The element `press PID:N` and `set PID:N` mean, if the app's last `ui` still has it.
func element(_ ref: Substring) -> AXUIElement? {
    let p = ref.split(separator: ":")
    guard p.count == 2, let pid = pid_t(p[0]), let i = Int(p[1]), let els = walked[pid], els.indices.contains(i) else { return nil }
    return els[i]
}

func actions(_ e: AXUIElement) -> [String] {
    var names: CFArray?
    AXUIElementCopyActionNames(e, &names)
    return (names as? [String]) ?? []
}

func settable(_ e: AXUIElement, _ a: String) -> Bool {
    var ok = DarwinBoolean(false)
    return AXUIElementIsAttributeSettable(e, a as CFString, &ok) == .success && ok.boolValue
}

/// Press it the way it wants to be pressed: a button's press, a row's select, a field's focus.
func press(_ e: AXUIElement) -> String {
    let acts = actions(e)
    for a in ["AXPress", "AXConfirm", "AXPick", "AXOpen"] where acts.contains(a) {
        let r = AXUIElementPerformAction(e, a as CFString)
        if r == .success { return "ok " + a.dropFirst(2).lowercased() }
        if r == .invalidUIElement { return "soft stale" }
    }
    // A row, or something inside one (a cell, its text): select the row.
    var cur: AXUIElement? = e
    for _ in 0..<4 {
        guard let c = cur else { break }
        if settable(c, "AXSelected"), AXUIElementSetAttributeValue(c, "AXSelected" as CFString, kCFBooleanTrue) == .success { return "ok select" }
        cur = attr(c, "AXParent").map { unsafeBitCast($0, to: AXUIElement.self) }
    }
    if settable(e, "AXFocused"), AXUIElementSetAttributeValue(e, "AXFocused" as CFString, kCFBooleanTrue) == .success { return "ok focus" }
    if attr(e, "AXRole") == nil { return "soft stale" }
    return "soft it can't be pressed (actions: \(acts.isEmpty ? "none" : acts.map { String($0.dropFirst(2)) }.joined(separator: ", ")))"
}

func setText(_ e: AXUIElement, _ t: String) -> String {
    guard attr(e, "AXRole") != nil else { return "soft stale" }
    guard settable(e, "AXValue") else { return "soft it doesn't take text" }
    _ = AXUIElementSetAttributeValue(e, "AXFocused" as CFString, kCFBooleanTrue)
    guard AXUIElementSetAttributeValue(e, "AXValue" as CFString, t as CFString) == .success else { return "soft it didn't take the text" }
    return "ok"
}

/// Keys go to the app itself, not to whatever is in front.
func post(_ pid: pid_t, code: CGKeyCode, flags: CGEventFlags, unicode: [UniChar] = []) {
    let src = CGEventSource(stateID: .hidSystemState)
    for down in [true, false] {
        guard let ev = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: down) else { continue }
        ev.flags = flags
        if !unicode.isEmpty { ev.keyboardSetUnicodeString(stringLength: unicode.count, unicodeString: unicode) }
        ev.postToPid(pid)
        usleep(8000)
    }
}

func typeText(_ pid: pid_t, _ a: AXUIElement, _ t: String) -> String {
    // Insert at the cursor through the focused element when it allows that; else as key presses.
    if let f = attr(a, "AXFocusedUIElement"), CFGetTypeID(f) == AXUIElementGetTypeID() {
        let fe = unsafeBitCast(f, to: AXUIElement.self)
        if !t.contains(where: \.isNewline), settable(fe, "AXSelectedText"),
           AXUIElementSetAttributeValue(fe, "AXSelectedText" as CFString, t as CFString) == .success { return "ok" }
    }
    for c in t {
        if c.isNewline { post(pid, code: 36, flags: []); continue }
        if c == "\t" { post(pid, code: 48, flags: []); continue }
        post(pid, code: 0, flags: [], unicode: Array(String(c).utf16))
    }
    return "ok"
}

func norm(_ s: String) -> String {
    var t = s.lowercased().trimmingCharacters(in: .whitespaces)
    for e in ["…", "..."] where t.hasSuffix(e) { t = String(t.dropLast(e.count)).trimmingCharacters(in: .whitespaces) }
    return t
}

/// File > Save…: each step a menu bar item or menu item by title (ignoring case and a trailing …).
func menu(_ a: AXUIElement, _ path: String) -> String {
    let steps = path.components(separatedBy: ">").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    guard !steps.isEmpty else { return "soft menu File > Save" }
    guard let bar = attr(a, "AXMenuBar"), CFGetTypeID(bar) == AXUIElementGetTypeID() else { return "soft the app has no menu bar" }
    var items = elements(attr(unsafeBitCast(bar, to: AXUIElement.self), "AXChildren"))
    var where_ = "the menu bar", done: [String] = []
    for (i, step) in steps.enumerated() {
        let titled = items.map { ($0, text(attr($0, "AXTitle"))) }.filter { !$0.1.isEmpty }
        guard let hit = titled.first(where: { norm($0.1) == norm(step) }) ?? titled.first(where: { norm($0.1).hasPrefix(norm(step)) }) else {
            return "soft no \"\(step)\" in \(where_): " + titled.map(\.1).prefix(30).joined(separator: ", ")
        }
        done.append(hit.1)
        if i == steps.count - 1 {
            if (attr(hit.0, "AXEnabled") as? Bool) == false { return "soft \(done.joined(separator: " > ")) is dimmed" }
            let r = AXUIElementPerformAction(hit.0, "AXPress" as CFString)
            return r == .success ? "ok " + done.joined(separator: " > ") : "soft \(done.joined(separator: " > ")) didn't respond"
        }
        // A menu bar item or submenu holds one AXMenu, which holds the items.
        let sub = elements(attr(hit.0, "AXChildren")).first
        guard let sub else { return "soft \(done.joined(separator: " > ")) has no menu" }
        items = elements(attr(sub, "AXChildren"))
        where_ = done.joined(separator: " > ")
    }
    return "soft nothing chosen"
}

func shot(_ pid: pid_t, _ file: String) -> String {
    guard CGPreflightScreenCaptureAccess() else { return "error screen" }
    let info = (CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]) ?? []
    guard let w = info.first(where: {
        ($0[kCGWindowOwnerPID as String] as? Int) == Int(pid) && ($0[kCGWindowLayer as String] as? Int) == 0
            && (($0[kCGWindowBounds as String] as? [String: Double])?["Width"] ?? 0) > 1
    }), let id = w[kCGWindowNumber as String] as? Int else { return "soft no window to take a picture of" }
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    p.arguments = ["-x", "-o", "-l", String(id), file]
    guard (try? p.run()) != nil else { return "soft can't run screencapture" }
    p.waitUntilExit()
    return FileManager.default.fileExists(atPath: file) ? "ok" : "soft screencapture made no picture"
}

func handle(_ line: String) -> String {
    let f = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: false)
    let cmd = f.first.map(String.init) ?? ""
    if cmd == "apps" {
        // Dock apps first, then menu bar apps (accessory), which jmux reaches by name but doesn't list.
        let all = NSWorkspace.shared.runningApplications
        let list = (all.filter { $0.activationPolicy == .regular } + all.filter { $0.activationPolicy == .accessory }).map {
            ["name": $0.localizedName ?? "", "bundle": $0.bundleIdentifier ?? "", "pid": Int($0.processIdentifier),
             "front": $0.isActive, "hidden": $0.isHidden, "menubar": $0.activationPolicy == .accessory] as [String: Any]
        }
        return "ok " + json(list)
    }
    // "error", so jmux starts a new helper next time: one that's already running may not see a new grant.
    if cmd == "screen" { return CGPreflightScreenCaptureAccess() ? "ok" : "error screen" }
    if cmd == "trusted" { return AXIsProcessTrusted() ? "ok yes" : "ok no" }
    guard AXIsProcessTrusted() else { return "error untrusted" }
    // Tabs and newlines arrive as the unit and record separators, so a command stays one line.
    let rest = (f.count > 2 ? String(f[2]) : "").replacingOccurrences(of: "\u{1E}", with: "\t").replacingOccurrences(of: "\u{1F}", with: "\n")
    switch cmd {
    case "ui":
        guard let (pid, a) = app(f.count > 1 ? f[1] : nil) else { return "soft ui PID" }
        AXUIElementSetAttributeValue(a, "AXManualAccessibility" as CFString, kCFBooleanTrue)  // Electron apps build their tree on request
        var roots: [AXUIElement]
        if rest == "menus" {
            roots = attr(a, "AXMenuBar").map { [unsafeBitCast($0, to: AXUIElement.self)] } ?? []
        } else {
            roots = elements(attr(a, "AXWindows"))
            if roots.isEmpty, attr(a, "AXRole") == nil { return "soft the app didn't answer (is it still starting?)" }
        }
        let (rows, els) = walk(roots)
        walked[pid] = els
        return "ok " + json(rows)
    case "press", "set":
        guard f.count > 1, let e = element(f[1]) else { return "soft stale" }
        return cmd == "press" ? press(e) : setText(e, rest)
    case "type":
        guard let (pid, a) = app(f.count > 1 ? f[1] : nil) else { return "soft type PID TEXT" }
        return typeText(pid, a, rest)
    case "key":
        let k = rest.split(separator: " ")
        guard let (pid, _) = app(f.count > 1 ? f[1] : nil), k.count == 2, let code = CGKeyCode(k[0]), let m = Int(k[1]) else { return "soft key PID CODE FLAGS" }
        var flags: CGEventFlags = []
        if m & 1 != 0 { flags.insert(.maskCommand) }
        if m & 2 != 0 { flags.insert(.maskShift) }
        if m & 4 != 0 { flags.insert(.maskAlternate) }
        if m & 8 != 0 { flags.insert(.maskControl) }
        post(pid, code: code, flags: flags)
        return "ok"
    case "menu":
        guard let (_, a) = app(f.count > 1 ? f[1] : nil) else { return "soft menu PID PATH" }
        return menu(a, rest)
    case "shot":
        guard let (pid, _) = app(f.count > 1 ? f[1] : nil), !rest.isEmpty else { return "soft shot PID FILE" }
        return shot(pid, rest)
    default:
        return "soft unknown command: \(cmd)"
    }
}

// Commands are read off the main thread and run on it, so NSWorkspace's app list stays current.
AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 3)
say("ready")
DispatchQueue.global().async {
    while let line = readLine() {
        var r = ""
        DispatchQueue.main.sync { r = handle(line) }
        say(r)
    }
    exit(0)
}
RunLoop.main.run()
