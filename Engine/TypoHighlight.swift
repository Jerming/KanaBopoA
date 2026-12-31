import AppKit
import Carbon

/// Only the current IMK composition is passed in. No surrounding text, client
/// identity or typed content is queried, recorded or shared with the host.
enum TypoHighlight {
    struct Rule {
        let found: String
        let fix: String
        let offset: Int
    }

    // Each literal consists of four BMP characters with one differing unit.
    // A four-unit rolling key avoids creating a substring at every keystroke.
    static let rules: [UInt64: Rule] = {
        var table = [UInt64: Rule]()
        func add(_ fix: String, _ spellings: String...) {
            let target = Array(fix.utf16)
            for found in spellings {
                let source = Array(found.utf16)
                precondition(source.count == 4 && target.count == 4)
                let differences = source.indices.filter { source[$0] != target[$0] }
                precondition(differences.count == 1)
                let key = source.reduce(UInt64(0)) { ($0 << 16) | UInt64($1) }
                precondition(table[key] == nil)
                table[key] = Rule(found: found, fix: fix, offset: differences[0])
            }
        }

        add("迫不及待", "迫不急待", "迫不即待")
        add("按部就班", "按步就班")
        add("再接再厲", "再接再勵", "再接再歷")
        add("再接再厉", "再接再励", "再接再历")
        add("不知所措", "不知所錯", "不知所错")
        add("手足無措", "手足無錯")
        add("手足无措", "手足无错")
        add("措手不及", "錯手不及", "错手不及", "措手不急")
        add("川流不息", "穿流不息")
        add("走投無路", "走頭無路")
        add("走投无路", "走头无路")
        add("一鼓作氣", "一股作氣")
        add("一鼓作气", "一股作气")
        add("一如既往", "一如繼往", "一如继往")
        add("全力以赴", "全力以付", "全力以負", "全力以负")
        add("恍然大悟", "恍然大誤", "恍然大误")
        add("墨守成規", "默守成規")
        add("墨守成规", "默守成规")
        add("談笑風生", "談笑風聲")
        add("谈笑风生", "谈笑风声")
        add("應接不暇", "應接不瑕", "應接不霞")
        add("应接不暇", "应接不瑕", "应接不霞")
        add("無可奈何", "無可耐何")
        add("无可奈何", "无可耐何")
        add("無微不至", "無微不致")
        add("无微不至", "无微不致")
        add("無能為力", "無能為利")
        add("无能为力", "无能为利")
        add("異口同聲", "異口同生")
        add("异口同声", "异口同生")
        add("與日俱增", "與日具增")
        add("与日俱增", "与日具增")
        add("輕而易舉", "輕而異舉")
        add("轻而易举", "轻而异举")
        add("勢在必行", "勢再必行")
        add("势在必行", "势再必行")
        add("不翼而飛", "不易而飛")
        add("不翼而飞", "不易而飞")
        add("半途而廢", "半途而費")
        add("半途而废", "半途而费")
        add("天經地義", "天經地意")
        add("天经地义", "天经地意")
        add("名副其實", "名付其實")
        add("名副其实", "名付其实")
        add("不可思議", "不可思義")
        add("不可思议", "不可思义")
        add("舉一反三", "舉一返三")
        add("举一反三", "举一返三")
        add("迫在眉睫", "迫在眉捷")
        add("迎刃而解", "迎韌而解", "迎韧而解")
        add("半信半疑", "半信半移")
        add("理所當然", "理所當燃")
        add("理所当然", "理所当燃")
        add("不言而喻", "不言而諭", "不言而谕")
        add("美中不足", "美中不卒")
        add("根深蒂固", "根深地固")
        add("忘記密碼", "忘季密碼", "忘記密馬")
        add("忘记密码", "忘季密码", "忘记密马")
        add("輸入密碼", "輸入密馬")
        add("输入密码", "输入密马")
        add("登入帳號", "燈入帳號")
        add("登录账号", "登陆账号")
        add("驗證信箱", "驗正信箱")
        add("验证信箱", "验正信箱")
        add("網路連線", "網路連現")
        add("网路连线", "网路连现")
        add("系統更新", "系統更心")
        add("系统更新", "系统更心")
        add("刪除檔案", "刪除檔岸")
        add("删除档案", "删除档岸")
        add("使用說明", "使用說名")
        add("使用说明", "使用说名")
        add("售後服務", "售後服物")
        add("售后服务", "售后服物")
        add("購物清單", "購物清丹")
        add("购物清单", "购物清丹")
        add("付款方式", "付款方試", "付款方试")
        add("商品價格", "商品價隔")
        add("商品价格", "商品价隔")
        add("寄送地址", "寄送地紙", "寄送地纸")
        add("退貨流程", "退貨流成")
        add("退货流程", "退货流成")
        add("公共汽車", "公共氣車")
        add("公共汽车", "公共气车")
        add("禁止停車", "禁止亭車")
        add("禁止停车", "禁止亭车")
        add("行車安全", "行車安泉")
        add("行车安全", "行车安泉")
        add("天氣預報", "天氣預抱")
        add("天气预报", "天气预抱")
        add("視力檢查", "視力減查")
        add("视力检查", "视力减查")
        add("醫療費用", "醫療廢用")
        add("医疗费用", "医疗废用")
        add("緊急救援", "緊急救原")
        add("紧急救援", "紧急救原")
        add("工作經歷", "工作經厲")
        add("工作经历", "工作经厉")
        return table
    }()

    // Keep all existing IMK clauses, styling and selection. The state and its
    // eventual commit string are never changed, even if the client drops color.
    static func presentation(
        for original: NSAttributedString, cursorIndex: UInt, tooltip: String,
        defaults: UserDefaults = .standard,
        secureInput: () -> Bool = { IsSecureEventInputEnabled() }
    ) -> (marked: NSAttributedString, tooltip: String) {
        guard original.length >= 4, !secureInput(),
              defaults.object(forKey: "HighlightTypos") as? Bool ?? true
        else { return (original, tooltip) }

        var marked: NSMutableAttributedString?
        var suggestion = tooltip
        var key: UInt64 = 0
        for (index, unit) in original.string.utf16.enumerated() {
            key = (key << 16) | UInt64(unit)
            guard let rule = rules[key] else { continue }
            let start = index - 3
            if marked == nil { marked = NSMutableAttributedString(attributedString: original) }
            marked?.addAttributes([
                .underlineStyle: NSUnderlineStyle.thick.rawValue,
                .underlineColor: NSColor(srgbRed: 0.94, green: 0.23, blue: 0.14, alpha: 1),
                .backgroundColor: NSColor(srgbRed: 1, green: 0.55, blue: 0.1, alpha: 0.25)
            ], range: NSRange(location: start + rule.offset, length: 1))

            // Always offer the native hint near the active phrase, including
            // in clients that ignore marked-text styling. Existing IMK hints
            // win. Leave other matches highlighted without a persistent popup.
            if suggestion.isEmpty && (UInt(start)...UInt(index + 1)).contains(cursorIndex) {
                suggestion = "建議「\(rule.fix)」"
            }
            key = 0
        }
        return (marked ?? original, suggestion)
    }
}
