import Foundation

// Exercise the same model call as the IME with two synthetic candidates.
// No editor, user dictionary, keyboard event or input method registration.
@main
enum Demo {
    static func main() async {
        let candidates = ["電梯的開們按健壞了", "電梯的開門按健壞了"]
        guard LocalAdvisor.available,
              let request = LocalAdvisor.Request(context: "大樓管理員說", current: candidates[0],
                                                 candidates: candidates, highlight: true, simplified: false)
        else {
            print("裝置端模型或測試請求不可用")
            return
        }
        print(request.prompt)
        guard let decision = await LocalAdvisor.advise(request) else {
            print("沒有有效回覆，保留 A")
            return
        }
        print("選詞", decision.selection)
        if let change = decision.correction?.applying(to: decision.selection) {
            print("若接受校對", change)
        } else {
            print("沒有校對建議")
        }
    }
}
