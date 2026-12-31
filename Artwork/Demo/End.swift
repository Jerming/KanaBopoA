import AppKit

func endScene(_ t: F) {
    let pulse = step(t, 0, 0.42)
    let y = (1 - pulse) * 22
    layer {
        c.setAlpha(pulse)
        painted(logo, 549, 50 + y, 182, 182)
        label("小古注音   guBopomofo", 640, 266 + y, tc(44), .white)
    }
    let hit = step(t, 0.22, 0.68)
    let copy = "我和 AI 一起寫了這套輸入法"
    layer {
        c.setAlpha(hit)
        let f = tc(72)
        let start = (w - measure(copy, f)) / 2
        let line1 = NSMutableAttributedString(
            string: copy, attributes: [.font: f, .foregroundColor: NSColor.white])
        line1.addAttributes(
            [.foregroundColor: color(0x8FF3E2), .font: font(72, .bold)], range: (copy as NSString).range(of: "AI"))
        c.textMatrix = .identity
        c.textPosition = point(start, 411 + (1 - hit) * 20)
        CTLineDraw(CTLineCreateWithAttributedString(line1), c)
    }
    let detail = step(t, 0.48, 0.90)
    layer {
        c.setAlpha(detail)
        label("用 Codex 開發，打字時文字留在 Mac 上", 640, 490, tc(35, "Medium"), color(0xE1DFFF))
    }
    layer {
        c.setAlpha(step(t, 0.68, 1.04))
        label("github.com/Jerming/guBopomofo", 640, 594, font(35, .semibold), color(0x94F6E5))
        label("感謝小麥注音團隊與社群  ·  MIT 開源", 640, 651, tc(26, "Medium"), color(0xD6D2F7))
    }
}
