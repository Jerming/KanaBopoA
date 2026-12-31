import AppKit

let pages = ["一般", "注音與選字", "使用者詞彙", "快捷鍵", "浮窗與游標", "進階"]
let guides = [
    ["一個視窗", "六頁設定", "切換繁簡輸出", "開啟每日更新檢查"],
    ["選字清楚", "打得順手", "選直排或橫排", "調整字體和選字鍵"],
    ["常用詞彙", "隨手加", "收錄常用人名", "排除不想看到的詞"],
    ["四組按鍵", "直接切換", "按住 Fn 加數字", "直達英、日、繁、簡"],
    ["游標旁", "看見繁簡", "右上浮窗、游標提示", "各自都能開關"],
    ["看繁體", "打簡體", "選字或送出時轉換", "由你決定"],
]
let shots: [NSImage] = (0...5).map { n in
    let path = CommandLine.arguments[0] as NSString
    return NSImage(contentsOfFile: path.deletingLastPathComponent + "/settings/settings-\(n).png")!
}
func drawPointer(x: F, y: F, press: F) {
    layer {
        c.translateBy(x: x, y: h - y)
        c.scaleBy(x: 1 - 0.10 * press, y: 1 - 0.10 * press)
        let p = NSBezierPath()
        p.move(to: .zero)
        for (x, y) in [(0, 32), (8, 24), (15, 39), (21, 36), (14, 22), (26, 22)] {
            p.line(to: CGPoint(x: x, y: -y))
        }
        p.close()
        p.lineJoinStyle = .round
        p.lineWidth = 3.25
        layer {
            shadow(3, 6, 0.64)
            NSColor.white.setStroke()
            p.stroke()
        }
        color(0x101125).setFill()
        p.fill()
    }
}
func settingsScene(_ t: F) {
    let frameTime: F = 2.5
    let index = Int(t / frameTime) % 6
    let elapsed = t.truncatingRemainder(dividingBy: frameTime)
    let next = (index + 1) % 6
    let tint = color(0xA4F6EB)
    let frame: F = 840
    let scale = frame / 767
    let left: F = 392
    let top = (h - scale * 584) / 2
    let width = frame
    let height = scale * 584
    let desc = guides[index]
    painted(logo, 41, 50, 92, 92)
    label("小古注音", 146, 79, tc(36), .white, 0)
    label("guBopomofo", 147, 120, font(25, .medium), color(0xD9D5FF), 0)
    let appear: F = index == 0 ? 1 : step(elapsed, 0, 0.18)
    let travel = step(elapsed, 1.81, 2.39)
    let tap = step(elapsed, 2.40, 2.5) + 1 - step(elapsed, 0, 0.14)
    let remain = 1 - step(elapsed, 2.34, 2.5)
    let offset = 11 * (1 - appear) - 7 * (1 - remain)
    layer {
        c.setAlpha(appear * remain)
        label("0\(index+1)", 54, 232 + offset, font(32, .bold), tint, 0)
        box(113, 219 + offset, 2, 26, 1, color(0xDDD8FF, 0.40))
        label(pages[index], 137, 232 + offset, tc(29), tint, 0)
        for i in 0...1 {
            label(desc[i], 50, 316 + offset + F(i) * 77, tc(58), .white, 0)
            label(desc[i + 2], 52, 488 + offset + F(i) * 48, tc(32, "Medium"), color(0xEBEAFF), 0)
        }
    }
    let leg = step(elapsed, 2.32, 2.5)
    for i in 0...5 {
        let on = index == i ? 1 - leg : (next == i ? leg : 0)
        box(54 + F(i) * 48, 628, 36, 6, 3, color(0xDBD9FF, 0.35))
        if on > 0 { box(54 + F(i) * 48, 628, 36, 6, 3, tint.withAlphaComponent(on)) }
    }
    let bounds = rect(left, top, width, height)
    let path = NSBezierPath(roundedRect: bounds, xRadius: 24, yRadius: 24)
    layer {
        shadow(16, 36, 0.51)
        color(0x222222).setFill()
        path.fill()
    }
    layer {
        path.addClip()
        painted(shots[index], left, top, width, height)
    }
    color(0xFFFFFF, 0.21).setStroke()
    path.lineWidth = 1.5
    path.stroke()
    let x = left + scale * 144
    let y = top + scale * (102.5 + F(index) * 40)
    let moveX = x + sin(travel * .pi) * (index == 5 ? 21 : 5)
    let moveY = y + scale * 40 * F(next - index) * travel
    if elapsed < 0.48 {
        let fraction = elapsed / 0.48
        let r: F = 8 + 26 * ease(fraction)
        let wave = NSBezierPath(ovalIn: rect(x - r, y - r, r * 2, r * 2))
        tint.withAlphaComponent(1 - fraction).setStroke()
        wave.lineWidth = 3
        wave.stroke()
    }
    drawPointer(x: moveX, y: moveY, press: tap)
}
