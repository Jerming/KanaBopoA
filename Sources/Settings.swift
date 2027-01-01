import AppKit
import SwiftUI

private struct PreviewArt: View {
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            ZStack {
                LinearGradient(
                    colors: [
                        Color(red: 0.116, green: 0.158, blue: 0.29), Color(red: 0.228, green: 0.273, blue: 0.517),
                        Color(red: 0.427, green: 0.411, blue: 0.715),
                    ], startPoint: .topLeading, endPoint: .bottomTrailing)
                RadialGradient(
                    colors: [Color(red: 0.25, green: 0.89, blue: 0.87).opacity(0.45), .clear],
                    center: .topTrailing, startRadius: 5, endRadius: w * 0.61)
                Path { line in
                    line.move(to: CGPoint(x: 0, y: h * 0.94))
                    line.addCurve(
                        to: CGPoint(x: w, y: h * 0.17), control1: CGPoint(x: w * 0.37, y: h * 1.25),
                        control2: CGPoint(x: w * 0.70, y: -h * 0.05))
                    line.addLine(to: CGPoint(x: w, y: h))
                    line.addLine(to: CGPoint(x: 0, y: h))
                    line.closeSubpath()
                }.fill(
                    LinearGradient(
                        colors: [Color.white.opacity(0.03), Color.white.opacity(0.13)], startPoint: .leading,
                        endPoint: .trailing))
                ForEach(0..<8, id: \.self) { index in
                    let shift = CGFloat(index) * 6
                    Path { line in
                        line.move(to: CGPoint(x: w * 0.18 + shift, y: h + 1))
                        line.addCurve(
                            to: CGPoint(x: w + 2, y: h * 0.32 + shift),
                            control1: CGPoint(x: w * 0.52, y: h + shift),
                            control2: CGPoint(x: w * 0.73, y: shift - 6))
                    }.stroke(.white.opacity(0.13), lineWidth: 0.7)
                }
            }
        }.clipShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
    }
}

private struct ShortcutRecorder: NSViewRepresentable {
    let model: AppModel
    let label: String
    func makeNSView(context: Context) -> RecorderButton {
        let view = RecorderButton()
        view.model = model
        view.bezelStyle = .rounded
        view.target = view
        view.action = #selector(RecorderButton.record)
        view.setAccessibilityLabel("設定下一個輸入法的快捷鍵")
        return view
    }
    func updateNSView(_ nsView: RecorderButton, context: Context) {
        if !nsView.recording { nsView.title = label }
    }
}
private final class RecorderButton: NSButton {
    weak var model: AppModel?
    var recording = false
    override var acceptsFirstResponder: Bool { true }
    @objc func record() {
        if recording {
            finish()
            return
        }
        guard window?.makeFirstResponder(self) == true else { return }
        recording = true
        title = "按下組合鍵…"
        model?.shortcutNotice = nil
        NotificationCenter.default.addObserver(
            self, selector: #selector(finish), name: NSWindow.didResignKeyNotification, object: window)
    }
    @objc private func finish() {
        recording = false
        title = model?.prefs.shortcut?.display ?? "設定快捷鍵"
        NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: nil)
    }
    override func resignFirstResponder() -> Bool {
        finish()
        return super.resignFirstResponder()
    }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if recording && event.type == .keyDown {
            keyDown(with: event)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
    override func keyDown(with event: NSEvent) {
        guard recording else {
            super.keyDown(with: event)
            return
        }
        if event.keyCode == 53 {
            finish()
            return
        }
        guard let shortcut = Shortcut.from(event) else {
            model?.shortcutNotice = "請選兩個修飾鍵（含 ⌃ 或 ⌘）加字母或數字，Esc 取消。"
            return
        }
        if model?.configureShortcut(shortcut) == true { finish() }
    }
}

enum SettingsPage: String, CaseIterable {
    case general = "一般"
    case typing = "注音與選字"
    case dictionary = "使用者詞彙"
    case shortcuts = "快捷鍵"
    case display = "浮窗與游標"
    case advanced = "進階"

