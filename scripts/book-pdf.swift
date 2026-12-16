// scripts/book-pdf.swift: print site/book/index.html to a PDF, paginated, without a browser window.
// swiftc -O scripts/book-pdf.swift -o build/book-pdf && build/book-pdf site/book/index.html site/book/jmux-book.pdf
import AppKit
import PDFKit
import WebKit

let args = CommandLine.arguments
guard args.count == 3 else { print("usage: book-pdf <page.html> <out.pdf>"); exit(2) }
let page = URL(fileURLWithPath: args[1]), out = URL(fileURLWithPath: args[2])

var chapters: [String] = []

final class Printer: NSObject, WKNavigationDelegate {
    let paper = NSSize(width: 7 * 72, height: 10 * 72)
    lazy var web = WKWebView(frame: NSRect(x: 0, y: 0, width: 612, height: 792))
    lazy var window = NSWindow(contentRect: web.frame, styleMask: .borderless, backing: .buffered, defer: false)

    func start() {
        window.contentView = web
        web.appearance = NSAppearance(named: .aqua)
        web.navigationDelegate = self
        web.loadFileURL(page, allowingReadAccessTo: page.deletingLastPathComponent().deletingLastPathComponent())
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        web.evaluateJavaScript("[...document.querySelectorAll('section h1')].map(h => h.textContent)") { titles, _ in
            chapters = titles as? [String] ?? []
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.save() }
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { print("book-pdf: \(error.localizedDescription)"); exit(1) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { print("book-pdf: \(error.localizedDescription)"); exit(1) }

    func save() {
        let info = NSPrintInfo()
        info.paperSize = paper
        info.topMargin = 54; info.bottomMargin = 54; info.leftMargin = 54; info.rightMargin = 54
        info.horizontalPagination = .fit; info.verticalPagination = .automatic
        info.isHorizontallyCentered = false; info.isVerticallyCentered = false
        info.jobDisposition = .save
        info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = out
        let op = web.printOperation(with: info)
        op.showsPrintPanel = false; op.showsProgressPanel = false
        op.view?.frame = NSRect(origin: .zero, size: paper)
        op.runModal(for: window, delegate: self, didRun: #selector(done(_:success:context:)), contextInfo: nil)
    }

    @objc func done(_ op: NSPrintOperation, success: Bool, context: UnsafeMutableRawPointer?) {
        guard success, let doc = PDFDocument(url: out) else { print("book-pdf: printing failed"); exit(1) }
        finish(doc)
    }
}

/// Page numbers at the foot (not on the cover), and an outline of the chapters for the sidebar in Preview.
func finish(_ doc: PDFDocument) {
    let data = NSMutableData()
    var box = doc.page(at: 0)!.bounds(for: .mediaBox)
    let info = [kCGPDFContextTitle: "The jmux Book", kCGPDFContextAuthor: "Joshua Trommel"] as CFDictionary
    let cg = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &box, info)!
    for i in 0..<doc.pageCount {
        cg.beginPDFPage(nil)
        cg.drawPDFPage(doc.page(at: i)!.pageRef!)
        if i > 0 {
            NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: false)
            let n = NSAttributedString(string: "\(i + 1)", attributes: [.font: NSFont.systemFont(ofSize: 9), .foregroundColor: NSColor(white: 0.43, alpha: 1)])
            n.draw(at: NSPoint(x: box.midX - n.size().width / 2, y: 28))
        }
        cg.endPDFPage()
    }
    cg.closePDF()
    let numbered = PDFDocument(data: data as Data)!, root = PDFOutline()
    let squeeze = { (t: String) in t.filter { !$0.isWhitespace } }   // a PDF's text can lose the spaces in a heading
    for i in 2..<numbered.pageCount {
        let first = squeeze((numbered.page(at: i)!.string ?? "").split(separator: "\n").first.map(String.init) ?? "")
        guard let title = chapters.first(where: { squeeze($0) == first }) else { continue }
        let item = PDFOutline()
        item.label = title
        item.destination = PDFDestination(page: numbered.page(at: i)!, at: NSPoint(x: 0, y: box.maxY))
        root.insertChild(item, at: root.numberOfChildren)
    }
    guard !chapters.isEmpty, root.numberOfChildren == chapters.count else { print("book-pdf: found \(root.numberOfChildren) of \(chapters.count) chapters"); exit(1) }
    numbered.outlineRoot = root
    guard numbered.write(to: out) else { print("book-pdf: can't write \(out.path)"); exit(1) }
    print("book-pdf: \(out.path), \(numbered.pageCount) pages, \(root.numberOfChildren) in the outline"); exit(0)
}

let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
let printer = Printer()
printer.start()
DispatchQueue.main.asyncAfter(deadline: .now() + 90) { print("book-pdf: gave up after 90 s"); exit(1) }
app.run()
