# 用小古注音的程式碼做動畫

[30 秒完整影片](../../docs/demo/guBopomofo.mp4) 由三段無聲動畫組成。前兩段也有循環 GIF，分別放在 GitHub 和官網。

| 影片時間 | 畫面 | 來源 |
| --- | --- | --- |
| 0–11 秒 | 日文「くに」、簡體「国」、繁體「國」、英文 country | [Render.swift](Render.swift) 用 App 的 `KeyArt` 和 `CaretArt` 畫出浮窗與游標提示。編輯器和按鍵是示意動畫，沒有擷取桌面。 |
| 11–26 秒 | 從「一般」到「進階」的六頁設定 | [Capture/main.swift](Capture/main.swift) 以測試資料和兩倍解析度在螢幕外渲染 SwiftUI 設定頁。[SettingsScene.swift](SettingsScene.swift) 畫出導覽字幕與指標。 |
| 26–30 秒 | Jerming 用 Codex 開發小古注音的故事 | [End.swift](End.swift) 展示專案連結與小麥注音致謝。 |

## 重新製作

在 Apple Silicon Mac、macOS 27 以上的圖形桌面中使用 Xcode 27 和包含 libx264 的 FFmpeg。從專案根目錄執行以下指令。預設輸出位置是 `docs/demo`。要試做自己的版本，可以指定另一個輸出資料夾。

```sh
bash Artwork/Demo/render.sh .build/demo
```

只想重拍設定頁時，可執行以下指令。

```sh
bash Artwork/Demo/capture.sh "$PWD/.build/settings"
```

擷取程式使用模擬的輸入來源、獨立的偏好設定與暫存家目錄。程式在建置用副本中把詞庫路徑縮寫成 `~/Library/…`。輸出影像前請檢查畫面上的路徑與示範文字。

## 想和 AI 一起試改？

可以從這個需求開始。

> 把英文 country 換成 Taiwan。請保留游標徽章，調整逐字輸入的時間，確保最後一個字不會被裁掉。在 .build/demo 產生預覽，先別覆蓋網站上的檔案。

動畫不需呼叫 AI 服務。改字時請一起確認組字與送出結果。小古預設用標準注音鍵盤按 `e j i 6`，依序顯示「ㄍ」「ㄍㄨ」「ㄍㄨㄛ」「國」，在簡體模式按 Return 後才送出「国」。
