import AppKit

let output = URL(fileURLWithPath: CommandLine.arguments[1])
func c(_ rgb: UInt32, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(rgb >> 16 & 255)/255, green: CGFloat(rgb >> 8 & 255)/255, blue: CGFloat(rgb & 255)/255, alpha: a)
}
let w: CGFloat = 624, h: CGFloat = 390
func box(_ x: CGFloat,_ y: CGFloat,_ width: CGFloat,_ height: CGFloat,_ r: CGFloat,_ col: NSColor) {
    col.setFill()
    NSBezierPath(roundedRect: NSRect(x:x,y:h-y-height,width:width,height:height),xRadius:r,yRadius:r).fill()
}
func label(_ s: String, _ cx: CGFloat,_ cy: CGFloat,_ size: CGFloat,_ wt: NSFont.Weight,_ color: NSColor, _ lang: String? = nil) {
    let font = NSFont.systemFont(ofSize:size,weight:wt)
    let text = NSAttributedString(string:s,attributes:[.font:font,.foregroundColor:color])
    let sz = text.size()
    text.draw(at:NSPoint(x:(cx-sz.width/2).rounded(), y:(h-cy-sz.height/2).rounded()))
}
var representations: [NSImageRep] = []
for z in [1,2] {
    let scale=CGFloat(z)
    let rep = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:Int(w*scale),pixelsHigh:Int(h*scale),bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
    rep.size = NSSize(width:w,height:h)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep:rep)!
    let navy = c(0x1D2347)
    let sky = NSGradient(starting: c(0xEFF1FC), ending: c(0xF9FAFF))!
    sky.draw(in: NSMakeRect(0,0,w,h), angle: 90)
    label("小古注音",w/2,35,26,.bold,navy)
    label("拖到「應用程式」，再從那裡開啟小古注音。",w/2,71,15,.medium,c(0x535977))
    for x in [CGFloat(157), CGFloat(467)] {
        box(x-78,99,156,162,28,c(0xDCE1F7,0.55))
        box(x-78,97,156,162,28,c(0xFFFFFF,0.92))
    }
    let arrow=NSBezierPath()
    arrow.lineCapStyle = .round
    arrow.lineJoinStyle = .round
    arrow.lineWidth = 5
    arrow.move(to: NSPoint(x:280,y:h-164))
    arrow.line(to: NSPoint(x:344,y:h-164))
    arrow.move(to: NSPoint(x:330,y:h-178))
    arrow.line(to: NSPoint(x:344,y:h-164))
    arrow.line(to: NSPoint(x:330,y:h-150))
    c(0x6A5ADD).setStroke()
    arrow.stroke()
    let gradient=NSGradient(starting:c(0x172044),ending:c(0x2A285C))!
    gradient.draw(in:NSMakeRect(0,0,w,109),angle:0)
    for (i, item) in [("A",0xFFD195 as UInt32),("あ",0x72F1E5),("繁",0xC8BFFF),("简",0xC8BFFF)].enumerated() {
        let x=CGFloat(111+i*134)
        box(x-53,303,62,31,8,c(0xFFFFFF,0.11))
        label("Fn + \(i+1)",x-22,318,14,.semibold,c(0xF6F7FF))
        label(item.0,x+34,318,21,.bold,c(item.1))
    }
    label("首次開啟時，若 macOS 詢問是否允許啟用小古注音，請按「允許」。",w/2,360,13,.medium,c(0xDBDFF9))
    NSGraphicsContext.restoreGraphicsState()
    representations.append(rep)
    try rep.representation(using:.png,properties:[:])!.write(to: output.appendingPathComponent(z==1 ? "install.png" : "install@2x.png"))
}
let background = NSBitmapImageRep.representationOfImageReps(in: representations, using: .tiff, properties: [:])!
try background.write(to: output.appendingPathComponent("layout.tiff"))
