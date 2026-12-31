# 小古注音

這個 InputMethodKit 元件沿用[小麥注音 3.1.1](https://github.com/openvanilla/McBopomofo/tree/f5ba010ce8795d283ee336ca7d16380f200bd2ec)的注音引擎、選字與詞庫。主程式負責安裝和更新，元件沒有獨立的更新檢查。

4.1.0（26）起，組字時預設提示疑似錯字，送出時不代改。主程式另提供選用的本機誤打辨識。移除多語拼音轉換、舊假名詞條、備用設定視窗與內建 Git 同步腳本。保留日文輸入法切換、日期與字音查詢，Big5 快捷鍵預設關閉。

4.0.1（24）起，主程式找到新版時，原生輸入法選單會顯示下載箭頭和版本號。版本號必須由兩或三段十進位整數組成，且高於目前的引擎版本。沒有新版時，若主程式已檢查的版本字串與引擎版本完全一致，選單會顯示「當下最新」，其餘情況顯示「檢查更新…」。這三種狀態都可以點選。檢查和下載皆由主程式處理。

4.0.0（23）將浮窗、切換與注音偏好整合到同一個「小古注音設定…」視窗。從輸入法選單或浮窗右鍵選單都能開啟。目前主程式無法啟動時，引擎會顯示修復提示。

1.4.8（21）讓原生輸入法選單和浮窗選單開啟同一個「關於小古注音」視窗。原生選單在主程式未執行時也能開啟這個視窗。

1.4.6（19）將繁簡游標提示的 Caps Lock 綠點放大到直徑 13 pt。圓心距原圖左側 4.5 pt、上緣 1.5 pt。面板固定在左側保留 2 pt、上緣保留 5 pt，讓綠點跨出外框，開關時原有 34 × 30 pt 圖面保持原位。元件顯示提示時會讀取當下的 Caps Lock 狀態，再沿用既有的 150 毫秒計時器更新。游標靜止或暫停位置查詢時仍會更新，無需額外的鍵盤監聽或權限。

## 建置

在 Apple Silicon、macOS 27、Xcode 27 環境下，從專案根目錄執行下列命令。建議使用暫存目錄，避免雲端同步服務修改簽章相關的檔案屬性。

```sh
out=$(mktemp -d /private/tmp/KanaBopoA-IME.XXXXXXXX)
./Engine/build.sh "$out"
```

腳本依 [upstream.lock.json](upstream.lock.json) 核對固定提交與原始碼壓縮檔，依序精確套用 `KanaBopoA.patch`、`Trim.patch`、`TypoHighlight.patch`。通過整棵檔案樹摘要、行為檢查與誤打辨識、錯字提示測試後，才依 `Package.resolved` 取得 Swift 套件。升級小麥請先讀 [AGENTS.md](../AGENTS.md)。若已下載同一份 GitHub codeload 壓縮檔，可把檔案路徑當作第二個參數傳入。Xcode 仍需取得尚未快取的套件。

產物是本機 ad hoc 簽署的 Release archive。建置會驗證簽章、架構、輸入模式、詞庫和授權文件，不會啟動或註冊輸入法。公開發行另需 Developer ID 簽署和公證。

## 測試

以下腳本會驗證選單指令與詞庫檔案的檢查，用封裝的 OpenCC 字典測試繁簡雙向轉換，並以封裝的注音詞庫執行上游 C++ 測試。另用封裝時編譯的物件檔測試實際組字、送出、繁簡轉換和錯字標示。需要 CMake，若未安裝 GoogleTest，CMake 會下載 v1.17.0。

```sh
./Engine/test.sh "$out"
```

## 與主程式的介面

- 元件套件與偏好設定識別碼為 `local.jerming.inputmethod.KanaBopoA`。一般注音的輸入模式加上 `.Bopomofo`，傳統注音加上 `.PlainBopomofo`。預設只啟用一般注音。
- IMK 連線名稱為 `KanaBopoA_1_Connection`。預設個人詞庫位於 `~/Library/Application Support/KanaBopoA/Engine/`，格式沿用小麥注音。既有資料的匯入由主程式處理。
- `ChineseConversionEnabled` 設為真時輸出簡體，未設定時輸出繁體。引擎啟動時不回寫此鍵。`ChineseConversionStyle` 預設為 0，候選字保留繁體，送出時轉換。設為 1 會連同候選字一起轉換。
- 變更繁簡後，寫入方同步偏好設定並發送 `com.jerming.KanaBopoA.engine.conversionChanged`。接收方只重新讀取，不再發送。
- 引擎的原生輸入法選單、應用程式選單與舊版入口（`com.jerming.KanaBopoA.engine.preferences` 或 `--preferences`）共用相同流程。主程式執行中時，引擎以 `local.jerming.TypeSwitchMini.present` 要求顯示設定。否則引擎在 `/Applications` 和 `~/Applications` 尋找 `あㄅA 輸入切換.app` 或 `小古注音.app`，核對 Developer ID、團隊與套件識別碼後以 `--settings` 啟動主程式。

1.4.1 起，主程式可將下列單一指令放在分散式通知 `com.jerming.KanaBopoA.engine.action` 的 `object` 欄位，冷啟動則傳入 `--action` 與指令名稱。不接受檔案路徑、網址、指令碼、額外參數或自訂 `userInfo`。

| 指令 | 用途 |
| --- | --- |
| `userPhrases` | 開啟一般注音的使用者詞庫 |
| `excludedPhrases` | 開啟一般注音的排除詞庫 |
| `reloadPhrases` | 重新載入注音詞庫、排除詞和替換表 |
| `syncSettings` | 同步偏好設定，包括半形標點 `HalfWidthPunctuationEnable` 和聯想詞 `AssociatedPhrasesEnabled`，兩者預設均關閉 |
| `preferencesChanged` | 重讀注音偏好並刷新游標提示。詞庫位置變更時重新載入與監看資料夾，組字或選字完成後才套用鍵盤配置與轉換模式 |
| `systemReport` | 由引擎沿用既有功能建立並開啟本機系統資訊報告，不會傳送報告 |
| `about` | 顯示「關於小古注音」視窗 |

詞庫位置由引擎既有偏好設定決定。選單僅開啟一般文字檔，拒絕別名和連結。通知不包含輸入文字或詞庫內容。

1.4.2 起，主程式執行時，原生注音選單也會顯示浮窗、游標提示與更新項目。勾選狀態從主程式的偏好設定讀取。只有使用者選取選單項目時，才以 `com.jerming.KanaBopoA.switcher.action` 通知主程式執行對應動作。

| 選單項目 | 指令 | 主程式偏好設定 | 預設 |
| --- | --- | --- | --- |
| 右上角浮窗 | `hud` | `showHUD` | 開 |
| 文字游標提示 | `caret` | `smartCaret` | 開 |
| 鎖定浮窗位置 | `lock` | `locked` | 關 |
| 移回右上角 | `reset` | — | — |
| 檢查更新…／當下最新／⬇️ 更新至指定版本… | `update` | `availableUpdateVersion`、`checkedCurrentVersion` | 無 |

注音元件直接沿用按鍵、候選視窗和工具提示原本取得的插入點矩形，按鍵處理期間不增加同步查詢。只有最後啟用的輸入工作階段能顯示提示。

啟用與閒置時，元件在主執行緒的下一輪事件處理中向 InputMethodKit 取得當前用戶端。未組字時查詢索引 0，組字時先使用標記文字的游標索引，失敗再查索引 0。首次無有效位置時交回主程式，約 200 毫秒和 550 毫秒後各重試一次。若一次同步查詢耗時達 50 毫秒，元件在該次啟用期間停止額外查詢，仍可使用按鍵回傳的位置。安全輸入期間隱藏提示。

元件僅以 `com.jerming.KanaBopoA.engine.caret` 回報 `visible` 或 `unavailable`。狀態改變時送一次，持續顯示時約每 900 毫秒送一次 `visible`。這些通知沒有座標、程序識別碼、文字或 `userInfo`。

## 授權與致謝

[Notices](Notices) 保留小古注音和小麥注音的 MIT 授權、上游致謝與第三方授權，隨元件一同放入 `Contents/Resources/Notices/`。其中包括 SQLite.swift、SwiftyOpenCC、OpenCC、libmarisa、darts-clone 及上游致謝所列的注音 IVS 字型讀音資料。
