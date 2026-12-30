import AppKit

/// Exercise the same image renderer as the IMK panel, without starting AppKit,
/// querying the keyboard or instantiating a window.
enum BadgeRendering {
    private static func render(_ badge: InputCaretBadge, scale: Int, to url: URL) throws -> [UInt8] {
        let image = badge.image()
        precondition(image.size == CGSize(width: 36, height: 35))
        let width = 36 * scale, height = 35 * scale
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
                let width = 36 * scale
                let diameter = 13 * scale
                let middle = diameter / 2
                // The whole circle must be present, including the parts above
                // and to the left of the artwork. Leave corners transparent.
                precondition(lit[3] == 0)
                precondition(lit[4 * middle + 3] > 0)
                precondition(lit[4 * middle * width + 3] > 0)
                var changed = 0
                for i in stride(from: 0, to: lit.count, by: 4) {
                    let x = i / 4 % width, y = i / 4 / width
                    if x < 2 * scale || y < 5 * scale { precondition(unlit[i + 3] == 0) }
                    let radius = Double(diameter) / 2
                    let distance = hypot(Double(x) + 0.5 - radius, Double(y) + 0.5 - radius)
                    if distance < radius - 1 {
                        precondition(Array(lit[i..<(i + 4)]) == [0, 240, 0, 255])
                    }
                    guard lit[i..<(i + 4)] != unlit[i..<(i + 4)] else { continue }
                    precondition(x < diameter && y < diameter && distance <= radius + 1)
                    changed += 1
                }
                precondition(changed >= 125 * scale * scale)
            }
        }
        print("PASS 1x and 2x Caps Lock dot color, bounds and transparency in both scripts")
    }
}
