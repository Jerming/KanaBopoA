// Run on macOS with swift make-icon.swift /path/to/AppIcon.iconset
import AppKit
import CoreText

let space = CGColorSpace(name: CGColorSpace.sRGB)!
typealias Point = CGPoint
typealias Rect = CGRect
typealias Color = CGColor

func color(_ rgb: UInt32, _ alpha: CGFloat = 1) -> Color {
    Color(colorSpace: space, components: [
        CGFloat((rgb >> 16) & 255) / 255,
        CGFloat((rgb >> 8) & 255) / 255,
        CGFloat(rgb & 255) / 255, alpha
    ])!
}

func rounded(_ rect: Rect, _ r: CGFloat) -> CGPath {
    CGPath(roundedRect: rect, cornerWidth: r, cornerHeight: r, transform: nil)
}

// A smooth corner profile, tangent to both the horizontal and vertical edges.
func tile(_ inset: CGFloat) -> CGPath {
    let path = CGMutablePath()
    let factor = (1024 - inset * 2) / 824
    var t = CGAffineTransform(translationX: 512, y: 512).scaledBy(x: factor, y: factor)
    path.move(to: Point(x: 0, y: -412), transform: t)
    for _ in 0..<4 {
        path.addLine(to: Point(x: 139, y: -412), transform: t)
        path.addCurve(to: Point(x: 354, y: -354),
                      control1: Point(x: 263, y: -412), control2: Point(x: 313, y: -395), transform: t)
        path.addCurve(to: Point(x: 412, y: -139),
                      control1: Point(x: 395, y: -313), control2: Point(x: 412, y: -263), transform: t)
        path.addLine(to: Point(x: 412, y: 0), transform: t)
        t = t.rotated(by: .pi / 2)
    }
    path.closeSubpath()
    return path
}

struct Artwork {
    let c: CGContext
    let pixels: Int
    var tiny: Bool { pixels <= 32 }

    func layer(_ action: () -> Void) {
        c.saveGState()
        action()
        c.restoreGState()
    }

    func fill(_ path: CGPath, _ paint: Color, _ y: CGFloat = 0) {
        layer {
            c.translateBy(x: 0, y: y)
            c.addPath(path)
            c.setFillColor(paint)
            c.fillPath()
        }
    }

