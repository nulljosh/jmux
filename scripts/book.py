#!/usr/bin/env python3
"""scripts/book.py: make site/book/index.html from docs/book/*.md.

Fails when a version that's out has no chapter that covers it (the "covers:" comment at the top of each), or when a
link or picture leads nowhere. `--check` only looks, and also fails when site/book is out of date. The PDF is printed from the page by scripts/book-pdf.swift."""
import html, os, plistlib, re, shutil, sys

os.chdir(os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
SRC, OUT = "docs/book", "site/book"
VERSION = plistlib.load(open("Resources/Info.plist", "rb"))["CFBundleShortVersionString"]


def die(m): sys.exit("book: " + m)


def inline(s):
    codes = []
    def keep(m): codes.append("<code>" + html.escape(m[1], quote=False) + "</code>"); return f"\0{len(codes) - 1}\0"
    s = html.escape(re.sub(r"`([^`]+)`", keep, s), quote=False)
    s = re.sub(r'(^|[\s(\[*])"', "\\1\u201c", s).replace('"', "\u201d").replace("'", "\u2019")
    s = re.sub(r"\*\*(.+?)\*\*", r"<strong>\1</strong>", s)
    s = re.sub(r"\[([^\]]+)\]\(([^)]+)\)", r'<a href="\2">\1</a>', s)
    return re.sub("\0(\\d+)\0", lambda m: codes[int(m[1])], s)


def picture(alt, path):
    f = os.path.join(SRC, path)
    if not os.path.exists(f): die(f"no picture at {f}")
    return f"<figure>{open(f).read().strip()}<figcaption>{inline(alt)}</figcaption></figure>"   # inline, so it takes the page's colours


def render(text):
    out, lines, i = [], text.split("\n"), 0
    while i < len(lines):
        l = lines[i]
        if not l.strip() or l.startswith("<!--"): i += 1
        elif l.startswith("```"):
            j = i + 1
            while not lines[j].startswith("```"): j += 1
            out.append("<pre><code>" + html.escape("\n".join(lines[i + 1:j]), quote=False) + "</code></pre>"); i = j + 1
        elif m := re.match(r"(#+) (.+)", l): out.append(f"<h{len(m[1])}>{inline(m[2])}</h{len(m[1])}>"); i += 1
        elif m := re.match(r"!\[(.+?)\]\((.+?)\)", l): out.append(picture(m[1], m[2])); i += 1
        elif l.startswith("> "):
            kind = "try" if l.startswith("> **Try") else "note"
            out.append(f'<aside class="{kind}"><p>{inline(l[2:])}</p></aside>'); i += 1
        elif l.startswith("|"):
            rows = []
            while i < len(lines) and lines[i].startswith("|"): rows.append([c.strip() for c in lines[i].strip("|").split("|")]); i += 1
            row = lambda r, t: "<tr>" + "".join(f"<{t}>{inline(c)}</{t}>" for c in r) + "</tr>"
            out.append("<table><thead>" + row(rows[0], "th") + "</thead><tbody>" + "".join(row(r, "td") for r in rows[2:]) + "</tbody></table>")
        else:
            j = i
            while j < len(lines) and lines[j].strip() and not re.match(r"```|#|>|\||!\[", lines[j]): j += 1
            out.append(f"<p>{inline(' '.join(lines[i:j]))}</p>"); i = j
    kept, i = [], 0   # a heading stays with what follows it, so a printed page never ends on one
    while i < len(out):
        j = i
        while j < len(out) - 1 and re.match(r"<h[12]>", out[j]): j += 1
        if j < len(out) - 1 and j > i and len(out[j]) < 320 and out[j].startswith("<p>"): j += 1
        kept.append('<div class="keep">' + "\n".join(out[i:j + 1]) + "</div>" if j > i else out[i]); i = j + 1
    return "\n".join(kept)


files = sorted(f for f in os.listdir(SRC) if re.match(r"\d\d-.+\.md$", f)) + ["words.md"]
covered, chapters, toc = set(), [], []
for f in files:
    text = open(os.path.join(SRC, f), encoding="utf-8").read()
    if m := re.search(r"<!-- covers: ?([\d, -]*)-->", text):
        for part in filter(None, (p.strip() for p in m[1].split(","))):
            a, _, b = part.partition("-"); covered |= set(range(int(a), int(b or a) + 1))
    for bad in ("—", "–"):
        if bad in text: die(f"{f} has a long dash in it")
    title = re.search(r"^# (.+)$", text, re.M)[1]; slug = re.sub(r"^\d\d-|\.md$", "", f)
    toc.append(f'<li><a href="#{slug}">{inline(re.sub(r"^[0-9]+[.] ", "", title))}</a></li>')
    chapters.append(f'<section id="{slug}">\n{render(text)}\n</section>')
missing = sorted(set(range(1, int(VERSION.split(".")[0]) + 1)) - covered)
if missing: die("no chapter covers version " + ", ".join(map(str, missing)) + ": write it, and put the number in that chapter's covers line")
page = open(os.path.join(SRC, "page.html"), encoding="utf-8").read()
for k, v in {"version": VERSION, "major": VERSION.split(".")[0], "toc": "\n".join(toc), "chapters": "\n".join(chapters)}.items(): page = page.replace("{{" + k + "}}", v)
if "--check" in sys.argv:
    built = os.path.join(OUT, "index.html")
    if not os.path.exists(built) or open(built, encoding="utf-8").read() != page: die("site/book is older than docs/book: run scripts/book.py")
    print(f"book: {len(files)} parts, every version to {VERSION} is covered"); sys.exit()
os.makedirs(OUT, exist_ok=True)
open(os.path.join(OUT, "index.html"), "w", encoding="utf-8").write(page)
shutil.copy(os.path.join(SRC, "book.css"), OUT)
print(f"book: {OUT}/index.html, {len(files)} parts, {sum(len(open(os.path.join(SRC, f)).read().split()) for f in files)} words")
