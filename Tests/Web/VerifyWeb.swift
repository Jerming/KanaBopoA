// Offline geometry and password exclusions using only the test app’s own AX elements.
import AppKit
import ApplicationServices
import Foundation
import WebKit

func attr(_ e: AXUIElement, _ name: String) -> CFTypeRef? {
    var v: CFTypeRef?
    guard AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success else { return nil }
    return v
}
func param(_ e: AXUIElement, _ name: String, _ v: CFTypeRef) -> CFTypeRef? {
    var val: CFTypeRef?
    guard AXUIElementCopyParameterizedAttributeValue(e, name as CFString, v, &val) == .success else { return nil }
    return val
}
func rect(_ raw: CFTypeRef?) -> CGRect? {
    guard let r = raw, CFGetTypeID(r) == AXValueGetTypeID() else { return nil }
    var box = CGRect.zero
    guard AXValueGetValue(r as! AXValue, .cgRect, &box) else { return nil }
    return box
}
func span(_ e: AXUIElement, _ i: Int, _ n: Int) -> CGRect? {
    var range = CFRange(location: i, length: n)
    return rect(param(e, "AXBoundsForRange", AXValueCreate(.cfRange, &range)!))
}
func fmt(_ box: CGRect?) -> String {
    guard let box else { return "nil" }
    return String(format: "(%.1f,%.1f %.1fx%.1f)", box.minX, box.minY, box.width, box.height)
}
func measure(_ expected: CGPoint, _ secure: Bool) -> String {
    let myself = AXUIElementCreateApplication(getpid())
    var raw: CFTypeRef?
    var result = AXUIElementCopyAttributeValue(myself, kAXFocusedUIElementAttribute as CFString, &raw)
    if result == .noValue || result == .attributeUnsupported,
        let window = attr(myself, "AXFocusedWindow"), CFGetTypeID(window) == AXUIElementGetTypeID()
    {
        result = AXUIElementCopyAttributeValue(window as! AXUIElement, kAXFocusedUIElementAttribute as CFString, &raw)
    }
    guard let r = raw, CFGetTypeID(r) == AXUIElementGetTypeID() else {
        return "No local AX focus \(result.rawValue)"
    }
    let e = r as! AXUIElement
    let start = ProcessInfo.processInfo.systemUptime
    let point: CaretAnchor?
    if case let .located(anchor) = CaretReader.read(element: e) { point = anchor } else { point = nil }
    let ms = 1000 * (ProcessInfo.processInfo.systemUptime - start)
    let role = attr(e, "AXRole") as? String ?? "nil"
    let subrole = attr(e, "AXSubrole") as? String ?? "-"
    let editable = (attr(e, "AXEditable") as? NSNumber)?.stringValue ?? "-"
    var message = "role=\(role):\(subrole) editable=\(editable)"
    if !secure {
        var range = CFRange()
        let total = attr(e, "AXNumberOfCharacters") as? Int
        if let selected = attr(e, "AXSelectedTextRange"), CFGetTypeID(selected) == AXValueGetTypeID(),
            AXValueGetValue(selected as! AXValue, .cfRange, &range)
        {
            message += " index=\(range.location)/\(total ?? -1) span=\(fmt(span(e,range.location,0)))"
            if let total, total > 0, range.location >= 0 {
                message += " adj=\(fmt(span(e,min(total-1,range.location),1)))"
            }
        }
        if let selected = attr(e, "AXSelectedTextMarkerRange"),
            CFGetTypeID(selected) == AXTextMarkerRangeGetTypeID()
        {
            message += " marker=\(fmt(rect(param(e,"AXBoundsForTextMarkerRange",selected))))"
        }
    }
    message += " time=\(String(format:"%.1f",ms))ms"
    if let pt = point {
        let dx = pt.rect.minX - expected.x
        let dy = pt.rect.midY - expected.y
        message += " anchor=\(fmt(pt.rect)) field=\(fmt(pt.field)) error=\(String(format:"%+.1f,%+.1f",dx,dy))"
        message += (abs(dx) < 4 && abs(dy) < 5 && !secure) ? " PASS" : " FAIL"
    } else {
        message += (secure && subrole == "AXSecureTextField") ? " hidden PASS" : " nil FAIL"
    }
    return message
}