    func gradient(_ path: CGPath, _ paints: [Color], diagonal: CGFloat = 0) {
        let bounds = path.boundingBoxOfPath
        let ramp = CGGradient(colorsSpace: space, colors: paints as CFArray, locations: nil)!
        layer {
            c.addPath(path)
            c.clip()
            c.drawLinearGradient(ramp, start: Point(x: bounds.midX - diagonal, y: bounds.maxY),
                end: Point(x: bounds.midX + diagonal, y: bounds.minY),
                options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
    }

    func light(_ path: CGPath, _ point: Point, _ radius: CGFloat, _ rgb: UInt32, _ opacity: CGFloat) {
        let ramp = CGGradient(colorsSpace: space, colors: [color(rgb, opacity), color(rgb, 0)] as CFArray, locations: nil)!
        layer {
            c.addPath(path)
            c.clip()
            c.drawRadialGradient(ramp, startCenter: point, startRadius: 0,
                                 endCenter: point, endRadius: radius, options: [])
        }
    }

    func shadow(_ path: CGPath, _ opacity: CGFloat, _ y: CGFloat, _ blur: CGFloat) {
        let scale = c.ctm.a
        layer {
            c.setShadow(offset: CGSize(width: 0, height: y * scale), blur: blur * scale,
                        color: color(0x040522, opacity))
            fill(path, color(0x0A0B28))
        }
    }

    func background() {
        let outer = tile(100)
        let inner = tile(105)
        shadow(outer, 0.29, -10, 17)
        gradient(outer, [color(0x737EAE), color(0x42466E), color(0x1B1D39), color(0x0A0C25)])
        gradient(inner, [color(0x282E57), color(0x161938), color(0x10122D)], diagonal: 105)
        light(inner, Point(x: 224, y: 933), 650, 0x689CF2, 0.33)
        light(inner, Point(x: 911, y: 180), 545, 0x704AE4, 0.33)
        light(inner, Point(x: 85, y: 160), 430, 0x364895, 0.36)
    }

    enum Key: UInt16 {
        case kana = 0x3042   // あ
        case zhuyin = 0x3105 // ㄅ
        case latin = 0x0041  // A

        var fontName: String {
            switch self {
            case .kana: return "HiraginoSans-W7"
            case .zhuyin: return "PingFangTC-Semibold"
            case .latin: return "AvenirNext-Bold"
            }
        }
    }

    func glyph(_ key: Key, in bounds: Rect) {
        var ch = key.rawValue
        var glyph: CGGlyph = 0
        let font = [key.fontName, "PingFangTC-Semibold", "HiraginoSans-W6", "STHeitiTC-Medium"]
            .compactMap { NSFont(name: $0, size: 260) }
            .first { CTFontGetGlyphsForCharacters($0 as CTFont, &ch, &glyph, 1) }
        guard let font, glyph != 0,
              let outline = CTFontCreatePathForGlyph(font as CTFont, glyph, nil)
        else { fatalError("Missing typeface for keycap") }
        let box = outline.boundingBoxOfPath
        let ratio = min(bounds.width / box.width, bounds.height / box.height)
        var transform = CGAffineTransform(translationX: bounds.midX, y: bounds.midY)
            .scaledBy(x: ratio, y: ratio)
            .translatedBy(x: -box.midX, y: -box.midY)
        let ink = outline.copy(using: &transform)!
        let weight: CGFloat = key == .zhuyin ? (tiny ? 14 : 9) : (tiny ? 3 : 0)
        let mark = weight == 0 ? ink : ink.union(
            ink.copy(strokingWithWidth: weight, lineCap: .round, lineJoin: .round, miterLimit: 5)
        )
        fill(mark, color(0xF4FAFF, 0.54), -3)
        gradient(mark, [color(0x131C43), color(0x222E57)])
    }

    func cap(_ key: Key, x: CGFloat, y: CGFloat, scale: CGFloat) {
        layer {
            c.translateBy(x: x, y: y)
            c.scaleBy(x: scale, y: scale)
            let shades: [UInt32]
            switch key {
            case .kana: shades = [0x168B99, 0x31B6B7, 0xE5FFFF, 0x5AEBE1, 0xA2FFED, 0x65F4E1, 0x3DDFD7]
            case .zhuyin: shades = [0x5340B6, 0x7561DB, 0xF0EFFF, 0xAA9CFF, 0xCEC8FF, 0xB5AAFF, 0x9B8DFD]
            case .latin: shades = [0xBD5733, 0xEB7951, 0xFFF5D2, 0xFFAC7A, 0xFFE29D, 0xFFC882, 0xFFA470]
            }
            let foot = rounded(Rect(x: -183, y: -187, width: 366, height: 354), 85)
            shadow(foot, 0.61, -22, 33)
            shadow(foot, 0.58, -5, 9)
            gradient(foot, [color(shades[4]), color(shades[0])])
            let wall = rounded(Rect(x: -183, y: -177, width: 366, height: 350), 85)
            gradient(wall, [color(shades[4]), color(shades[1])])
            let rim = rounded(Rect(x: -183, y: -146, width: 366, height: 327), 85)
            gradient(rim, [color(shades[2]), color(shades[3])])
            let face = rounded(Rect(x: -177, y: -141, width: 354, height: 313), 79)
            gradient(face, [color(shades[4]), color(shades[5]), color(shades[6])], diagonal: 36)
            light(face, Point(x: -121, y: 149), 208, 0xFFFFFF, 0.14)
            let size: CGFloat = tiny ? 236 : (key == .kana ? 215 : 205)
            glyph(key, in: Rect(x: -size / 2, y: -size / 2 + 17, width: size, height: size))
        }
    }

    func directions() {
        layer {
            c.setLineWidth(tiny ? 34 : 26)
            c.setLineCap(.round)
            c.setLineJoin(.round)
            c.setStrokeColor(color(0x90EBE7, 0.95))
            c.move(to: Point(x: 209, y: 422))
            c.addCurve(to: Point(x: 292, y: 314), control1: Point(x: 209, y: 368),
                       control2: Point(x: 239, y: 324))
            c.move(to: Point(x: 259, y: 364))
            c.addLine(to: Point(x: 297, y: 312))
            c.addLine(to: Point(x: 245, y: 274))
            c.strokePath()
            c.setStrokeColor(color(0xBEB9FF, 0.95))
            c.move(to: Point(x: 731, y: 309))
            c.addCurve(to: Point(x: 817, y: 416), control1: Point(x: 780, y: 319),
                       control2: Point(x: 816, y: 362))
            c.move(to: Point(x: 768, y: 382))
            c.addLine(to: Point(x: 818, y: 423))
            c.addLine(to: Point(x: 859, y: 373))
            c.strokePath()
        }
    }

    func draw() {
        background()
        if pixels > 16 { directions() }
        cap(.kana, x: 340, y: 672, scale: 0.88)
        cap(.zhuyin, x: 684, y: 672, scale: 0.88)
        cap(.latin, x: 512, y: 362, scale: 0.96)
    }
}

func bitmap(_ size: Int) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                               isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
                               bitsPerPixel: 0)!
    rep.size = NSSize(width: size, height: size)
    return rep
}

func render(_ size: Int) -> Data {
    let surfaceSize = max(512, size * 2)
    let source = bitmap(surfaceSize)
    let graphics = NSGraphicsContext(bitmapImageRep: source)!
    let ctx = graphics.cgContext
    let scale = CGFloat(surfaceSize) / 1024
    ctx.scaleBy(x: scale, y: scale)
    ctx.setShouldAntialias(true)
    Artwork(c: ctx, pixels: size).draw()
    graphics.flushGraphics()
    let output = bitmap(size)
    let downsample = NSGraphicsContext(bitmapImageRep: output)!
    downsample.cgContext.interpolationQuality = .high
    downsample.cgContext.draw(source.cgImage!, in: Rect(x: 0, y: 0, width: size, height: size))
    downsample.flushGraphics()
    return output.representation(using: .png, properties: [:])!
}

guard CommandLine.arguments.count == 2 else {
    print("Usage: swift make-icon.swift /path/to/AppIcon.iconset")
    exit(64)
}
let iconset = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
    for scale in 1...2 {
        let name = "icon_\(points)x\(points)" + (scale == 2 ? "@2x" : "") + ".png"
        try render(points * scale).write(to: iconset.appendingPathComponent(name), options: .atomic)
    }
}
