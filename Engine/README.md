# あㄅA 注音

這個 InputMethodKit 元件沿用[小麥注音 3.1.1](https://github.com/openvanilla/McBopomofo/tree/f5ba010ce8795d283ee336ca7d16380f200bd2ec)的注音引擎、選字與詞庫。主程式負責安裝和更新，元件沒有獨立的更新檢查。

## 建置

在 Apple Silicon、macOS 27、Xcode 27 環境下，從專案根目錄執行下列命令。建議使用暫存目錄，避免雲端同步服務修改簽章相關的檔案屬性。

```sh
out=$(mktemp -d /private/tmp/KanaBopoA-IME.XXXXXXXX)
./Engine/build.sh "$out"
```

腳本用 SHA-256 核對固定提交的原始碼壓縮檔，套用 `KanaBopoA.patch`，再依 `Package.resolved` 取得 Swift 套件。若已下載同一份 GitHub codeload 壓縮檔，可把檔案路徑當作第二個參數傳入。Xcode 仍需取得尚未快取的套件。

產物是本機 ad hoc 簽署的 Release archive。建置會驗證簽章、架構、輸入模式、詞庫和授權文件，不會啟動或註冊輸入法。公開發行另需 Developer ID 簽署和公證。

## 測試

以下腳本會用建置時的 OpenCC 元件和封裝好的字典測試繁簡雙向轉換，並以同一份注音詞庫執行上游的 C++ 測試。需要 CMake，若未安裝 GoogleTest，CMake 會下載 v1.17.0。

```sh
./Engine/test.sh "$out"
```

## 與主程式的介面

- 元件套件與偏好設定識別碼為 `local.jerming.inputmethod.KanaBopoA`。一般注音的輸入模式加上 `.Bopomofo`，傳統注音加上 `.PlainBopomofo`。預設只啟用一般注音。
- IMK 連線名稱為 `KanaBopoA_1_Connection`。預設個人詞庫位於 `~/Library/Application Support/KanaBopoA/Engine/`，格式沿用小麥注音。既有資料的匯入由主程式處理。
- `ChineseConversionEnabled` 設為真時輸出簡體，未設定時輸出繁體。引擎啟動時不回寫此鍵。`ChineseConversionStyle` 預設為 0，候選字保留繁體，送出時轉換。設為 1 會連同候選字一起轉換。
- 變更繁簡後，寫入方同步偏好設定並發送 `com.jerming.KanaBopoA.engine.conversionChanged`。接收方只重新讀取，不再發送。開啟設定時，主程式對已啟動的引擎發送 `com.jerming.KanaBopoA.engine.preferences`，冷啟動則傳入 `--preferences`。兩種分散式通知都不包含文字或詞庫內容。

## 授權與致謝

[Notices](Notices) 保留小麥注音的 MIT 授權、上游致謝與第三方授權，隨元件一同放入 `Contents/Resources/Notices/`。其中包括 SQLite.swift、SwiftyOpenCC、OpenCC、libmarisa、darts-clone 及上游致謝所列的注音 IVS 字型讀音資料。
