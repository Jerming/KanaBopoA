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

struct SettingsView: View {
    @ObservedObject var model: AppModel
    @Environment(\.colorScheme) var scheme
    private var dark: Bool { model.prefs.theme == .night || model.prefs.theme == .system && scheme == .dark }
    private var tint: Color {
        scheme == .dark ? Color(red: 0.66, green: 0.64, blue: 1) : Color(red: 0.32, green: 0.30, blue: 0.77)
    }
    private var box: Color { scheme == .dark ? .white.opacity(0.052) : .white.opacity(0.88) }
    private var rule: some View { Divider().opacity(0.62).padding(.leading, 47) }
    private var header: some View {
        HStack(spacing: 12) {
            Image(nsImage: NSApplication.shared.applicationIconImage).resizable().frame(width: 53, height: 53)
            VStack(alignment: .leading, spacing: 3) {
                Text("あㄅA 輸入切換").font(.system(size: 21, weight: .bold, design: .rounded))
                Text("輸入法與繁簡狀態").foregroundStyle(.secondary).font(.system(size: 12))
            }
            Spacer()
            Button(model.updateStatus ?? "檢查更新…") {model.onUpdate?()}
                .controlSize(.small).disabled(model.updateStatus != nil)
            Text(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.3.1").font(
                .system(size: 11, weight: .semibold, design: .rounded)
            ).padding(.vertical, 4).padding(
                .horizontal, 9
            )
            .foregroundStyle(.secondary).background(.quaternary.opacity(0.6), in: Capsule())
        }
    }
    private var preview: some View {
        ZStack {
            PreviewArt()
            HStack {
                VStack(alignment: .leading, spacing: 6) {
                    Text("目前輸入法").font(.system(size: 12, weight: .medium)).foregroundColor(.white.opacity(0.76))
                    Text(model.info.name).lineLimit(1).font(.system(size: 23, weight: .bold)).foregroundColor(
                        .white)
                    Text(model.integrationStatus).font(.system(size: 12, weight: .medium))
                        .foregroundColor(.white.opacity(0.9))
                }
                Spacer()
                Image(nsImage: KeyArt.picture(model.info, dark: dark)).resizable().interpolation(.high)
                    .frame(width: 104 * model.prefs.scale, height: 46 * model.prefs.scale)
                    .opacity(model.prefs.opacity).shadow(color: .black.opacity(0.22), radius: 8, y: 4)
                    .accessibilityLabel(model.info.accessibility)
            }.padding(.horizontal, 24)
        }.frame(height: 112)
    }
    private func tile<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 0) { content() }.background(box, in: RoundedRectangle(cornerRadius: 13))
            .overlay(RoundedRectangle(cornerRadius: 13).stroke(.primary.opacity(0.08), lineWidth: 0.8))
    }
    private func row<Content: View>(
        _ icon: String, _ text: String, caption: String? = nil, @ViewBuilder control: () -> Content
    ) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 15, weight: .medium)).foregroundColor(tint).frame(width: 20)
            VStack(alignment: .leading, spacing: 3) {
                Text(text).font(.system(size: 13, weight: .medium))
                if let caption {
                    Text(caption).foregroundStyle(.secondary).font(.system(size: 11.5)).fixedSize(
                        horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 4)
            control()
        }.padding(.horizontal, 15).frame(minHeight: caption == nil ? 48 : 57)
    }
    private var display: some View {
        VStack(spacing: 13) {
            tile {
                row(
                    "rectangle.topthird.inset.filled", "右上角浮窗",
                    caption: model.prefs.locked
                        ? "常駐顯示輸入法與繁簡狀態。可在「浮窗外觀」解除鎖定。"
                        : "常駐顯示輸入法與繁簡狀態。拖曳浮窗可移動位置。"
                ) {
                    Toggle("右上角浮窗", isOn: $model.prefs.showHUD).labelsHidden()
                }
                rule
                row(
                    "character.cursor.ibeam", "文字游標提示",
                    caption: "跟隨文字游標。無法精確定位時會靠近文字或欄位邊緣。"
                ) {
                    Toggle("文字游標提示", isOn: $model.prefs.smartCaret).labelsHidden()
                }
                if model.prefs.smartCaret {
                    HStack(spacing: 12) {
                        Image(systemName: "lock.shield").symbolRenderingMode(.monochrome)
                            .font(.system(size: 16, weight: .medium)).foregroundColor(tint).frame(width: 20)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(model.caretTrusted ? "只有部分 App 沒有提示？" : "定位游標需要「輔助使用」權限").font(.system(size: 12, weight: .semibold))
                            Text(model.caretTrusted ? "到「輔助使用」查看本程式的詳細資訊，確認是否允許存取該 App。" : "請在「輔助使用」中開啟 あㄅA 輸入切換。")
                                .font(.system(size: 11.5)).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                        Button("開啟系統設定…") { model.openCaretAccess() }
                            .controlSize(.small)
                    }
                    .padding(.horizontal, 15).padding(.vertical, 12)
                    .background(tint.opacity(0.08))
                    .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 13, bottomTrailingRadius: 13))
                }
            }
            tile {
                row(
                    "menubar.rectangle", "在選單列顯示圖示",
                    caption: model.prefs.showHUD
                        ? "按一下「あ ㄅ A」可切換輸入法或開啟設定。"
                        : "關閉浮窗時會保留圖示，方便你隨時開啟設定。"
                ) {
                    // Keep the user's tray preference when the hidden HUD forces the menu to stay visible.
                    Toggle("在選單列顯示圖示", isOn: model.prefs.showHUD ? $model.prefs.tray : .constant(true))
                        .labelsHidden().disabled(!model.prefs.showHUD)
                }
            }
            if model.prefs.smartCaret {
                HStack(spacing: 10) {
                    Text("游標提示預覽").font(.system(size: 12, weight: .medium))
                    Spacer()
                    ForEach(["A", "あ", "繁", "简"], id: \.self) { glyph in
                        Image(nsImage: CaretArt.image(glyph)).accessibilityLabel(glyph)
                    }
                }.padding(.horizontal, 15).padding(.vertical, 4).foregroundStyle(.secondary)
            }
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
            Text("點左側換輸入法，點右側設定或切換小麥繁簡。右鍵開啟選單。")
                .font(.system(size: 12)).foregroundStyle(.secondary).frame(
                    maxWidth: .infinity, alignment: .leading
                ).padding(.horizontal, 3)
        }
    }
    private var controls: some View {
        VStack(spacing: 12) {
            tile {
                row("arrow.triangle.2.circlepath", "點左側循環切換", caption: "關閉後改為展開輸入法選單。") {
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
                rule
                row("power", "登入時啟動") {
                    Toggle("登入時啟動", isOn: Binding(get: { model.login }, set: { model.setLogin($0) }))
                        .labelsHidden()
                }
                if let error = model.loginNotice {
                    Text(error).font(.system(size: 11)).foregroundStyle(.orange).padding(.bottom, 7)
                }
            }
            tile {
                row("globe", "Fn 數字快捷鍵") {
                    Toggle(
                        "Fn 數字快捷鍵", isOn: Binding(get: { model.prefs.directKeys }, set: { model.setDirect($0) })
                    ).labelsHidden()
                }
                HStack(spacing: 0) {
                    ForEach(0..<4, id: \.self) { i in
                        if i > 0 { Divider().frame(height: 24) }
                        HStack(spacing: 5) {
                            Text("Fn + " + String(i + 1)).font(
                                .system(size: 11.5, weight: .semibold, design: .rounded)
                            ).padding(.horizontal, 6).padding(.vertical, 4).background(
                                .quaternary, in: RoundedRectangle(cornerRadius: 6))
                            Text(["A", "あ", "繁", "簡"][i]).font(.system(size: 14, weight: .semibold))
                        }.frame(maxWidth: .infinity).opacity(model.keyAvailable(i + 1) ? 1 : 0.38)
                    }
                }.opacity(model.prefs.directKeys ? 1 : 0.45).padding(.bottom, 13)
            }
            Text(
                model.keyNotice
                    ?? (model.keyAvailable(3) ? "Fn + 3、Fn + 4 會直接切到小麥注音，並指定繁體或簡體。" : "灰色按鍵尚未啟用。可在「小麥與隱私」設定繁簡切換。")
            )
            .font(.system(size: 12)).foregroundStyle(model.keyNotice == nil ? Color.secondary : Color.orange)
            .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 3)
        }
    }
    private var integration: some View {
        VStack(alignment: .leading, spacing: 13) {
            tile {
                row("character.bubble", "小麥繁簡", caption: "允許讀取、切換小麥注音的繁簡設定。") {
                    Toggle("小麥繁簡", isOn: Binding(get: { model.prefs.mcIntegration }, set: model.setIntegration))
                        .labelsHidden()
                        .disabled(!model.hasMc && !model.prefs.mcIntegration)
                }
                rule
                Text(
                    !model.hasMc
                        ? "目前沒有小麥注音來源。你仍可在浮窗查看和切換其他輸入法。"
                        : model.prefs.mcIntegration && model.info.simplified == nil
                            ? "尚未讀到繁簡設定。請先在小麥注音的選單切換一次繁簡，再回來查看。"
                            : "開啟後，右側會顯示「繁」或「简」。點一下即可切換，Fn + 3 指定繁體，Fn + 4 指定簡體。"
                )
                .font(.system(size: 12)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
            }
            tile {
                VStack(alignment: .leading, spacing: 8) {
                    Label("隱私政策", systemImage: "hand.raised").font(.system(size: 14, weight: .semibold))
                    Text("游標定位在本機完成，不讀取輸入內容。檢查更新時會連線至 GitHub。")
                        .fixedSize(horizontal: false, vertical: true)
                    Text("開啟後會定期讀取小麥的繁簡設定，點擊繁簡或按 Fn + 3、4 才會寫入。關閉後停止讀寫，保留小麥最後的狀態。")
                        .fixedSize(horizontal: false, vertical: true)
                    if let policy = Bundle.main.url(
                        forResource: "privacy", withExtension: "html", subdirectory: "docs")
                    {
                        Button("閱讀完整隱私政策") { NSWorkspace.shared.open(policy) }.buttonStyle(.link)
                    }
                }.font(.system(size: 12)).lineSpacing(2)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(15)
            }
            Text("依小麥注音 3.1.1 設計，其他版本的相容性可能有所不同。")
                .font(.system(size: 12)).foregroundStyle(.secondary).padding(.horizontal, 3)
        }
    }
    var body: some View {
        VStack(spacing: 14) {
            header
            preview
            Picker("設定", selection: $model.settingsPage) {
                Text("顯示方式").tag(3)
                Text("浮窗外觀").tag(0)
                Text("切換與啟動").tag(1)
                Text("小麥與隱私").tag(2)
            }.labelsHidden().pickerStyle(.segmented).frame(width: 426).padding(.vertical, 1)
            if model.settingsPage == 3 {
                display
            } else if model.settingsPage == 0 {
                appearance
            } else if model.settingsPage == 1 {
                controls
            } else {
                integration
            }
            Spacer(minLength: 0)
        }
        .toggleStyle(.switch).controlSize(.regular).tint(tint)
        .padding(.horizontal, 22).padding(.top, 15).padding(.bottom, 16)
        .frame(width: 492, height: 584, alignment: .top)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

final class SettingsWindow: NSWindowController {
    init(_ model: AppModel, page: Int = 3) {
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 492, height: 584),
            styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        win.title = "あㄅA 輸入切換 設定"
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent = true
        win.isReleasedWhenClosed = false
        win.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        model.settingsPage = page
        win.contentView = NSHostingView(rootView: SettingsView(model: model))
        win.center()
        super.init(window: win)
    }
    required init?(coder: NSCoder) { fatalError() }
    func present() {
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}
