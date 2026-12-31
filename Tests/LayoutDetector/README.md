# 標準注音鍵盤辨識

`LayoutDetector` 只接收單一、完整的短字串。呼叫端需先確認使用者允許這項功能、輸入來源為英文且欄位適合替換。網址、終端機、密碼、安全輸入、程式碼等應由呼叫端排除。請勿從較長字串抽出看似可用的一段交給辨識器，否則可能把網址的一部分誤認成注音。模型本身不讀鍵盤、文字欄位、個人詞彙或網路。

- 類神經網路從標準鍵盤的按鍵類別、相鄰組合與字串特徵估計輸入來源。40 個輸入特徵、16 個 ReLU 隱藏單元、1 個 sigmoid 輸出，共 673 個參數。分數未經校正，不能當作選字正確率。
- 詞庫解碼使用小麥注音 3.1.1 的公開讀音與詞頻，每組讀音保留一個常見詞。至少兩個音節且包含一個已知多字詞才會接受。詞組連接時最多允許一個常用單字。
- 有一個音節無法解析且整串夠長時，嘗試補一個聲調或第一聲邊界。有相近的不同解讀就略過。只接受標準鍵盤 5 至 26 個 ASCII 字元，最後須為聲調鍵 3、4、6 或 7。代號與注音可能完全相同，使用者仍需要復原功能。
- 模型只負責判斷輸入來源。它不會推測句子語意，也不使用私人輸入內容訓練。

## 測試

從專案根目錄執行。測試不註冊輸入法，也不讀取或改動系統輸入來源。

```sh
out=$(mktemp -d /private/tmp/gu-layout.XXXXXXXX)
xcrun swiftc -O -swift-version 5 -target arm64-apple-macosx27.0 \
  -module-cache-path "$out/cache" Sources/LayoutDetector.swift \
  Sources/LayoutWeights.swift Tests/LayoutDetector/main.swift -o "$out/check"
"$out/check"
```

回歸測試含人工範例和固定種子的隨機英數字串，只用於比較程式變更。這些測試無法估計使用者日常打字的誤切率。

## 在本機重新訓練

一般建置直接使用 `Sources/LayoutWeights.swift`，不需要 Python。重建時使用 Python 3.11、NumPy 1.24.2 和 macOS 的 `/usr/share/dict/words` 產生合成範例。以 `Engine/build.sh` 建好的公開注音引擎為來源。下方 `engine` 指向該腳本的輸出目錄。

```sh
data="$engine/Engine.xcarchive/Products/Applications/KanaBopoAIME.app/Contents/Resources/data.txt"
VECLIB_MAXIMUM_THREADS=1 python3 Tests/LayoutDetector/train.py "$data" "$out/LayoutWeights.swift"
cmp Sources/LayoutWeights.swift "$out/LayoutWeights.swift"
```

固定隨機種子為 402。公開詞庫、系統字表、浮點運算實作或套件版本不同都可能使輸出改變。重新訓練後請用原案例驗證再納入正式版本。詞庫的 MIT 授權聲明來自 `Engine/Notices/McBopomofo.txt`，隨生成檔一起保留。
