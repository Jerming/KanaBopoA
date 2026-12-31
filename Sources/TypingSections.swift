import SwiftUI

extension SettingsView {
    var typingPage: some View {
        VStack(alignment: .leading, spacing: 16) {
            tile {
                typingToggle("text.badge.checkmark", "標出疑似錯字", $typing.highlightTypos,
                             caption: "組字時標出常見誤寫並建議正字，保留原文。")
                rule
                typingToggle("keyboard.badge.ellipsis", "自動轉回注音或日文", $model.prefs.fixLayout,
                             caption: "英文誤打 su3cla87 可轉回「你好嗎」，aiueo 可轉回「あいうえお」。透過輔助使用在本機辨識。")
                if model.prefs.fixLayout {
                    Text(model.layoutNotice ?? "在小古用 Caps Lock 打英文時，成功轉回中文會自動關閉 Caps Lock。日文需加入 macOS 日文羅馬字輸入法。")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true).padding(.leading, 47).padding(.bottom, 12)
                }
            }
            tile {
                row("keyboard", "注音鍵盤") {
                    Picker("注音鍵盤", selection: $typing.keyboardLayout) {
                        Text("標準").tag(0)
                        Text("倚天").tag(1)
                        Text("許氏").tag(2)
                        Text("倚天 26 鍵").tag(3)
                        Text("漢語拼音").tag(4)
                        Text("IBM").tag(5)
                    }.labelsHidden().frame(width: 194, alignment: .trailing)
                }
                rule
                row("globe", "英數鍵盤") {
                    Picker("英數鍵盤", selection: $typing.basisKeyboardLayout) {
                        ForEach(typing.basisKeyboardLayoutOptions) { option in
                            Text(option.localizedName).tag(option.id)
                        }
                    }.labelsHidden().frame(width: 194, alignment: .trailing)
                }
            }
            tile {
                row("list.bullet", "候選字排列") {
                    Picker("候選字排列", selection: $typing.useHorizontalCandidateList) {
                        Text("直排").tag(false)
                        Text("橫排").tag(true)
                    }.labelsHidden().pickerStyle(.segmented).frame(width: 194, alignment: .trailing)
                }
                rule
                row("textformat.size", "候選字大小") {
                    Picker("候選字大小", selection: $typing.candidateListTextSize) {
                        ForEach(typing.candidateListTextSizeOptions, id: \.self) { size in
                            Text("\(Int(size)) pt").tag(size)
                        }
                    }.labelsHidden().frame(width: 100)
                }
                rule
                row("keyboard.badge.ellipsis", "選字鍵", caption: "使用 4 到 15 個不重複的半形字元。") {
                    TypingField(title: "選字鍵", value: $typing.candidateKeys,
                                suggestions: TypingPreferences.suggestedCandidateKeys)
                        .frame(width: 194, alignment: .trailing)
                }
            }
            tile {
                typingToggle("space", "用空白鍵選字", $typing.chooseCandidateUsingSpace)
                rule
                row("character.cursor.ibeam", "候選詞起點") {
                    Picker("候選詞起點", selection: $typing.selectPhraseAfterCursorAsCandidate) {
                        Text("游標前").tag(false)
                        Text("游標後").tag(true)
                    }.labelsHidden().pickerStyle(.segmented).frame(width: 194, alignment: .trailing)
                }
                rule
                row("arrow.left.and.right", "選字時移動游標") {
                    Picker("選字時移動游標", selection: $typing.allowMovingCursorWhenChoosingCandidates) {
                        Text("停用").tag(0)
                        Text("J / K 鍵").tag(1)
                        Text("H / L 鍵").tag(2)
                    }.labelsHidden().frame(width: 194, alignment: .trailing)
                }
                rule
                typingToggle("arrow.right.to.line", "選字後自動移動游標", $typing.moveCursorAfterSelectingCandidate)
            }
        }
    }

    var dictionaryPage: some View {
        VStack(alignment: .leading, spacing: 16) {
            tile {
                row("book", "使用者詞彙", caption: "加入常用的人名、地名或專有名詞。") {
                    Button("編輯…") { model.onEngineCommand?(.userPhrases) }
                        .accessibilityLabel("編輯使用者詞彙")
                }
                rule
                row("text.badge.minus", "排除詞彙", caption: "讓指定的詞不再出現在候選清單中。") {
                    Button("編輯…") { model.onEngineCommand?(.excludedPhrases) }
                        .accessibilityLabel("編輯排除詞彙")
                }
                rule
                row("arrow.clockwise", "重新載入詞庫", caption: "儲存修改後，套用最新的詞彙與排除清單。") {
                    Button("重新載入") { model.onEngineCommand?(.reloadPhrases) }
                }
            }.disabled(model.inputBusy || !model.onboard)

            tile {
                row("folder", "詞庫位置", caption: "切換位置時，原有檔案會留在原資料夾。") {
                    Picker("詞庫位置", selection: $typing.useCustomUserPhraseLocation) {
                        Text("預設").tag(false)
                        Text("自訂").tag(true)
                    }.labelsHidden().pickerStyle(.segmented).frame(width: 160)
                }
                if typing.useCustomUserPhraseLocation {
                    pathField("詞庫資料夾路徑", $typing.customUserPhraseLocation, choose: typing.chooseUserPhraseFolder)
                }
                rule
                HStack(spacing: 12) {
                    Text(typing.effectiveUserPhraseLocation)
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                        .help(typing.effectiveUserPhraseLocation)
                    Spacer(minLength: 0)
                    Button("開啟資料夾") { typing.openUserPhraseFolder() }
                }.padding(.leading, 47).padding(.trailing, 15).frame(minHeight: 46)
            }

            tile {
                typingToggle("terminal", "詞彙變更時執行腳本", $typing.addPhraseHookEnabled,
                             caption: "需自行指定可信任的個人腳本。腳本會在詞庫資料夾執行並收到變更的詞彙。")
                if typing.addPhraseHookEnabled {
                    pathField("Shell 腳本路徑", $typing.addPhraseHookPath, choose: typing.chooseAddPhraseHook)
                }
            }
        }
    }

    var advancedPage: some View {
        VStack(alignment: .leading, spacing: 16) {
            tile {
                row("character.bubble", "簡體輸出方式", caption: typing.chineseConversionStyle == 0
                    ? "候選字顯示「國」，送出「国」。"
                    : "候選字和送出的文字都顯示「国」。") {
                    Picker("簡體輸出方式", selection: $typing.chineseConversionStyle) {
                        Text("送出時轉換").tag(0)
                        Text("選字時轉換").tag(1)
                    }.labelsHidden().pickerStyle(.segmented).frame(width: 206, alignment: .trailing)
                }
                rule
                row("return", "Control + Enter 輸出") {
                    Picker("Control + Enter 輸出", selection: $typing.controlEnterOutput) {
                        Text("停用").tag(0)
                        Text("注音符號").tag(1)
                        Text("HTML 旁注標記").tag(2)
                        Text("台灣點字（Unicode）").tag(3)
                        Text("台灣點字（ASCII）").tag(5)
                        Text("漢語拼音").tag(4)
                    }.labelsHidden().frame(width: 206, alignment: .trailing)
                }
                rule
                typingToggle("number", "用 Control + ` 輸入 Big5 內碼", $typing.big5InputEnabled)
            }
            tile {
                row("shift", "Shift + 字母鍵") {
                    Picker("Shift + 字母鍵", selection: $typing.letterBehavior) {
                        Text("直接輸出大寫字母").tag(0)
                        Text("將小寫字母加入組字區").tag(1)
                    }.labelsHidden().frame(width: 206, alignment: .trailing)
                }
                rule
                typingToggle("text.append", "用 Shift + Enter 顯示聯想詞", $typing.shiftEnterEnabled)
                rule
                typingToggle("escape", "用 Esc 清除整段組字", $typing.escToCleanInputBuffer)
                rule
                typingToggle("bell", "輸入錯誤時發出提示音", $typing.beepUponInputError)
            }
            tile {
                typingToggle("quote.opening", "連按同一鍵切換標點",
                             $typing.repeatedPunctuationToSelectCandidateEnabled,
                             caption: "例如在標準鍵盤連按 Shift + 逗號，切換 〈 和 《。")
                rule
                typingToggle("menubar.rectangle", "在輸入法選單顯示破音字標記開關",
                             $typing.showBopomofoFontAnnotationSupportItemInInputMenu,
                             caption: "搭配支援破音字標記的注音字型使用。")
            }
            tile {
                row("doc.text", "系統報告", caption: "在本機產生文字檔。回報問題前，請先檢查內容。") {
                    Button("產生報告…") { model.onEngineCommand?(.systemReport) }
                        .disabled(model.inputBusy || !model.onboard)
                }
            }
        }
    }

    private func typingToggle(_ icon: String, _ title: String, _ enabled: Binding<Bool>,
                              caption: String? = nil) -> some View {
        row(icon, title, caption: caption) {
            Toggle(title, isOn: enabled).labelsHidden()
        }
    }

    private func pathField(_ title: String, _ path: Binding<String>, choose: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            TypingField(title: title, value: path)
            Button("選擇…", action: choose).accessibilityLabel("選擇" + title)
        }.padding(.leading, 47).padding(.trailing, 15).padding(.bottom, 14)
    }
}

// Keep incomplete paths and partially typed key sequences out of the engine's preferences.
private struct TypingField: View {
    let title: String
    @Binding var value: String
    var suggestions: [String] = []
    @State private var draft: String?
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 5) {
            TextField(title, text: Binding(get: { draft ?? value }, set: { draft = $0 }))
                .font(.system(size: 12, design: .monospaced)).disableAutocorrection(true)
                .focused($focused)
                .onSubmit(commit)
                .onChange(of: focused) { _, active in if !active { commit() } }
                .onChange(of: value) { _, _ in draft = nil }
                .onDisappear(perform: commit)
            if !suggestions.isEmpty {
                Menu {
                    ForEach(suggestions, id: \.self) { keys in
                        Button(keys) {
                            draft = nil
                            value = keys
                        }
                    }
                } label: {
                    Image(systemName: "chevron.down")
                }
                .menuIndicator(.hidden).fixedSize()
                .accessibilityLabel("常用選字鍵").help("選擇常用的選字鍵組合")
            }
        }
    }

    private func commit() {
        guard let draft else { return }
        self.draft = nil
        if draft != value { value = draft }
    }
}
