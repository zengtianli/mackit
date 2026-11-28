import AppKit
import SwiftUI

// ⌘F 在当前这一页找，不换页（~/Apps/docs/owner-standard.md 第 6 条；方案 handoffs/owner-standard-20261127.md 第 1 条）。
// 菜单和键是共享的 PageFindCommands（编辑菜单：查找… ⌘F、查找下一个 ⌘G、查找上一个 ⇧⌘G、全部里查找… ⌥⌘F），
// 这里只定每一页“找的是谁”：
//   快捷键、应用设置   本页的搜索框接键盘（这两页本来就是边打边筛）：共享 PageFindHandover(field:)
//   配置文件           编辑器自己的系统查找条（NSTextView.usesFindBar）：共享 PageFindHandover(textView:)。焦点在编辑器里、
//                      或在它查找条的输入框里时，共享菜单直接转给它（⌘G 就是下一处，光标留在查找条里）
//   窗口               共享查找条，在 19 项设置、热键、应用规则里逐处跳（PageFindRows）
//   安装配置、检查与恢复  没有可找的：菜单变灰
// ⌥⌘F 是“找全部”，在 MacKit 里就是搜快捷键：去快捷键页、光标进搜索框。

extension AppModel {
    /// 页面、读到的文件、窗口设置变了就重定现在找的是谁；换了目标先收起上一页的查找条。
    func retargetFind() {
        let next: PageFindTarget?
        switch page {
        case .keys, .applications: next = searchHandoff
        case .files: next = file == nil ? nil : editorHandoff
        case .window: next = window == nil ? nil : windowFind
        case .install, .health: next = nil
        }
        guard next !== find.target else { return }
        find.end()
        find.target = next
        if next == nil { windowFindHit = nil }
    }

    /// ⌥⌘F：找全部，在 MacKit 里就是搜快捷键。
    func findAll() {
        find.end()
        page = .keys
        focusSearch()
    }

    // MARK: 窗口页

    /// 窗口页从上到下能找的项：19 项设置、热键、应用规则（id 也是页面上那一行的滚动 id）。
    func windowFindItems() -> [(id: String, text: String)] {
        guard let w = window else { return [] }
        var items: [(id: String, text: String)] = []
        for keys in WindowPage.settingKeys {
            for key in keys {
                guard let spec = w.settingSpecs.first(where: { $0.key == key }) else { continue }
                items.append(("setting.\(key)", [L10n.text(spec.label), spec.key, L10n.text(spec.help), windowDraft.settings[key] ?? ""].joined(separator: " ")))
            }
        }
        for row in windowDraft.hotkeys {
            let action = w.actions.first { $0.id == row.action }.map { L10n.text($0.label) } ?? ""
            items.append((row.uid.uuidString, [row.key, KeyCombo.display(row.key), action, row.command, row.note].joined(separator: " ")))
        }
        for rule in windowDraft.rules { items.append(("rule.\(rule.uid.uuidString)", rule.app)) }
        return items
    }
    func windowFindMatches(_ query: String) -> [String] {
        windowFindItems().filter { $0.text.localizedCaseInsensitiveContains(query) }.map(\.id)
    }
}

extension AppModel {
    /// 三个目标各做一次、一直用同一个（目标对象不变，PageFindModel 才知道“没换页”）。AppModel 里的 lazy var 调它们。
    /// 交给页面自己的那两个是共享 PageFindHandover（原版抽自本款原来的 PageFindHandoff）：共享查找条不开，菜单照样亮着。
    func makeSearchHandoff() -> PageFindHandover {
        PageFindHandover(field: { [weak self] in MainActor.assumeIsolated { self?.focusSearch() } })
    }
    /// 焦点在侧栏时按 ⌘F / ⌘G / ⇧⌘G：直接交给编辑器的系统查找条（performTextFinderAction），不把光标挪进编辑器。
    func makeEditorHandoff() -> PageFindHandover {
        PageFindHandover(textView: { [weak self] in MainActor.assumeIsolated { self?.editorView } })
    }
    func makeWindowFind() -> PageFindRows {
        final class Hits { var ids: [String] = [] }
        let hits = Hits()
        return PageFindRows(matches: { [weak self] query in
            MainActor.assumeIsolated { hits.ids = self?.windowFindMatches(query) ?? []; return hits.ids.count }
        }, show: { [weak self] index in
            MainActor.assumeIsolated { self?.windowFindHit = index >= 0 && index < hits.ids.count ? hits.ids[index] : nil }
        })
    }
}

/// 配置文件页的编辑器：系统文本视图，用它自己的查找条（⌘F 找、⌘G 下一处，⌥⌘F 仍是搜快捷键）。
/// 配置文件按原样写：不换弯引号、破折号，不自动纠错、不认链接。
struct ConfigEditor: NSViewRepresentable {
    @Binding var text: String
    var editable: Bool
    var adopt: (NSTextView) -> Void

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: ConfigEditor
        init(_ parent: ConfigEditor) { self.parent = parent }
        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            parent.text = view.string
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        guard let view = scroll.documentView as? NSTextView else { return scroll }
        view.isRichText = false
        view.importsGraphics = false
        view.allowsUndo = true
        view.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        view.textContainerInset = NSSize(width: 4, height: 6)
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.isContinuousSpellCheckingEnabled = false
        view.isAutomaticLinkDetectionEnabled = false
        view.usesFindBar = true
        view.isIncrementalSearchingEnabled = true
        view.string = text
        view.isEditable = editable
        view.delegate = context.coordinator
        view.setAccessibilityIdentifier("config-editor")
        adopt(view)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let view = scroll.documentView as? NSTextView else { return }
        if view.string != text {
            // 换了文件、放弃修改：整段换掉，旧的撤销步骤对不上新内容，一并清掉
            view.string = text
            view.undoManager?.removeAllActions(withTarget: view)
            if let storage = view.textStorage { view.undoManager?.removeAllActions(withTarget: storage) }
        }
        if view.isEditable != editable { view.isEditable = editable }
        adopt(view)
    }
}