let html = """
    <!doctype html><html><head><meta charset="UTF-8">
    <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'">
    <style>
    body {font: 13px system-ui; padding: 15px; margin:0; color:#101010; background:#f0f1f2}
    input, textarea, [contenteditable] {font:20px/26px Menlo, monospace; display:block; width:400px;
    padding:8px; margin:1px 0 8px; background:white; border:1px solid #888; box-sizing:content-box; border-radius:0; resize:none;
    -webkit-appearance:none; height:26px; }
    textarea, [contenteditable] {height:76px;}
    </style></head><body>
    Contenteditable<div id="ed" contenteditable="true" spellcheck="false"></div>
    Textarea<textarea id="ta" spellcheck="false"></textarea>
    Input<input id="in" type="text" autocomplete="off" spellcheck="false">
    Password<input id="pw" type="password" autocomplete="off">
    <script>
    function setup(id,off){
     const e=document.getElementById(id), val=off===0?'':'0123456789';
     if(id==='ed'){ e.innerHTML=val || '<br>'; } else { e.value=val; }
     e.focus();
     if(id==='ed'){
      const s=window.getSelection(),r=document.createRange();
      r.setStart(off ? e.firstChild : e,off); r.collapse(true);
      s.removeAllRanges(); s.addRange(r);
     }else{e.setSelectionRange(off,off)}
     const bounds=e.getBoundingClientRect();
     const ctx=document.createElement('canvas').getContext('2d');
     ctx.font='20px Menlo, monospace';
     return [bounds.left+9+ctx.measureText('0'.repeat(off)).width,bounds.top+9+13,document.activeElement===e?1:0];
    }
    </script></body></html>
    """

final class WebProbe: NSObject, NSApplicationDelegate, WKNavigationDelegate {
    var web: WKWebView!
    var win: NSWindow!
    func applicationDidFinishLaunching(_ notification: Notification) {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = WKWebsiteDataStore.nonPersistent()
        let frame = CGRect(x: 80, y: 180, width: 460, height: 430)
        win = NSWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: false)
        win.title = "Offline WebKit · Caret test"
        web = WKWebView(frame: frame, configuration: cfg)
        web.navigationDelegate = self
        win.contentView = web
        win.makeKeyAndOrderFront(nil)
        NSApplication.shared.activate(ignoringOtherApps: true)
        win.makeFirstResponder(web)
        web.loadHTMLString(html, baseURL: nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 19) {
            print("Timeout")
            exit(EXIT_FAILURE)
        }
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor in
            do {
                try await Task.sleep(nanoseconds: 300_000_000)
                guard win.isKeyWindow && NSApp.isActive else {
                    print("Test window is not active. Run again with the test window in front.")
                    exit(EXIT_FAILURE)
                }
                win.makeFirstResponder(web)
                let warmup = await Task.detached { measure(.zero, false) }.value
                print("Warmup", warmup)
                var passed = 0
                for id in ["ed", "ta", "in", "pw"] {
                    for index in [0, 4, 10] {
                        guard win.isKeyWindow && NSApp.isActive else {
                            print("Test window lost focus. Run again without switching apps.")
                            exit(EXIT_FAILURE)
                        }
                        guard let v = try await web.evaluateJavaScript("setup('\(id)',\(index))") as? [NSNumber],
                            v.count == 3
                        else {
                            print("JS setup failed")
                            continue
                        }
                        try await Task.sleep(nanoseconds: 290_000_000)
                        let frame = win.convertToScreen(web.convert(web.bounds, to: nil))
                        let expected = CGPoint(
                            x: frame.minX + v[0].doubleValue,
                            y: (NSScreen.screens.first?.frame.maxY ?? 0) - frame.maxY + v[1].doubleValue)
                        let m = await Task.detached { measure(expected, id == "pw") }.value
                        print(
                            id, index, v[2].intValue == 1 ? "focused" : "not focused",
                            String(format: "%.1f %.1f", expected.x, expected.y), m)
                        if v[2].intValue == 1 && m.hasSuffix(" PASS") { passed += 1 }
                        fflush(stdout)
                    }
                }
                print("WebKit geometry: \(passed)/12 passed")
                if passed == 12 { NSApp.terminate(nil) }
            } catch { print("Failure", error.localizedDescription) }
            exit(EXIT_FAILURE)
        }
    }
}

@main
struct VerifyWeb {
    @MainActor static func main() {
        let application = NSApplication.shared
        application.setActivationPolicy(.accessory)
        let probe = WebProbe()
        application.delegate = probe
        withExtendedLifetime(probe) { application.run() }
    }
}
