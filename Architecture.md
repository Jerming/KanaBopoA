# 小古注音的組字、推論與送字

**5.0.8（53）** · [互動追蹤](https://jerming.github.io/guBopomofo/topology.html) · [架構總圖](docs/demo/guBopomofo-topology.svg) · [組字時序](docs/demo/guBopomofo-sequence.svg) · [輸入法元件](Engine/README.md) · [建置與測試](AGENTS.md#驗證方式)

一次按鍵可能產生多次狀態轉移。每個控制器的 `InputState` 決定編輯器現在顯示什麼，`KeyHandler` 持有注音讀音及詞圖，`AdviceSession` 管理近期前文、推論任務及可撤回的建議。**每個組字版本在停頓後最多推論一次**。連續打字可以完全略過模型，同一句話停頓多次也可能產生不同版本的請求。

## 執行時的程序邊界

[![主程式、輸入法、詞庫、模型與編輯器的程序邊界](docs/demo/guBopomofo-topology.svg)](docs/demo/guBopomofo-topology.svg)

| 位置 | 持有的狀態與工作 | 對外介面 |
| --- | --- | --- |
| 主程式 `local.jerming.TypeSwitchMini` | 管理輸入法安裝、切換、浮窗、偏好與更新 | [從內含的 ZIP 安裝獨立元件](Sources/BundledInput.swift#L7-L16)到 `~/Library/Input Methods/KanaBopoAIME.app`，透過 [Text Input Sources](Sources/InputEngine.swift#L451-L498) 列舉與選取來源 |
| 輸入法 `local.jerming.inputmethod.KanaBopoA` | 每個 `McBopomofoInputMethodController` 有自己的 `currentClient`、`keyHandler`、`state`、`advice` | 接受 InputMethodKit（IMK）事件，呼叫詞圖與裝置端模型。[控制器生命週期](Engine/SmartInput.patch#L12-L57) |
| 編輯器的 `IMKTextInput` | 持有文件、插入點與目前的標記範圍 | `setMarkedText` 更新尚未送出的組字，`markedRange` 回傳範圍，`insertText` 送出文字 |
| Apple Foundation Models | 每個請求新建一個 `LanguageModelSession`，使用 `SystemLanguageModel.default` | [接收前文、編號候選與回覆格式](Engine/LocalAdvisor.swift#L15-L61)。沒有用戶端物件、游標座標或寫入編輯器的介面 |

### macOS 27 的鍵盤索引

系統已登記小古注音時，個別 App 仍可能沿用舊的輸入法清單。從 5.0.8 起，[主程式](Sources/App.swift)在安裝啟用、升級已啟用的元件或使用者按「修復輸入法選單」時核對索引。若系統已啟用一般注音，[`BundledInput.needsRepair`](Sources/BundledInput.swift) 卻連續兩次在原生編輯器的非空來源清單找不到該模式，主程式會再次驗證元件與狀態，再嘗試同樣的修復。每次執行最多自動修復一次。

[`KeyboardIndex.repairClients`](Sources/KeyboardIndex.swift) 比對目前使用者快取目錄及其第一層子目錄的 `com.apple.IntlDataCache.le.kbdx`。主索引須包含小古的安裝路徑、識別碼與一般注音模式。只有個別索引較舊，且不含小古的識別碼和路徑時，才移除該份索引，讓 macOS 重建。已載入舊索引的 App 可能需要使用者結束後再開啟。

「鍵盤」設定擴充功能的索引另行檢查。若擴充功能仍在使用過期索引，啟用流程會等使用者結束「系統設定」後再繼續。升級或修復已啟用的來源時，主程式會跳過這份使用中的索引。這兩種流程只重新登記元件，保留目前的輸入來源。索引檢查不會定期執行、結束其他 App 或啟用已停用的來源。

## 一次組字的時序

[![組字、停頓、單次推論、回覆驗證與送出](docs/demo/guBopomofo-sequence.svg)](docs/demo/guBopomofo-sequence.svg)

<details>
<summary>展開每個呼叫的分支</summary>

下圖只畫一般注音輸入時的呼叫。主程式不經手每次組字的字串。圖中的控制器、詞圖與 `LocalAdvisor` 都在輸入法程序內，最後一欄是系統提供的模型 API。

```mermaid
sequenceDiagram
    participant E as 編輯器／IMK
    participant C as 組字控制器
    participant K as KeyHandler／詞圖
    participant A as LocalAdvisor
    participant M as Foundation Models
    E->>C: handle(event, client)
    C->>C: 保存可能用到的建議，取消前一版
    C->>K: 普通鍵交給 handleInput
    K->>K: 完成音節後 insertReading，走訪詞圖
    K-->>C: stateCallback 回傳 Inputting
    C->>E: setMarkedText 原生組字與固定規則標示
    opt 符合條件且 160 ms 內沒有新狀態
        C->>E: markedRange()
        C->>K: compositionOptions()
        K-->>C: 完整組字候選
        C->>A: Request 前文與候選快照
        A->>M: respond 一次
        alt 在期限內取得回覆
            M-->>A: choice 及可選的校對欄位
            A-->>C: Decision 選詞與可選修正
            C->>C: 重驗版本、用戶端、文字及範圍
            opt 要更換候選且仍可套用
                C->>K: applyCompositionOption 後重建 Inputting
                C->>E: setMarkedText 新候選
            end
            opt 修正適用於當前選詞
                C->>E: 重查 markedRange，標出修正
            end
        else 取消、逾時或無效回覆
            A-->>C: 不套用結果
        end
    end
    E->>C: Return 或有有效修正時按 Tab
    C->>C: 決定送出內容，按設定轉換繁簡
    C->>E: insertText
```

</details>

圖中選詞、校對與送字分屬不同階段。**按鍵不用等回覆**。使用者可在任何一次等待時繼續打字或送出，舊任務隨即失效。

## 從按鍵到完整候選

1. [控制器入口](Engine/SmartInput.patch#L58-L89)先檢查用戶端。沒有事件時走 `commitComposition`。一般按鍵在 [`handleAdviceKey`](Engine/CompositionAdvice.swift#L12-L46) 檢查 Tab 和 Esc，未消耗的鍵會包成 `KeyHandlerInput`，傳給 [`keyHandler.handle(input:state:…)` 的上游呼叫點](https://github.com/openvanilla/McBopomofo/blob/f5ba010ce8795d283ee336ca7d16380f200bd2ec/Source/InputMethodController.swift#L260-L275)。
2. Objective-C++ 的 [`handleInput:state:stateCallback:errorCallback:`](https://github.com/openvanilla/McBopomofo/blob/f5ba010ce8795d283ee336ca7d16380f200bd2ec/Source/KeyHandler.mm#L328-L345) 處理注音緩衝。完成一個有效音節後，[插入讀音並執行 `_walk`](https://github.com/openvanilla/McBopomofo/blob/f5ba010ce8795d283ee336ca7d16380f200bd2ec/Source/KeyHandler.mm#L539-L560)，將 `_grid->walk()` 存入 `_latestWalk`。若使用者過往選字模型有指定候選，先套用再走訪。最後 `buildInputtingState` 組合已選文字、未完成讀音與游標索引。
3. 回呼進入 [`handle(state:client:)`](Engine/SmartInput.patch#L81-L89)，保存前一狀態並分派新狀態。`Inputting` 先用 [`TypoHighlight.presentation`](Engine/TypoHighlight.swift#L131-L165) 滑動比對四個 UTF-16 單位，將樣式加在副本，隨即 [更新標記文字](Engine/TypoHighlight.patch#L7-L19)。只有實際產生非空提示框才會因提示框而略過 AI。游標離開命中區後，底線仍可能留下。
4. [`scheduleAdvice`](Engine/CompositionAdvice.swift#L66-L85) 只處理一般注音、已開啟裝置端建議、非安全輸入、游標在末端的純漢字組字。長度須為 2 至 128 個 UTF-16 單位。等待 160 毫秒後確認目標及模型可用，才計算備選路徑。

### 詞圖如何限制模型的選擇

[`rankedCompositions`](Engine/ZhuyinOptions.patch#L20-L70) 在每個讀音邊界保留至多 8 個不同的前綴，最多處理 64 個讀音。沿每個可用詞節點檢查至多 8 個 unigram，將詞分數加到前綴分數，同文只保留較高分的路徑。每條路徑保留節點及詞索引，讓選中的整句可以還原成詞圖上的節點。

[`_rankedCompositionOptions`](Engine/ZhuyinOptions.patch#L80-L103) 遇到未完成音節、詞圖游標不在末端、覆寫節點、目前路徑含使用者詞等情況時，停止提供其他路徑。若有備選，先放入當前組字再依序去重。若沒有，請求層仍可只帶當前組字做校對。這保留了手選結果，也解釋了為什麼「可以校對」與「可以重排」會分開判定。

換詞時，[`applyCompositionOption:`](Engine/ZhuyinOptions.patch#L105-L124) 重新計算當下可用的路徑，找到相同文字才替換 `_latestWalk.nodes`。這條路徑不寫入使用者詞庫或覆寫模型。下一次編輯仍能從原詞圖重新走訪。

## 一份請求如何產生兩種結果

| 物件 | 欄位與約束 |
| --- | --- |
| [`AdviceSession`](Engine/Composition.swift#L5-L35) | `task`、`generation`、`history`、`lastCommit`、`correction`、`priorRanking`。前文取自本控制器送出的純漢字，保留末 64 字，距上次記錄滿 30 秒時讀取空字串。時間限制在讀取時生效 |
| [`CompositionAnchor`](Engine/Composition.swift#L38-L62) | `revision`、`owner: ObjectIdentifier`、`range: NSRange`。要求位置有效，長度為正且等於組字的 UTF-16 長度。另在控制器逐位元組比較 UTF-8 文字 |
| [`LocalAdvisor.Request`](Engine/LocalAdvisor.swift#L15-L61) | `candidates`、`labels`、`prompt`、`proofread`、`simplified`。A 必須等於目前組字。協定最多接受 A 至 P 共 16 個不重複候選，詞圖另有上述上限。繁簡旗標用於本地驗證 |
| [`Decision`](Engine/LocalAdvisor.swift#L64-L89) | `selection` 由 `choice` 查回快照中的字串。`correction` 可以為空。只有開啟校對時，回覆格式才要求 `original`、`replacement`，無修正時兩者可為空字串 |

校對需要 `HighlightTypos` 已開啟且目前組字至少四字。若有多個候選就可以只選詞。只有 A 且不需校對時，`Request.init?` 直接回傳 `nil`。關閉 `OnDeviceAdvice` 會停止兩種模型工作，仍可單獨使用固定規則。

以下是[單元測試注入的回覆](Engine/Tests/LocalAdvisorTests.swift#L81-L105)，用來檢查兩個欄位是否套用在同一份快照，不代表模型實測準確率。

```text
前文 "口渴了"
候選
A: "我想買一杯茶"
B: "我想喝一杯荼"
```

```json
{"choice":"B","original":"杯荼","replacement":"杯茶"}
```

此時先選 B，在「我想喝一杯荼」上標出「杯荼」。使用者按 Tab 才送出「我想喝一杯茶」。若回覆指向 A 裡的「想買」，B 仍可選用，但該修正會被捨棄。若修正恰好把 B 改回 A，整份決策作廢。

## 取消、逾時與結果驗證

[`invalidate`](Engine/Composition.swift#L26-L35) 遞增版本、取消任務並清除待用修正及還原資訊。這個計數器不能拿來計算按鍵數，因為按下新鍵與狀態回呼都能讓它遞增。停用控制器、切換輸入模式、強制送出或收到一般偏好變更時也會清除前文。安全輸入或帶 Command、Control、Option、Caps Lock 的按鍵會中斷建議並清除前文。

[`generate`](Engine/LocalAdvisor.swift#L133-L152) 用 Swift task group 讓唯一一次 `session.respond` 與計時任務競速。只選詞的期限為 1,200 毫秒，回覆上限 12 tokens。包含校對時為 1,600 毫秒及 64 tokens。兩者都採 greedy 取樣。期限從生成階段起算，另有前面的 160 毫秒停頓。這是接受結果的期限，Swift 的合作式取消無法保證底層模型在該時刻立即停止。

| 檢查失敗的時點 | 控制器的處理 |
| --- | --- |
| 模型不可用、未取得有效範圍、已切換用戶端 | 保留原生組字，不送出請求 |
| 逾時、任務已取消、回覆無法解碼或代號不在快照內 | 捨棄結果，不重試、不補跑第二次校對 |
| 回覆抵達時版本、用戶端、組字內容或標記範圍變了 | [`adviceTarget`](Engine/CompositionAdvice.swift#L106-L118) 或前後兩次錨點比對失敗，停止套用 |
| 詞圖已經找不到選中的路徑 | 不套用該選詞，連帶放棄它的修正 |
| 原詞重複、找不到、只有繁簡差異，或修正超出允許範圍 | [`checkedSuggestion`](Engine/LocalAdvisor.swift#L107-L131) 捨棄修正。有效選詞可保留 |
| 更換候選後標記起點移動，或長度與新組字不符 | [保留選詞，不顯示該修正](Engine/CompositionAdvice.swift#L87-L103)。新舊長度可以不同 |
| 按 Tab 時修正已失效 | 不執行修正，按鍵交回原生處理 |

每份建議僅能修改唯一可定位的純漢字片段。原詞、提議及轉換字形後的替換詞各限 24 個 UTF-16 單位。轉換後字數須相同，去掉共同前後綴只允許替換一字或交換相鄰兩字。底線和 Tab 使用同一個 [`Suggestion.span`](Engine/LocalAdvisor.swift#L91-L105)，不重新搜尋近似文字。

## 送字及資料範圍

- [Tab 與 Esc](Engine/CompositionAdvice.swift#L14-L46) 先保存按鍵前的版本及建議。Tab 重新核對錨點、完整文字並算出修正結果後，才清掉詞圖並進入 `Committing`。Esc 先撤下校對，若有 `priorRanking`，再按 Esc 嘗試從現有詞圖還原選詞。一般 Return 送出目前組字，未採納的修正不會自動套用。
- [上游狀態分派](https://github.com/openvanilla/McBopomofo/blob/f5ba010ce8795d283ee336ca7d16380f200bd2ec/Source/InputMethodController.swift#L458-L534) 允許 `Empty` 和 `Deactivated` 送出前一個非空組字。`EmptyIgnoringPreviousState` 只清標記，`Committing` 使用 `poppedText`。有現任用戶端時，其他用戶端的回呼會被拒絕。停用時控制器會先清掉 `currentClient`，所以最終送字仍可使用 IMK 傳入的原用戶端。
- [`commit(text:client:)`](Engine/SmartInput.patch#L93-L119) 是唯一的 `insertText` 呼叫點。簡體模式若已在詞庫階段轉換，送出時不再轉換。其餘簡體輸出使用 OpenCC，轉換失敗或結果為空就保留原文。使用 `NSNotFound` 指定替換範圍，不回讀編輯器內容定位舊字，也不模擬刪除鍵。
- 前文在呼叫 `insertText` 之前記下，代表輸入法嘗試送出的內容。IMK 沒有提供編輯器收件回執。前文只存於這個控制器的記憶體。推論所需的編輯器資訊限於用戶端身分與標記範圍，不把文件內容、選取文字或輔助使用 API 的查詢結果當作前文。

## 主程式與輸入法如何同步

[`TypingPreferences.write`](Sources/TypingPreferences.swift#L41-L66) 寫入輸入法的 CFPreferences 網域，同步後讀回確認。寫入失敗會顯示錯誤，不發通知。偏好設定與選單動作跨程序使用 `DistributedNotificationCenter`，引擎內部再用 `NotificationCenter`。表中的跨程序通知均省略共同前綴 `com.jerming.KanaBopoA.`。

| 方向與名稱 | `object` | 接收端行為 |
| --- | --- | --- |
| 主程式 → 引擎 [`engine.action`](Engine/MenuAction.swift#L61-L85) | `preferencesChanged` | [同步偏好、檢查詞庫來源](Engine/KanaBopoA.patch#L268-L274)，發出程序內 `preferencesDidChange`。作用中的控制器取消建議，等組字結束再套用鍵盤配置 |
| 主程式 → 引擎 [`engine.action`](Sources/InputEngine.swift#L308-L326) | `syncSettings` | 半形標點或聯想詞切換後同步設定，發出 [`settingsDidSync`](Engine/KanaBopoA.patch#L334-L336) |
| 主程式 → 引擎 [`engine.conversionChanged`](Sources/InputEngine.swift#L346-L376) | 空 | Fn＋3／4 確認來源切換成功才寫入 `ChineseConversionEnabled`。引擎同步偏好並刷新提示。這條通知本身不發出 `preferencesDidChange` |
| 引擎 → 主程式 [`switcher.action`](Sources/App.swift#L169-L183) | `hud`、`caret`、`lock`、`reset`、`update` | 執行白名單內的浮窗或更新操作 |

[`applyPreferencesIfIdle`](Engine/KanaBopoA.patch#L452-L480) 只在 `Empty`、`EmptyIgnoringPreviousState` 或 `Committing` 套用待處理的配置，避免切換鍵盤配置清空進行中的音節。這也區分了立即取消舊推論、稍後才重設按鍵處理器的兩個時點。

### 游標提示由誰顯示

[`SmartCaret`](Sources/SmartCaret.swift) 持有唯一的提示視窗。輸入來源和 Caps Lock 決定圖示的外觀，定位結果只決定視窗的位置。點游標圖示的字樣與點浮窗左側循環切換共用 [`model.next()`](Sources/Model.swift)。[`InputEngine.next()`](Sources/InputEngine.swift) 依可用來源的順序選取下一個輸入法，整個循環都不寫入 `ChineseConversionEnabled`。例如切回小古時，原本用簡體就顯示「简」，用繁體就顯示「繁」。要指定繁簡可用 Fn＋3、Fn＋4 或浮窗右側的繁簡鍵。

內建注音從 [InputMethodKit](Engine/InputCaret.swift) 取得位置，透過本機 [`CFMessagePort`](Sources/CaretPositionChannel.swift) 單向傳送視窗原點、前景程序識別碼和定位時間。位置不變時約每 900 毫秒回報一次。主程式忽略過期或不屬於目前 App 的位置。有可用的原生位置時，先前的輔助使用查詢結果作廢。若原生位置不可用或超過 2.1 秒未更新，便可重新透過輔助使用定位。

切換輸入來源時，輔助使用查詢可能暫時失敗。5.0.6 在這段空檔會用 macOS 輸入法提示視窗推算游標位置，曾讓圖示上移 6 點後又跳回原位。從 5.0.7 起，同一編輯器透過 IMK 或輔助使用回報的位置仍有效時，估算值就不能覆蓋它。編輯器回報的新位置則立即採用。[回歸測試](Tests/UI/main.swift)讓估算和實測都產生 6 點的位移，只有實測會移動圖示。這項規則適用於所有語言和 App，沒有最小位移限制。

同一個 App 內暫時失焦或查詢失敗時保留最後的視窗位置。換到尚無實測位置的新欄位時仍可估算。確認換到其他 App、切換桌面、睡眠、撤銷正在使用的輔助使用權限或關閉提示時才清除視窗位置。安全輸入只用系統允許的幾何資訊或角落提示。

## 如何核對實作

本庫保存[上游版本與摘要](Engine/upstream.lock.json)、[補丁順序](Engine/upstream.py#L14-L15)和本地元件。上文外部連結固定指向小麥注音 3.1.1 的原始行號。要查合併後的函式，可在專案根目錄重建已驗證的來源樹，無須安裝或切換日常輸入法。

```sh
src=$(mktemp -d)
/usr/bin/python3 -I -B Engine/upstream.py --prepare "$src"
grep -nE 'func handle\(|func commit\(|scheduleAdvice' "$src/Source/InputMethodController.swift"
grep -nE 'handleInput:|_walk$|rankedCompositions|applyCompositionOption:' "$src/Source/KeyHandler.mm"
```

以上會下載鎖定的官方壓縮檔。若手邊已有相同檔案，可將其路徑放在 `"$src"` 之後。建置會核對[套用後的來源樹](Engine/upstream.py#L104-L134)及[單一送字與推論呼叫點](Engine/contract.py#L194-L213)。靜態檢查只能確認程式結構。行為由下列測試分別覆蓋。

| 測試 | 驗證內容 |
| --- | --- |
| [ZhuyinOptions.inc](Engine/Tests/Typing/ZhuyinOptions.inc#L5-L41) | 逐鍵組出「你好」，檢查完整候選、去重、換詞還原與手動選詞優先 |
| [LocalAdvisorTests.swift](Engine/Tests/LocalAdvisorTests.swift#L81-L133) | 注入回覆並計數，驗證選詞及校對共用一份請求、矛盾回覆、取消 |
| [CompositionTests.swift](Engine/Tests/CompositionTests.swift#L6-L35) | 跨用戶端、範圍移動、版本改變與非 BMP 漢字的 UTF-16 長度 |
| [Probe.m](Engine/Tests/Typing/Probe.m#L180-L220) | 分離的 IMK 測試用戶端、固定提示保留原文、強制送出「國」轉「国」且只送一次 |
