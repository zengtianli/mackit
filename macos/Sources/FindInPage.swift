import AppKit
import SwiftUI

// ⌘F 在当前这一页找，不换页（~/Apps/docs/owner-standard.md 第 6 条；方案 handoffs/owner-standard-20261127.md 第 1 条）。
// 菜单和键是共享的 PageFindCommands（编辑菜单：查找… ⌘F、查找下一个 ⌘G、查找上一个 ⇧⌘G、全部里查找… ⌥⌘F），
// 这里只定每一页“找的是谁”：
//   快捷键、应用设置   本页的搜索框接键盘（这两页本来就是边打边筛）
//   配置文件           编辑器自己的系统查找条（NSTextView.usesFindBar；焦点在编辑器里时共享菜单直接转给它）
//   窗口               共享查找条，在 19 项设置、热键、应用规则里逐处跳（PageFindRows）
//   安装配置、检查与恢复  没有可找的：菜单变灰
// ⌥⌘F 是“找全部”，在 MacKit 里就是搜快捷键：去快捷键页、光标进搜索框。

/// 这一页的 ⌘F 交给页面自己的东西（本页搜索框、编辑器的系统查找条），不开共享查找条。
/// PageFindModel.begin 先把查找条标成开着、再同步问目标；这里办完就把它关上，所以共享查找条一下都不画。
final class PageFindHandoff: PageFindTarget {
    weak var model: PageFindModel?
    private let run: () -> Void
    init(model: PageFindModel, run: @escaping () -> Void) { self.model = model; self.run = run }

    func pageFind(_ query: String, direction: Int, done: @escaping (Int, Int) -> Void) {
        defer { done(0, 0) }
        // 查找条关着时来的是“清掉高亮”（end 里那一下）：这里没有高亮要清
        guard let model, model.active else { return }
        run()
        model.end()
    }
}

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

    /// 焦点不在编辑器里时按的 ⌘F / ⌘G / ⇧⌘G：编辑器接键盘，交给它自己的查找条。
    /// 共享 PageFind 只在编辑器本身有焦点时转交；焦点在系统查找条自己的输入框里时（刚按过 ⌘F 正在打字），⌘G 也会走到这里，
    /// 这时按的是哪个键就办哪件事（下一处 / 上一处），不是又开一遍查找条。
    func showEditorFindBar() {
        guard let view = editorView, let window = view.window else { return }
        let action = Self.findAction(NSApp.currentEvent)
        window.makeFirstResponder(view)
        _ = PageFind.forward(action, in: window)
    }
    /// 菜单是被哪个键按下的：⌘G 下一处、⇧⌘G 上一处，别的（⌘F、用鼠标点的菜单）是打开查找条。
    nonisolated static func findAction(_ event: NSEvent?) -> PageFindController.Action {
        guard let event, event.type == .keyDown, event.charactersIgnoringModifiers?.lowercased() == "g" else { return .show }
        let mods = event.modifierFlags.intersection([.command, .shift, .option, .control])
        return mods == [.command] ? .next : mods == [.command, .shift] ? .previous : .show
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
    func makeSearchHandoff() -> PageFindHandoff {
        PageFindHandoff(model: find) { [weak self] in MainActor.assumeIsolated { self?.focusSearch() } }
    }
    func makeEditorHandoff() -> PageFindHandoff {
        PageFindHandoff(model: find) { [weak self] in MainActor.assumeIsolated { self?.showEditorFindBar() } }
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