    var symbol: String {
        switch self {
        case .general: "switch.2"
        case .typing: "ㄅ"
        case .dictionary: "books.vertical"
        case .shortcuts: "keyboard"
        case .display: "rectangle.on.rectangle"
        case .advanced: "gearshape.2"
        }
    }
}

struct SettingsView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var typing: TypingPreferences
    @Environment(\.colorScheme) private var scheme
    private var dark: Bool { model.prefs.theme == .night || model.prefs.theme == .system && scheme == .dark }
    var tint: Color {
        scheme == .dark ? Color(red: 0.67, green: 0.66, blue: 1) : Color(red: 0.32, green: 0.30, blue: 0.77)
    }
    private var box: Color { scheme == .dark ? .white.opacity(0.052) : .white.opacity(0.88) }
    var rule: some View { Divider().opacity(0.62).padding(.leading, 47) }
    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                Image(nsImage: NSApplication.shared.applicationIconImage)
                    .resizable().frame(width: 41, height: 41).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("小古注音").font(.system(size: 16, weight: .semibold))
                    Text(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "5.0.6")
                        .font(.system(size: 12, design: .rounded)).foregroundStyle(.secondary)
                }
            }.padding(.horizontal, 9).padding(.bottom, 24)
            ForEach(Array(SettingsPage.allCases.enumerated()), id: \.element) { index, page in
                let selected = model.settingsPage == page
                Button {
                    model.settingsPage = page
                } label: {
                    HStack(spacing: 10) {
                        Group {
                            if page == .typing { Text(verbatim: page.symbol).bold() }
                            else { Image(systemName: page.symbol) }
                        }
                            .font(.system(size: 15, weight: .medium)).frame(width: 21)
                            .foregroundStyle(selected ? .white : tint)
                            .accessibilityHidden(true)
                        Text(page.rawValue).font(.system(size: 14, weight: selected ? .semibold : .regular))
                            .foregroundStyle(selected ? Color.white : Color.primary)
                        Spacer()
                    }
                    .padding(.horizontal, 11).frame(height: 37)
                    .background(selected ? Color.indigo : Color.clear, in: RoundedRectangle(cornerRadius: 10))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).padding(.bottom, 3)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: .command)
            }
            Spacer(minLength: 14)
            VStack(alignment: .leading, spacing: 13) {
                if model.onboard {
                    Button { model.onEngineCommand?(.about) } label: {
                        Label("關於小古注音…", systemImage: "info.circle")
                    }.disabled(model.inputBusy)
                }
                Button { model.onUpdate?() } label: {
                    Label(model.updateLabel, systemImage: model.updateIcon)
                }
                .disabled(model.updateStatus != nil || model.inputBusy || model.awaitingConsent)
            }
            .font(.system(size: 12.5)).foregroundStyle(.secondary).buttonStyle(.plain)
            .padding(.horizontal, 12).padding(.bottom, 4)
        }
        .padding(.horizontal, 12).padding(.vertical, 19)
        .frame(width: 190).background(.primary.opacity(scheme == .dark ? 0.042 : 0.032))
    }

    func tile<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 0) { content() }
            .frame(maxWidth: .infinity)
            .background(box, in: RoundedRectangle(cornerRadius: 13))
            .overlay(RoundedRectangle(cornerRadius: 13).stroke(.primary.opacity(0.08), lineWidth: 0.8))
    }
    func row<Content: View>(
        _ icon: String, _ text: String, caption: String? = nil, @ViewBuilder control: () -> Content
    ) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 15, weight: .medium))
                .foregroundStyle(tint).frame(width: 20).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(text).font(.system(size: 13, weight: .medium))
                if let caption {
                    Text(caption).foregroundStyle(.secondary).font(.system(size: 12))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 4)
            control()
        }.padding(.horizontal, 15).padding(.vertical, 10).frame(minHeight: caption == nil ? 47 : 58)
    }

    private var preview: some View {
        ZStack {
            PreviewArt()
            HStack {
                VStack(alignment: .leading, spacing: 5) {
                    Text("目前輸入法").font(.system(size: 12, weight: .medium)).foregroundColor(.white.opacity(0.8))
                    Text(model.info.name).lineLimit(1).font(.system(size: 21, weight: .semibold)).foregroundColor(.white)
                    Text(model.integrationStatus).font(.system(size: 12)).foregroundColor(.white.opacity(0.95))
                }
                Spacer()
                Image(nsImage: KeyArt.picture(model.info, dark: dark)).resizable().interpolation(.high)
                    .frame(width: KeyArt.canvas.width * model.prefs.scale,
                           height: KeyArt.canvas.height * model.prefs.scale)
                    .opacity(model.prefs.opacity).shadow(color: .black.opacity(0.22), radius: 8, y: 4)
                    .accessibilityLabel(model.info.accessibility)
            }.padding(.horizontal, 22)
        }.frame(height: 104)
    }
    private var inputCaption: String {
        if model.inputBusy { return "正在驗證注音元件…" }
        if model.onboard { return "已啟用" }
        if model.storage.string(forKey: BundledInput.installedBuildKey) != nil {
            return "已安裝，等待 macOS 啟用輸入來源。"
        }
        return "啟用後即可從 macOS 輸入法選單切換。"
    }
    private var general: some View {
        VStack(alignment: .leading, spacing: 16) {
            preview
            tile {
                if model.includesInput {
                    row("keyboard", "小古注音", caption: inputCaption) {
                        if model.inputBusy || model.awaitingConsent {
                            ProgressView().controlSize(.small)
                        } else if model.onboard {
                            Button("修復輸入法選單") { model.onInstallInput?() }
                                .controlSize(.small).disabled(model.updateStatus != nil)
                                .help("重新向 macOS 登記小古注音，保留目前輸入來源。")
                        } else {
                            Button("啟用內建注音") { model.onInstallInput?() }
                                .buttonStyle(.borderedProminent).controlSize(.small)
                                .disabled(model.updateStatus != nil)
                        }
                    }
                    rule
                }
                row("power", "登入時啟動", caption: model.loginNotice) {
                    Toggle("登入時啟動", isOn: Binding(get: { model.login }, set: model.setLogin)).labelsHidden()
                }
            }
            tile {
                row("arrow.triangle.2.circlepath", "自動檢查更新", caption: "每天向 GitHub 查詢正式版，安裝前會先詢問。") {
                    Toggle("自動檢查更新", isOn: Binding(get: { model.autoCheckUpdates },
                        set: { model.onAutoCheck?($0) })).labelsHidden().disabled(model.updateStatus != nil)
                }
                if model.autoCheckUpdates {
                    rule
                    row("bell", "新版通知", caption: "有新版未安裝時，每天提醒一次。") {
                        Toggle("新版通知", isOn: $model.updateNotifications).labelsHidden()
                    }
                }
            }
            if let notice = model.inputNotice {
                Text(notice).font(.system(size: 12)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            tile {
                if model.onboard {
                    row("character.bubble", "注音輸出") {
                        Picker("注音輸出", selection: $typing.chineseConversionEnabled) {
                            Text("繁體").tag(false)
                            Text("簡體").tag(true)
                        }.labelsHidden().pickerStyle(.segmented).frame(width: 155)
                    }
                    rule
                }
                row("arrow.left.arrow.right", "繁簡切換", caption: "點浮窗右側切換，或按 Fn + 3 繁體、Fn + 4 簡體。") {
                    Toggle("繁簡切換", isOn: Binding(get: { model.prefs.mcIntegration }, set: model.setIntegration))
                        .labelsHidden().disabled(!model.hasMc && !model.prefs.mcIntegration)
                }
                if model.onboard {
                    rule
                    row("quote.opening", "使用半形標點符號") {
                        Toggle("使用半形標點符號", isOn: $typing.halfWidthPunctuationEnabled).labelsHidden()
                    }
                    rule
                    row("text.append", "聯想詞") {
                        Toggle("聯想詞", isOn: $typing.associatedPhrasesEnabled).labelsHidden()
                    }
                }
            }
        }
    }

    private var display: some View {
        VStack(alignment: .leading, spacing: 16) {
            preview
            tile {
                row("rectangle.topthird.inset.filled", "右上角浮窗") {
                    Toggle("右上角浮窗", isOn: $model.prefs.showHUD).labelsHidden()
                }
                rule
                row("character.cursor.ibeam", "文字游標提示", caption: "密碼欄也會顯示輸入法。") {
                    if model.prefs.smartCaret {
                        ForEach(["A", "あ", "繁", "简"], id: \.self) { glyph in
                            Image(nsImage: CaretArt.image(glyph, capsLock: model.info.capsLock))
                                .accessibilityLabel(model.info.capsLock ? glyph + "，Caps Lock 已開啟" : glyph)
                        }
                    }
                    Toggle("文字游標提示", isOn: $model.prefs.smartCaret).labelsHidden()
                }
                if model.prefs.smartCaret {
                    rule
                    row("lock.shield", "輔助定位", caption: model.caretTrusted
                        ? "已開啟。無法取得游標位置時，小古會推算位置。"
                        : "英日文與備援定位需要「輔助使用」權限。") {
                        Button("開啟系統設定…") { model.openCaretAccess() }.controlSize(.small)
                    }
                }
            }
            appearance
        }
    }
    private var appearance: some View {
        VStack(spacing: 13) {
            tile {
                row("circle.lefthalf.filled", "配色") {
                    Picker("配色", selection: $model.prefs.theme) {
                        ForEach(Theme.allCases, id: \.rawValue) { theme in Text(theme.label).tag(theme) }
                    }.labelsHidden().pickerStyle(.segmented).frame(width: 222)
                }
                rule
                row("rectangle.expand.vertical", "大小") {
                    Picker("大小", selection: $model.prefs.sizeIndex) {
                        Text("小").tag(0)
                        Text("標準").tag(1)
                        Text("大").tag(2)
                    }.labelsHidden().pickerStyle(.segmented).frame(width: 222)
                }
                rule
                row("sun.max", "不透明度") {
                    Slider(value: $model.prefs.opacity, in: 0.45...1, step: 0.01).frame(width: 165)
                        .accessibilityLabel("浮窗不透明度")
                    Text("\(Int((model.prefs.opacity*100).rounded()))%").monospacedDigit().frame(
                        width: 44, alignment: .trailing)
                }
            }
            tile {
                row("lock", "鎖定浮窗位置", caption: "解除鎖定後可拖曳到任一螢幕。") {
                    Button("移回右上角") { model.onCenter?() }.controlSize(.small)
                    Toggle("鎖定浮窗位置", isOn: $model.prefs.locked).labelsHidden()
                }
            }
            Text("點游標圖示依序切換 A → あ → 繁 → A，點「简」回到英文。點浮窗右側切換繁簡。左上角切換 Caps Lock，綠點熄滅時也能點。")
                .font(.system(size: 12)).foregroundStyle(.secondary).frame(
                    maxWidth: .infinity, alignment: .leading
                ).padding(.horizontal, 3)
        }
    }
    private var controls: some View {
        VStack(spacing: 12) {
            tile {
                row("arrow.triangle.2.circlepath", "點浮窗左側循環切換", caption: "關閉後點浮窗左側會開啟輸入法選單。游標圖示仍可循環切換。") {
                    Toggle("點左側循環切換", isOn: $model.prefs.clickSwitch).labelsHidden()
                }
                rule
                row("keyboard", "自訂切換鍵", caption: "保留原生 Fn／地球鍵。") {
                    ShortcutRecorder(model: model, label: model.prefs.shortcut?.display ?? "設定快捷鍵").frame(
                        width: 125, height: 27)
                    if model.prefs.shortcut != nil {
                        Button {
                            _ = model.configureShortcut(nil)
                        } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain).help("移除快捷鍵")
                    }
                }
                if let error = model.shortcutNotice {
                    Text(error).font(.system(size: 11.5)).foregroundStyle(.orange).frame(
                        maxWidth: .infinity, alignment: .leading
                    ).padding(.horizontal, 14).padding(.bottom, 8)
                }
            }
            tile {
                row("globe", "Fn 數字快捷鍵") {
                    Toggle(
                        "Fn 數字快捷鍵", isOn: Binding(get: { model.prefs.directKeys }, set: { model.setDirect($0) })
                    ).labelsHidden()
                }
                ForEach(0..<4, id: \.self) { i in
                    rule
                    HStack(spacing: 12) {
                        Text(["A", "あ", "繁", "簡"][i])
                            .font(.system(size: 14, weight: .semibold)).foregroundStyle(tint)
                            .frame(width: 22, height: 22)
                        Text(["英文", "日文", "注音 · 繁體", "注音 · 簡體"][i])
                        Spacer()
                        if !model.keyAvailable(i + 1) {
                            Text("尚未啟用").font(.caption).foregroundStyle(.secondary)
                        }
                        HStack(spacing: 5) {
                            Text("Fn + " + String(i + 1)).font(
                                .system(size: 11.5, weight: .semibold, design: .rounded)
                            ).padding(.horizontal, 6).padding(.vertical, 4).background(
                                .quaternary, in: RoundedRectangle(cornerRadius: 6))
                        }
                    }.padding(.horizontal, 15).frame(minHeight: 46)
                        .opacity(model.prefs.directKeys && model.keyAvailable(i + 1) ? 1 : 0.5)
                }
            }
            Text(
                model.keyNotice
                    ?? (model.keyAvailable(3) ? "Fn + 3、Fn + 4 會直接切到注音，並指定繁體或簡體。" : "灰色按鍵尚未啟用。可在「一般」設定繁簡切換。")
            )
            .font(.system(size: 12)).foregroundStyle(model.keyNotice == nil ? Color.secondary : Color.orange)
            .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 3)
        }
    }
    private var support: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("注音組字、選字和詞庫都在 Mac 上處理。檢查更新時會連線至 GitHub。")
                .foregroundStyle(.secondary)
            HStack(spacing: 18) {
                ForEach(["index", "privacy"], id: \.self) { name in
                    if let url = Bundle.main.url(forResource: name, withExtension: "html", subdirectory: "docs") {
                        Button(name == "index" ? "使用說明與支援" : "隱私政策") { NSWorkspace.shared.open(url) }
                            .buttonStyle(.link)
                    }
                }
            }
        }.font(.system(size: 12))
    }

    @ViewBuilder private var page: some View {
        switch model.settingsPage {
        case .general: general
        case .typing: typingPage
        case .dictionary: dictionaryPage
        case .shortcuts: controls
        case .display: display
        case .advanced:
            advancedPage
            support
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            VStack(alignment: .leading, spacing: 0) {
                Text(model.settingsPage.rawValue)
                    .font(.system(size: 21, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                    .padding(.horizontal, 26).padding(.top, 21).padding(.bottom, 16)
                if let error = typing.error {
                    HStack {
                        Text(error).font(.system(size: 12)).foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Button("關閉") { typing.error = nil }.controlSize(.small)
                    }.padding(.horizontal, 26).padding(.bottom, 12)
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        page
                    }
                    .padding(.horizontal, 26).padding(.top, 1).padding(.bottom, 24)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }.id(model.settingsPage)
            }
        }
        .toggleStyle(.switch).controlSize(.regular).tint(tint)
        .frame(minWidth: 767, minHeight: 470)
        .background(scheme == .dark ? Color(nsColor: .windowBackgroundColor) : Color(white: 0.963))
    }
}

final class SettingsWindow: NSWindowController, NSWindowDelegate {
    private let typing: TypingPreferences

    init(_ model: AppModel, typing: TypingPreferences? = nil) {
        let preferences = typing ?? TypingPreferences()
        self.typing = preferences
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 767, height: 584),
            styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        win.title = "小古注音設定"
        win.titlebarAppearsTransparent = true
        win.isReleasedWhenClosed = false
        win.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        win.contentView = NSHostingView(rootView: SettingsView(model: model, typing: preferences))
        win.contentMinSize = NSSize(width: 767, height: 470)
        win.center()
        super.init(window: win)
        win.delegate = self
    }
    required init?(coder: NSCoder) { fatalError() }
    func windowDidBecomeKey(_ notification: Notification) { typing.refresh() }
    func present() {
        if window?.isKeyWindow == true { typing.refresh() }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}
