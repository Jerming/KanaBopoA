# あㄅA 輸入切換

1.4 內建「あㄅA 注音」，採用小麥注音 3.1.1 核心。一份安裝檔即可使用注音、切換繁簡，並在文字游標旁或浮窗查看目前的輸入法。

<p align="center">
  <img src="Artwork/badge.png" width="104" alt="あㄅA 輸入切換浮窗，左側顯示輸入來源，右側顯示小麥注音的繁簡狀態">
</p>

**KanaBopoA** shows the current input source beside the text cursor or in a floating badge on Apple Silicon Macs running macOS 27 or later. Switch with a click or an Fn shortcut. The bundled input method uses the McBopomofo 3.1.1 engine for Traditional and Simplified Chinese output.

[使用說明](https://jerming.github.io/KanaBopoA/) · [隱私政策](https://jerming.github.io/KanaBopoA/privacy.html) · [問題與建議](https://github.com/Jerming/KanaBopoA/issues)

## 安裝與更新

1. 在執行 macOS 27 以上版本的 Apple Silicon（arm64）Mac 上，下載 [KanaBopoA-1.4-Notarized.dmg](https://github.com/Jerming/KanaBopoA/releases/download/v1.4/KanaBopoA-1.4-Notarized.dmg)。
2. 打開 DMG，把「あㄅA 輸入切換」拖到「應用程式」資料夾。退出磁碟映像檔，從「應用程式」啟動。
3. 在「設定 → 注音與繁簡」按 **「啟用內建注音」**。如果只想使用浮窗和快捷鍵，可以略過。英文、日文請用 macOS「系統設定 → 鍵盤」加入。

Intel Mac 或 macOS 26 及更早版本請保留 [1.3.1](https://github.com/Jerming/KanaBopoA/releases/tag/v1.3.1)。舊版檢查更新時仍可能列出不相容的新版。

**手動檢查更新**時，點選單列的「あ ㄅ A」圖示，或用滑鼠右鍵點浮窗，選「檢查更新…」。主程式這時才會向 GitHub 查詢正式版。確認更新後，App 會下載 DMG、核對檔案大小和 SHA-256，並驗證簽章與 Apple 公證。驗證通過後會自動取代原本的 App 並重新啟動。若公證版 DMG 還沒上傳，請稍後再檢查。

已安裝的內建注音會隨主程式更新。若舊引擎仍在執行，下次登入時會載入新版。原版小麥仍可依原來的方式更新。

## 啟用內建注音

- 主程式會把輸入法元件裝到 `~/Library/Input Methods/KanaBopoAIME.app`，並嘗試啟用一般注音。若系統未加入，請到「系統設定 → 鍵盤 → 輸入方式」加入「あㄅA 注音」，再確認「注音與繁簡」的「繁簡切換」已開啟。
- 若有安裝原版小麥，首次安裝內建注音時會複製常用設定和預設位置（`~/Library/Application Support/McBopomofo/`）的個人詞庫，包括排除詞和替換詞。保留原檔，不覆蓋內建注音已有的資料。自訂詞庫位置與新增詞彙時執行的腳本不會匯入。
- 內建注音的預設個人詞庫在 `~/Library/Application Support/KanaBopoA/Engine/`。兩邊的設定和詞庫各自保存，之後不會自動同步。可在「注音與繁簡 → 進階設定…」調整鍵盤排列、候選字與詞庫。
- 兩者都啟用時，浮窗循環只保留一個注音項目，Fn + 3、Fn + 4 和浮窗繁簡鍵優先切到內建注音。仍可在輸入來源選單選回原版小麥。

## 在文字游標旁顯示輸入法

在選單或「設定 → 顯示方式」中，**「文字游標提示」和「右上角浮窗」可以分別開關**。關掉浮窗後，選單列仍會保留圖示，方便你重新開啟。

開啟「文字游標提示」後，點「開啟系統設定…」，在「隱私權與安全性 → 輔助使用」允許「あㄅA 輸入切換」。回到支援定位的文字欄位，提示會常駐在游標旁，隨輸入法顯示 **A**、**あ** 或小麥注音的 **繁／简**。偵測到密碼欄位或安全輸入時會隱藏提示。

若 App 未提供精確位置，提示會根據目前這段文字的外框、字元數和游標偏移量估算位置，或靠近小型輸入框邊緣。

如果 App 連文字框的位置都沒有提供，提示會停在最近點擊 I 字形指標的位置，或切換輸入法時系統短暫顯示標記的位置。這時提示不會逐字移動。捲動或切到其他 App 後會清除這個位置。

如果只有部分 App 不顯示提示，可在「輔助使用」打開本程式的詳細資訊，確認 macOS 是否只允許存取指定的 App。浮窗和快捷鍵不需要「輔助使用」權限。

## 使用右上角浮窗

浮窗左側會顯示目前的來源，例如英文 **A**、日文 **あ** 或小麥注音 **ㄅ**。

- **左鍵點左側**會依序切換輸入來源。想直接從選單挑選，可到「設定 → 切換與啟動」關閉「點左側循環切換」。
- **左鍵點右側**會切到注音並切換繁簡。若功能尚未啟用，點一下可開啟設定。
- **拖曳中間的六個小點**可移動浮窗。用滑鼠右鍵點浮窗即可鎖定位置、移回右上角或開啟設定。

## 用快捷鍵直接選擇

按住 **Fn／地球鍵**，再按鍵盤上排的數字。單按 Fn 仍由 macOS 處理。

| 快捷鍵 | 切換到 |
| --- | --- |
| Fn + 1 | 英文 |
| Fn + 2 | 日文 |
| Fn + 3 | 注音，繁體輸出 |
| Fn + 4 | 注音，簡體輸出 |

快捷鍵只會在對應來源可用時啟用。到「設定 → 切換與啟動」可查看哪些組合可用、關閉 Fn 數字快捷鍵，或自訂循環切換鍵。若按鍵無反應，請確認其他 App 是否已占用同一組合。

首次使用且沒有匯入過設定時，內建注音預設輸出繁體。按 Fn + 4 後，選字仍顯示「國」，送出時才轉成「国」。可在進階設定改變轉換時機。若只啟用原版小麥且浮窗一直顯示「⋯」，請先在原版小麥選單手動切換一次繁簡。

## 從原始碼建置

需使用 Apple Silicon Mac、macOS 27 以上版本及含 macOS 27 SDK 的 Xcode。下載或複製此儲存庫後，在專案根目錄執行以下指令。

```sh
./build.sh
open ".build/Build/Products/Release/あㄅA 輸入切換.app"
```

`build.sh` 會取得並核對固定版本的上游程式碼、套用修補、建置輸入法和主程式。首次建置需要網路。開發用的臨時簽章與正式發行簽章不同。單獨建置主程式的 Xcode 專案不會包含輸入法。詳見[引擎建置與測試](Engine/README.md)。

### 測試

| 指令 | 測試範圍 |
| --- | --- |
| `./test.sh` | 輸入來源切換、快捷鍵組合、繁簡切換、跨程序偏好同步，以及離線模擬更新檢查與下載驗證 |
| `./ui-test.sh` | 原生與 WebKit 輸入框、游標定位、密碼欄位、浮窗點擊、尺寸及設定頁面。需要登入圖形桌面，預覽圖會存到 `.build/UITests/` |

兩組測試都使用模擬輸入來源和暫存設定，不會改動你的小麥注音偏好。實體鍵盤上的 Fn 組合和實際文字輸出需另行確認。

## 隱私與問題回報

內建注音在本機處理按鍵、組字和選字。游標提示只使用定位所需資訊，不截圖或讀取文字內容。主動查詢網路字典時，選取的詞會送到該網站。選用的新增詞彙腳本可存取新詞，請只使用可信任的腳本。詳見[隱私政策](docs/privacy.html)。

歡迎先搜尋 [GitHub Issues](https://github.com/Jerming/KanaBopoA/issues)，或[回報問題、提出功能建議](https://github.com/Jerming/KanaBopoA/issues/new/choose)。**所有回報都會公開**，請用虛構範例描述操作，避免貼出個人資料、私人文字或其他敏感內容。

## 授權

主程式採用 [MIT 授權](./LICENSE)。內建注音衍生自 [小麥注音 3.1.1](https://github.com/openvanilla/McBopomofo/tree/3.1.1)，保留[上游 MIT 授權](Engine/Notices/McBopomofo.txt)及[第三方授權與致謝](Engine/Notices/)。
