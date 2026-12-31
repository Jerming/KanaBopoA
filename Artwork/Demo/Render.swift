import AppKit
import CoreText
import Foundation

// AppKit draws in points. Keep the layout independent of export resolution.
typealias F = CGFloat
let w: F = 1280
let h: F = 720
let colors = [0xFFBE7C, 0x76EBDC, 0xB9A9FF, 0x82C9FF]
func color(_ n: Int, _ a: F = 1) -> NSColor { NSColor(rgb: n, alpha: a) }
var c: CGContext { NSGraphicsContext.current!.cgContext }
func rect(_ x: F, _ y: F, _ width: F, _ height: F) -> CGRect {
    CGRect(x: x, y: h - y - height, width: width, height: height)
}
func point(_ x: F, _ y: F) -> CGPoint { CGPoint(x: x, y: h - y) }
func layer(_ action: () -> Void) {
    c.saveGState()
    action()
    c.restoreGState()
}
func ease(_ t: F) -> F {
    let a = max(0, min(1, t))
    return a * a * (3 - 2 * a)
}
func step(_ t: F, _ begin: F, _ end: F) -> F { ease((t - begin) / (end - begin)) }
func box(_ x: F, _ y: F, _ width: F, _ height: F, _ r: F, _ ink: NSColor, _ stroke: NSColor? = nil, _ lw: F = 1.0)
{
    let path = NSBezierPath(roundedRect: rect(x, y, width, height), xRadius: r, yRadius: r)
    ink.setFill()
    path.fill()
    if let stroke {
        stroke.setStroke()
        path.lineWidth = lw
        path.stroke()
    }
}
func shadow(_ y: F, _ blur: F, _ alpha: F) {
    c.setShadow(offset: CGSize(width: 0, height: -y), blur: blur, color: color(0x0B0B30, alpha).cgColor)
}
func glow(_ x: F, _ y: F, _ radius: F, _ ink: Int, _ a: F) {
    let ramp = CGGradient(
        colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
        colors: [color(ink, a).cgColor, color(ink, 0).cgColor] as CFArray, locations: nil)!
    c.drawRadialGradient(
        ramp, startCenter: point(x, y), startRadius: 0, endCenter: point(x, y), endRadius: radius, options: [])
}
func font(_ size: F, _ weight: NSFont.Weight = .semibold) -> NSFont {
    NSFont.systemFont(ofSize: size, weight: weight)
}
func tc(_ size: F, _ weight: String = "Semibold") -> NSFont {
    NSFont(name: "PingFangTC-" + weight, size: size) ?? font(size)
}
func line(_ text: String, _ f: NSFont, _ ink: NSColor) -> CTLine {
    CTLineCreateWithAttributedString(
        NSAttributedString(string: text, attributes: [.font: f, .foregroundColor: ink]))
}
func measure(_ text: String, _ f: NSFont) -> F {
    F(CTLineGetTypographicBounds(line(text, f, .white), nil, nil, nil))
}
func label(_ text: String, _ x: F, _ y: F, _ f: NSFont, _ ink: NSColor, _ alignment: F = 0.5) {
    let l = line(text, f, ink)
    let bounds = CTLineGetBoundsWithOptions(l, [.useGlyphPathBounds])
    layer {
        c.textMatrix = .identity
        c.textPosition = CGPoint(x: x - bounds.minX - bounds.width * alignment, y: h - y - bounds.midY)
        CTLineDraw(l, c)
    }
}
func painted(_ img: NSImage, _ x: F, _ y: F, _ width: F, _ height: F, _ opacity: F = 1) {
    img.draw(
        in: rect(x, y, width, height), from: .zero, operation: .sourceOver, fraction: opacity,
        respectFlipped: false, hints: [.interpolation: NSImageInterpolation.high.rawValue])
}
let logo = NSImage(contentsOfFile: "Artwork/AppIcon.icns")!
func background() {
    let all = rect(0, 0, w, h)
    NSGradient(starting: color(0x1A1B4C), ending: color(0x29234C))!.draw(in: all, angle: -35)
    glow(1040, -200, 895, 0x557ECA, 0.87)
    glow(190, 430, 670, 0x8156E8, 0.75)
    glow(1190, 690, 620, 0x4A76DD, 0.58)
    // Broad sweeps echo the wave motif in Settings.
    for (i, alpha) in [0.08, 0.12, 0.23, 0.32].enumerated() {
        let d = F(i) * 25
        let p = NSBezierPath()
        p.move(to: point(-10, 245 + d * 1.78))
        p.curve(
            to: point(1290, 142 + d * 2.5), controlPoint1: point(360, 652 + d),
            controlPoint2: point(806, -122 + d * 3))
        p.line(to: point(1290, 750))
        p.line(to: point(-10, 750))
        p.close()
        color(0x141639, alpha).setFill()
        p.fill()
    }
    for i in 0..<15 {
        let d = F(i) * 8
        let p = NSBezierPath()
        p.move(to: point(-20, 350 + d * 2.6))
        p.curve(
            to: point(1310, 174 + d * 2.25), controlPoint1: point(360, 984 + d * 0.9),
            controlPoint2: point(905, 200 + d * 3))
        color(0xADAFFF, 0.085).setStroke()
        p.lineWidth = 1.4
        p.stroke()
    }
    glow(400, 905, 710, 0x080E2C, 0.65)
}
func info(_ mode: Int, _ caps: Bool = false) -> BadgeInfo {
    let source = InputChoice(
        id: mode > 2 ? InputChoice.integratedDomain : "demo",
        name: "", symbol: ["英", "日", "注", "注"][mode - 1])
    var state = BadgeInfo(source, mode == 4)
    state.capsLock = caps
    return state
}
func hud(_ mode: Int, _ x: F, _ y: F, _ size: F, _ caps: Bool = false, _ hover: Int = -1, _ press: Int = -1) {
    let r = rect(x, y, size, size * 46 / 104)
    layer {
        shadow(5, 14, 0.42)
        box(x + 2, y + 2, r.width - 4, r.height - 4, r.width * 0.14, color(0x1A2035))
    }
    KeyArt.draw(info(mode, caps), dark: true, hover: hover, pressed: press, in: r)
}
func caret(_ mode: Int, _ x: F, _ y: F, _ scale: F, _ caps: Bool = false) {
    let s = scale
    let visual = CaretArt.image(info(mode, caps).caretGlyph!, capsLock: caps)
    layer {
        shadow(4, 10, 0.23)
        box(x + 2 * s + 1, y + 5 * s + 1, 34 * s - 2, 30 * s - 2, 9 * s, color(0x203048))
    }
    painted(visual, x, y, 36 * s, 35 * s)
}
func staticHero() {
    background()
    painted(logo, 67, 29, 102, 102)
    label("小古注音", 184, 78, tc(47), .white, 0)
    label("guBopomofo", 403, 81, font(34, .medium), color(0xDAD8FF), 0)
    layer {
        shadow(18, 44, 0.30)
        box(72, 160, 1136, 341, 32, color(0xFDFDFF))
    }
    layer {
        NSBezierPath(roundedRect: rect(72, 160, 1136, 341), xRadius: 32, yRadius: 32).addClip()
        box(72, 160, 1136, 84, 0, color(0xF0F0F7))
        box(72, 243, 1136, 1.5, 0, color(0xDBDCE8))
    }
    for (i, col) in [0xFF6158, 0xFFBE31, 0x29C941].enumerated() {
        box(108 + F(i) * 33, 191, 22, 22, 11, color(col), color(0, 0.07))
    }
}
func button(_ mode: Int, _ intensity: F, _ pressure: F) {
    let x = 72 + F(mode - 1) * 290
    let y = 555 + pressure * 6
    let a = intensity
    let tint = colors[mode - 1]
    let highlight = color(tint, a)
    layer {
        shadow(6, 12, 0.25)
        box(x, y + 7 - pressure * 5, 266, 98, 24, color(0x0E1026))
    }
    box(x, y, 266, 98, 23, color(0x323558), color(0xFFFFFF, 0.24), 1.7)
    if a > 0 {
        box(x, y, 266, 98, 23, highlight, color(0xFFFFFF, 0.55 * a), 1.6)
    }
    let fg = NSColor.white.blended(withFraction: a, of: color(0x151C36))!
    let f2 = color(0xBFBFDC).blended(withFraction: a, of: color(0x26324D))!
    label("fn", x + 48, y + 48, font(36, .bold), fg)
    label("+", x + 88, y + 49, font(29, .medium), f2)
    label(String(mode), x + 123, y + 49, font(36, .bold), fg)
    box(x + 151, y + 30, 1.5, 38, 0, f2.withAlphaComponent(0.36))
    label(["英文", "日文", "繁體", "簡體"][mode - 1], x + 208, y + 49, tc(33), fg)
}
let jp = NSFont(name: "HiraginoSans-W5", size: 81) ?? tc(81)
let han = tc(90, "Medium")
let en = font(82, .medium)
// Elapsed seconds and the Fn shortcut used at each change.
let letters: [(F, Int)] = [(0, 2), (1.30, 4), (5.20, 3), (8.40, 1), (11.60, 2)]
func demo(_ t: F) {
    let episode = letters.lastIndex(where: { $0.0 <= t })!
    let (start, mode) = letters[episode]
    let elapsed = t - start
    let s = episode == 0 ? 1 : step(elapsed, 0, 0.16)
    let prev = letters[max(0, episode - 1)].1
    let push = episode == 0 ? 0 : step(elapsed, 0, 0.09) - step(elapsed, 0.10, 0.32)
    for k in 1...4 {
        let ink = mode == k ? s : prev == k ? 1 - s : 0
        button(k, ink, k == mode ? push : 0)
    }
    let breathe = 1 + 0.035 * push
    hud(mode, 1105 - 101 * breathe, 80 - 44.67 * breathe, 202 * breathe)
    var caption = "日文輸入「くに」"
    var words: [(String, NSFont)] = [("くに", jp)]
    var marked = false
    var committed: F = 0
    let blue = 0x4D6FEF
    var hitReturn = false
    if episode == 1 || episode == 2 {
        let simple = mode == 4
        if !simple { words.append(("国", han)) }
        let commit: F = simple ? 2.44 : 2.02
        caption = simple ? "一鍵切到簡體注音" : "切回繁體注音"
        var fragment = ""
        if elapsed >= 0.62 {
            // Marked text from the e, j, i, 6, Return engine probe.
            let syllables = ["ㄍ", "ㄍㄨ", "ㄍㄨㄛ", "國"]
            fragment = syllables[min(3, Int((elapsed - 0.62) / 0.22))]
            marked = true
            caption = elapsed < 1.28 ? "輸入 ㄍㄨㄛˊ" : simple ? "選字時看到「國」" : "一樣選「國」"
        }
        if elapsed >= commit {
            fragment = simple ? "国" : "國"
            marked = false
            caption = simple ? "送出簡體「国」" : "送出繁體「國」"
            hitReturn = true
            committed = step(elapsed, commit, commit + 0.15) - step(elapsed, commit + 0.70, commit + 1.04)
        }
        words.append((fragment, han))
    } else if episode == 3 {
        let n = max(0, min(7, Int((elapsed - 0.35) / 0.135)))
        caption = "切到英文輸入"
        words += [("国", han), ("國", han), (String("country".prefix(n)), en)]
    }
    let captionColor = color(0x31344B)
    if hitReturn {
        let start: F = 640 - (measure(caption, tc(37)) + 90) * 0.5
        box(start, 177, 68, 49, 11, color(0xFFFFFF), color(0xB4B6C9), 1.6)
        label("↩", start + 34, 200, font(31, .semibold), captionColor)
        label(caption, start + 90, 202, tc(37), captionColor, 0)
    } else {
        label(caption, 640, 202, tc(37), captionColor)
    }
    let space: F = 56
    let width = words.reduce(0) { $0 + measure($1.0, $1.1) } + space * F(words.count - 1)
    let reset = step(t, 11.23, 11.57)
    layer {
        c.setAlpha(1 - reset)
        var origin = (w - width) * 0.5
        for (i, entry) in words.enumerated() {
            let (piece, f) = entry
            let advance = measure(piece, f)
            let last = i == words.count - 1
            if last && committed > 0 {
                box(origin - 6, 339, advance + 12, 110, 14, color(colors[mode - 1], 0.48 * committed))
            }
            if !piece.isEmpty {
                let l = line(piece, f, color(0x171C34))
                layer {
                    c.textMatrix = .identity
                    c.textPosition = point(origin, 425)
                    CTLineDraw(l, c)
                }
            }
            if last && marked {
                box(origin, 448, advance, 4, 2, color(0x263453))
            }
            origin += advance + (last ? 0 : space)
        }
        let cursor = origin + 5
        box(cursor, 342, 5, 99, 2.5, color(blue, 0.94 - 0.48 * pow(max(0, cos(t * 7)), 6)))
        let factor: F = 2.0 + 0.075 * push
        caret(mode, cursor + 13, 334 - 35 * factor, factor)
    }
}

// Render either scene to a raw BGRA stream.
@main enum Render {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let args = CommandLine.arguments
        let movie = args[1]
        let fps = Int(args[2])!
        let width = Int(args[3])!
        let height = width * 9 / 16
        let scale = F(width) / w
        let size = width * height * 4
        let output = FileHandle.standardOutput
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        func context() -> CGContext {
            let g = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
            g.scaleBy(x: scale, y: scale)
            NSGraphicsContext.current = NSGraphicsContext(cgContext: g, flipped: false)
            return g
        }
        let back = context()
        if movie == "typing" { staticHero() } else { background() }
        back.flush()
        let target = context()
        let frames =
            args.count > 4
            ? args.dropFirst(4).map { Int($0)! }
            : Array(0..<(fps * (movie == "typing" ? 12 : (movie == "ui" ? 15 : 4))))
        for frame in frames {
            autoreleasepool {
                memcpy(target.data!, back.data!, size)
                let t = F(frame) / F(fps)
                if movie == "typing" { demo(t) } else if movie == "ui" { settingsScene(t) } else { endScene(t) }
                target.flush()
                output.write(Data(bytesNoCopy: target.data!, count: size, deallocator: .none))
            }
        }
    }
}
