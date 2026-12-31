import AppKit
import SwiftUI

/// Shared by the system input menu and the floating switcher.
@MainActor enum XiaoGuAbout {
    private static var window: NSWindow?

    static func show() {
        if window == nil {
            let panel = NSWindow(
                contentRect: .zero, styleMask: [.titled, .closable],
                backing: .buffered, defer: false)
            panel.title = "關於小古注音"
            panel.isReleasedWhenClosed = false
            let content = NSHostingView(rootView: AboutContent())
            panel.contentView = content
            panel.setContentSize(content.fittingSize)
            panel.center()
            window = panel
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

private struct AboutContent: View {
    @State private var showingLicenses = false
    private let upstream = URL(string: "https://github.com/openvanilla/McBopomofo")!
    private let project = URL(string: "https://github.com/Jerming/guBopomofo")!
    private let sponsor = URL(string: "https://jp.candyhouse.co")!

    private var version: String {
        let info = Bundle.main.infoDictionary
        let release = info?["CFBundleShortVersionString"] as? String ?? ""
        let build = info?["CFBundleVersion"] as? String ?? ""
        return "版本 " + release + "（" + build + "）"
    }

    private func feature(_ icon: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: icon).foregroundStyle(.indigo).frame(width: 21)
                .accessibilityHidden(true)
            Text(title).fontWeight(.medium).frame(width: 64, alignment: .leading)
            Text(detail).foregroundStyle(.secondary)
        }
        .font(.system(size: 13))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                Image(nsImage: NSApp.applicationIconImage).resizable()
                    .frame(width: 52, height: 52).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .firstTextBaseline, spacing: 9) {
                        Text("小古注音").font(.system(size: 21, weight: .semibold))
                        Text(version).font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                    Link(destination: sponsor) {
                        HStack(spacing: 4) {
                            Text(verbatim: "Sponsored by CANDY HOUSE")
                            Image(systemName: "arrow.up.right").imageScale(.small).accessibilityHidden(true)
                        }
                    }
                    .font(.system(size: 12, weight: .medium))
                    .help(sponsor.absoluteString)
                }
                Spacer()
                Link("小古注音原始碼", destination: project).font(.system(size: 12))
            }
            VStack(alignment: .leading, spacing: 9) {
                Text("謝謝小麥注音").font(.system(size: 19, weight: .semibold))
                Text("小古注音沿用小麥注音的引擎、選字邏輯與詞庫。感謝小麥注音團隊，以及每一位補充詞彙、校訂讀音、回報問題的朋友。你們多年的投入，讓我們能在 Mac 上用熟悉的注音寫中文。")
                Link("認識小麥注音（McBopomofo） ↗", destination: upstream)
                    .font(.system(size: 12, weight: .medium))
            }
            .padding(17)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.indigo.opacity(0.085), in: RoundedRectangle(cornerRadius: 13))
            VStack(alignment: .leading, spacing: 8) {
                Text("我們的承諾").font(.system(size: 15, weight: .semibold))
                Text("小古注音是獨立的開源專案。我們用 AI 協助開發與維護，接續小麥注音對台灣中文社群的貢獻。作為回饋，我們寫的程式碼也採用 MIT 授權。")
                Text("我們會每天檢查小麥注音的更新，一有變動就著手整合，測試通過後便併入小古注音。")
            }
            VStack(alignment: .leading, spacing: 9) {
                Text("小古注音新增的功能").font(.system(size: 15, weight: .semibold))
                feature("keyboard", "一鍵切換", "Fn + 1 英文、2 日文、3 繁體、4 簡體。")
                feature("character.bubble", "繁簡切換", "浮窗常駐顯示繁簡，點一下就能切換輸出。")
                feature("text.cursor", "游標提示", "在輸入位置看見目前的輸入法，綠點表示 Caps Lock 已開啟。")
            }
            Divider()
            HStack {
                Text("誤打辨識在 Mac 上執行，打字內容不會傳給雲端 AI。")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                Spacer()
                Button("授權與致謝…") { showingLicenses = true }.controlSize(.small)
            }
        }
        .font(.system(size: 13.5)).lineSpacing(3)
        .padding(.horizontal, 25).padding(.vertical, 21)
        .frame(width: 550).fixedSize(horizontal: false, vertical: true)
        .sheet(isPresented: $showingLicenses) { LicenseSheet() }
    }
}

private struct LicenseSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var current = "McBopomofo"
    private var notices: [String] {
        let files = Bundle.main.urls(forResourcesWithExtension: "txt", subdirectory: "Notices") ?? []
        return files.map { $0.deletingPathExtension().lastPathComponent }.sorted()
    }
    private func label(_ name: String) -> String {
        switch name {
        case "McBopomofo": return "小麥注音 · MIT"
        case "XiaoGu": return "小古注音 · MIT"
        case "Acknowledgements": return "小麥注音的致謝"
        default: return name
        }
    }
    private var contents: String {
        guard let url = Bundle.main.url(forResource: current, withExtension: "txt", subdirectory: "Notices"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return "無法載入授權檔案。" }
        return text
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Picker("授權與致謝", selection: $current) {
                ForEach(notices, id: \.self) { name in Text(label(name)).tag(name) }
            }
            ScrollView {
                Text(verbatim: contents).font(.system(size: 12.5)).lineSpacing(3)
                    .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            }.id(current)
            HStack {
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }.padding(22).frame(width: 510, height: 465)
    }
}
