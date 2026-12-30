import AppKit

/// Exercise the same image renderer as the IMK panel, without starting AppKit,
/// querying the keyboard or instantiating a window.
enum BadgeRendering {
    private static func render(_ badge: InputCaretBadge, scale: Int, to url: URL) throws -> [UInt8] {
        let image = badge.image()
        precondition(image.size == CGSize(width: 34, height: 30))
        let width = 34 * scale, height = 30 * scale
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        image.draw(in: CGRect(origin: .zero, size: image.size))
        NSGraphicsContext.restoreGraphicsState()
        let png = NSBitmapImageRep(cgImage: context.makeImage()!)
        try png.representation(using: .png, properties: [:])!.write(to: url)
        return Array(UnsafeBufferPointer(
            start: context.data!.assumingMemoryBound(to: UInt8.self), count: width * height * 4))
    }

    static func test(in directory: URL) throws {
        for simple in [false, true] {
            let prefix = simple ? "simplified" : "traditional"
            let on = InputCaretBadge(simplified: simple, capsLock: true)
            let off = InputCaretBadge(simplified: simple, capsLock: false)
            precondition(on != off && on == InputCaretBadge(simplified: simple, capsLock: true))
            for scale in [1, 2] {
                let lit = try render(on, scale: scale,
                                     to: directory.appendingPathComponent("\(prefix)-on@\(scale)x.png"))
                let unlit = try render(off, scale: scale,
                                       to: directory.appendingPathComponent("\(prefix)-off@\(scale)x.png"))
                let width = 34 * scale
                let middle = 4 * (Int(4.5 * Double(scale)) * width + 7 * scale)
                precondition(Array(lit[middle..<(middle + 4)]) == [0, 223, 0, 255])
                var changed = 0
                for i in stride(from: 0, to: lit.count, by: 4) {
                    precondition(lit[i + 3] == unlit[i + 3])
                    guard lit[i..<(i + 3)] != unlit[i..<(i + 3)] else { continue }
                    let x = i / 4 % width, y = i / 4 / width
                    precondition((5 * scale)..<(9 * scale) ~= x)
                    precondition((5 * scale / 2)..<((13 * scale + 1) / 2) ~= y)
                    changed += 1
                }
                precondition(changed >= 10 * scale * scale)
            }
        }
        print("PASS 1x and 2x Caps Lock dot color, bounds and transparency in both scripts")
    }
}
