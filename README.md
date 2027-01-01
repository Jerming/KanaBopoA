# 小古注音 guBopomofo

**「這家早餐店只收現今」——打到這裡，Mac 能看出你要的是「現金」嗎？**

小古是以[小麥注音](https://github.com/openvanilla/McBopomofo)為基礎的開源 Mac 輸入法。你照常打注音，**本機 AI 看前文選同音詞，也能提醒錯別字**。選詞和校對都在 Mac 上完成。

**[下載 5.0.8 DMG](https://github.com/Jerming/guBopomofo/releases/download/v5.0.8/guBopomofo-5.0.8-Notarized.dmg)** · [AI 選詞](https://jerming.github.io/guBopomofo/demo/guBopomofo-5.0.3-demo.mp4) · [Caps Lock 綠點](https://jerming.github.io/guBopomofo/demo/guBopomofo-5.0.3-caps.mp4) · [使用手冊](Guide.md) · [回報問題](https://github.com/Jerming/guBopomofo/issues)

<a href="https://jerming.github.io/guBopomofo/demo/guBopomofo-5.0.3-demo.mp4">
  <picture>
    <source media="(prefers-reduced-motion: reduce)" srcset="docs/demo/guBopomofo-5.0.3-demo.png">
    <img width="100%" src="docs/demo/guBopomofo-5.0.3-demo.gif" alt="小古注音 5.0.3。前文為大樓管理員說，模型從兩個候選選出開門，再建議把按健改成按鍵。Tab 採用，Esc 可分兩步退回原文。">
  </picture>
</a>

上圖重現一次[本機模型測試](Benchmarks/5.0.3/)。在兩個測試候選中，AI 選了「開**門**」，同時建議把「按**健**」改成「按**鍵**」。

- <kbd>Tab</kbd> 採用校對建議並送出。
- <kbd>Esc</kbd> 略過建議。再按一次可還原 AI 選詞。
- <kbd>Return</kbd> 直接送出眼前的組字。小古不會回頭改你已經打好的字。

## 一次推論，選詞和校對一起回來

[![小麥詞庫先組字。小古停頓後把前文和候選一起交給本機 AI，回覆交回組字控制器，只有控制器能送字。](docs/demo/guBopomofo-flow.svg)](https://jerming.github.io/guBopomofo/topology.html)

前文只取小古剛送出的中文，最多 64 字，30 秒後不再使用。每次組字停頓後最多問模型一次。你繼續打字，舊回覆就失效。沒有模型時，詞庫和 116 條固定錯字提示仍可使用。

**同一組 40 句，選詞符合參考答案的句數從 23 增至 30。** 兩項工作完成時間的中位數從 1.44 秒降到 0.97 秒，但選詞要多等約半秒。獨立校對測試中兩版都只改對 6 / 24 句，誤報也增加了。

[逐句成績單](https://jerming.github.io/guBopomofo/scorecard.html) · [互動追蹤一筆輸入](https://jerming.github.io/guBopomofo/topology.html) · [完整架構與時序圖](Architecture.md)

## 看「國」，打出「国」

按 <kbd>Fn</kbd> + <kbd>4</kbd>，照常打 ㄍㄨㄛˊ。選字時仍看到「國」，送出時才轉成「国」。按 <kbd>Fn</kbd> + <kbd>3</kbd> 就回到繁體。

<a href="https://jerming.github.io/guBopomofo/demo/guBopomofo.mp4">
  <picture>
    <source media="(prefers-reduced-motion: reduce)" srcset="docs/demo/typing.png">
    <img width="100%" src="docs/demo/typing.gif" alt="按 Fn＋4 從日文切到注音，選國送出国。Fn＋3 切回繁體，再切英文。點開 30 秒影片。">
  </picture>
</a>

| Fn + 1 | Fn + 2 | Fn + 3 | Fn + 4 |
| --- | --- | --- | --- |
| A　英文 | あ　日文 | ㄅ　繁體 | ㄅ　簡體 |

英文、日文沿用 macOS 的輸入法。右上角浮窗和游標提示可以分開開關。

**5.0.7　修正連續切換輸入法時游標圖示偶爾上下跳動的問題。** 在同一個文字框裡，圖示會留在編輯器上次確認的位置。編輯器一回報新位置，圖示就會跟上。

**5.0.6　切換輸入法，保留繁簡設定。** 點游標旁的字樣，會依浮窗的輸入來源順序切換。以英、日、注音為例，簡體時是 A → あ → 简 → A，繁體時是 A → あ → 繁 → A。要改用繁體或簡體，按 Fn + 3 或 Fn + 4，也可以點浮窗右側的繁簡鍵。

## 綠點亮起，暫時打英文

在小古一般注音打「打個」，按一下 <kbd>Caps Lock</kbd>，**右上角浮窗和游標旁會同時亮綠點**。輸入 `hello`，再按一下，兩處綠點熄滅，就能接著打「吧」。全程留在小古，原本的繁簡設定也不變。

點浮窗或游標提示左上角的綠點就能關閉 Caps Lock。綠點消失後，再點同一處就能開啟。

<a href="https://jerming.github.io/guBopomofo/demo/guBopomofo-5.0.3-caps.mp4">
  <picture>
    <source media="(prefers-reduced-motion: reduce)" srcset="docs/demo/guBopomofo-5.0.3-caps.png">
    <img width="100%" src="docs/demo/guBopomofo-5.0.3-caps.gif" alt="12 秒操作示意。Caps Lock 開啟後兩處綠點同步亮起，直接輸入小寫 hello。關閉後兩點消失，接著用注音輸入吧。">
  </picture>
</a>

## 設定自己喜歡的打字方式

打開「小古注音設定… → 注音與選字」，可以分別調整「本機 AI 選詞與校對」和「標出疑似錯字」。

<a href="https://jerming.github.io/guBopomofo/demo/guBopomofo-5.0.3-settings.mp4">
  <picture>
    <source media="(prefers-reduced-motion: reduce)" srcset="docs/demo/guBopomofo-5.0.3-settings.png">
    <img width="100%" src="docs/demo/guBopomofo-5.0.3-settings.gif" alt="5.0.3 設定導覽。依序開啟注音與選字、快捷鍵、浮窗與游標。點開 15 秒高畫質影片。">
  </picture>
</a>

[設定導覽 MP4](https://jerming.github.io/guBopomofo/demo/guBopomofo-5.0.3-settings.mp4) · [繁簡切換 MP4](https://jerming.github.io/guBopomofo/demo/guBopomofo.mp4) · [5.0.2 選詞與校對示範](https://jerming.github.io/guBopomofo/demo/guBopomofo-5.0.2-demo.mp4)

## 安裝

需要 **Apple Silicon 和 macOS 27 以上版本**。AI 功能另需 Mac 上的 Apple Intelligence 裝置端模型可用。

**[5.0.8（53）發行說明](https://github.com/Jerming/guBopomofo/releases/tag/v5.0.8)**　[下載 DMG](https://github.com/Jerming/guBopomofo/releases/download/v5.0.8/guBopomofo-5.0.8-Notarized.dmg)，把「あㄅA 輸入切換.app」拖進「應用程式」並打開。macOS 首次詢問時允許「小古注音」。原有小麥注音或唯音（vChewing）可以保留。[升級與常見問題](Guide.md)

**只有某個 App 找不到小古注音？** 請按「設定 → 一般 → 修復輸入法選單」。若該 App 仍顯示舊清單，請結束該 App 再重新開啟。從 5.0.8 起，在 macOS 27 安裝啟用、升級已啟用的元件或[修復選單](Guide.md#小古如何修復選單)時，小古會比對鍵盤索引。若主索引已有小古，個別 App 的索引較舊又缺少小古，程式只會移除那份過期索引，讓 macOS 重建。

**從原始碼建置**　安裝含 macOS 27 SDK 的 Xcode，執行以下指令。首次建置會下載並驗證小麥原始碼和相依套件。

```sh
git clone https://github.com/Jerming/guBopomofo.git
cd guBopomofo
./build.sh
open ".build/Build/Products/Release/あㄅA 輸入切換.app"
```

[建置與測試](Engine/README.md) · [上游整合規則](AGENTS.md) · [隱私政策](https://jerming.github.io/guBopomofo/privacy.html)

## 謝謝小麥注音

謝謝 [OpenVanilla 小麥注音](https://github.com/openvanilla/McBopomofo)團隊和社群多年來為台灣中文輸入維護引擎與詞庫。小古延續小麥 3.1.1 的成果，用 **OpenAI Codex** 協助開發和測試，打字時則用 **Apple Foundation Models** 在 Mac 上推論。

小古新增的程式碼同樣採 [MIT 授權](LICENSE)，並保留[小麥注音的授權聲明](Engine/Notices/McBopomofo.txt)與[第三方授權](Engine/Notices/)。

**guBopomofo** is an open-source Zhuyin (Bopomofo) IME for Apple Silicon Macs. It ranks Chinese candidates and suggests a correction in one on-device request. Choose Traditional characters and type Simplified Chinese directly, with a mode indicator beside the caret.

Sponsored by [CANDY HOUSE](https://jp.candyhouse.co)
