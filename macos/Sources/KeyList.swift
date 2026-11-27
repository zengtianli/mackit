import AppKit
import SwiftUI

// 快捷键页的行（方案 handoffs/owner-standard-20261127.md 第 7 条里根 6 那部分；第 6 条“照苹果系统 App 的直觉来”）。
// 清单是共享 BatchList 不带方框的那种（style: .rows(multiple: false)），按键到动作只走共享的 BatchCursor.press，
// 产品只给下面这一组 BatchHandlers（窗口里和 --ui-self-test 用的是同一组）：
//   点一行 / ↑↓ / Home End   选中、走（照访达）
//   回车、双击                在配置文件页打开它所在的文件（引擎的文件清单里有这个文件时）；不在清单里的本机文件在访达里显示
//   ⌘C                       拷贝这一行的按键
//   右键                     拷贝按键、拷贝说明 | 在配置文件里打开、在 Finder 显示、在 GitHub 看（做不了的项置灰）
// 不接的：空格、⌘A、⌫ / ⌘⌫、Esc、打字跳行——交回窗口（这一轮没排，见交接）。
// 文本框（本页搜索框）有焦点时这些键一个都不到这里：清单只在自己有键盘时收键，行里的字也不再是可选中的字。
// 行在文件清单里不在、要不要跳到窗口页定位那一条、打开后把这个键填进查找条，是方案第 11 条，要引擎先给定位，这一轮不做。

enum KeyRowAction: String, CaseIterable {
    case copyKey = "copy-key", copyDescription = "copy-description", openFile = "open-file", reveal, github
}

extension AppModel {
    /// 清单上从上到下的行（就是现在筛出来的那些）。
    func keyGroups(_ rows: [KeyBinding]) -> [BatchGroup] { [BatchGroup.flat(rows.map(\.id), id: "keys")] }

    /// 这一行所在的、配置文件页能打开的那个文件：来源路径和引擎文件清单里的路径一字不差才算（不猜）。
    func keyFile(_ key: KeyBinding) -> ConfigFile? {
        guard let path = keySourcePath(key) else { return nil }
        return snapshot?.files.first { $0.path == path }
    }
    /// 来源是本机路径时的绝对路径：components/… 在配置源里，~ 和 / 开头的照写。别的（“Sift 用户设置”这类）不是文件。
    func keySourcePath(_ key: KeyBinding) -> String? {
        let source = key.source
        if source.hasPrefix("components/"), let root = snapshot?.sourceRoot { return root + "/" + source }
        if source.hasPrefix("~/") { return client.home + source.dropFirst() }
        if source.hasPrefix("/") { return source }
        return nil
    }
    /// 在 Finder 显示：本机真有这个文件才给。
    func keyRevealPath(_ key: KeyBinding) -> String? {
        keySourcePath(key).flatMap { FileManager.default.fileExists(atPath: $0) ? $0 : nil }
    }
    /// 公开仓里的同一个文件（只有 components/ 下的才在公开仓里）。
    func keyWebURL(_ key: KeyBinding) -> String? {
        key.source.hasPrefix("components/") ? "https://github.com/zengtianli/mackit/blob/main/" + key.source : nil
    }

    /// 回车、双击：在配置文件页打开它所在的文件；不在文件清单里的本机文件在访达里显示；都不是就不做事。
    func openKey(_ id: String) {
        guard !busy, let key = keyIndex[id] else { return }
        if let file = keyFile(key) { openConfigFile(file.id) }
        else if let path = keyRevealPath(key) { reveal(path) }
    }

    /// 去配置文件页打开这个文件。那页有没保存的修改、又是别的文件时，不丢修改：只过去，说一句。
    func openConfigFile(_ id: String) {
        guard !busy else { return }
        if dirty, fileID != id {
            page = .files
            message = L10n.text("配置文件页还有未保存修改，先保存或放弃，再打开别的文件。")
            return
        }
        page = .files
        if fileID == id, file != nil { return }
        fileID = id
        readFile()
    }

    /// ⌘C：拷贝选中那一行的按键（一行一个）。
    func copyKeys(_ ids: [String]) {
        let text = ids.compactMap { keyIndex[$0]?.key }.joined(separator: "\n")
        guard !text.isEmpty else { return }
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    /// 右键菜单：这一行本来就能做的事；做不了的置灰（不是文件的没有“在 Finder 显示”，不在公开仓里的没有“在 GitHub 看”）。
    func keyMenu(_ ids: [String]) -> [BatchAction] {
        guard let key = ids.first.flatMap({ keyIndex[$0] }) else { return [] }
        return keyMenu(for: key)
    }
    func keyMenu(for key: KeyBinding) -> [BatchAction] {
        [
            BatchAction(id: KeyRowAction.copyKey.rawValue, title: L10n.text("拷贝按键")),
            BatchAction(id: KeyRowAction.copyDescription.rawValue, title: L10n.text("拷贝说明")),
            BatchAction(id: KeyRowAction.openFile.rawValue, title: L10n.text("在配置文件里打开"), lead: "open", disabled: keyFile(key) == nil || busy),
            BatchAction(id: KeyRowAction.reveal.rawValue, title: L10n.text("在 Finder 显示"), disabled: keyRevealPath(key) == nil),
            BatchAction(id: KeyRowAction.github.rawValue, title: L10n.text("在 GitHub 看"), disabled: keyWebURL(key) == nil),
        ]
    }
    func runKeyMenu(_ action: BatchAction, _ ids: [String]) {
        guard !action.disabled, let id = ids.first, let key = keyIndex[id], let kind = KeyRowAction(rawValue: action.id) else { return }
        switch kind {
        case .copyKey: copyKeys(ids)
        case .copyDescription:
            let text = ids.compactMap { keyIndex[$0].map { L10n.text($0.description) } }.joined(separator: "\n")
            pasteboard.clearContents(); pasteboard.setString(text, forType: .string)
        case .openFile: if let file = keyFile(key) { openConfigFile(file.id) }
        case .reveal: if let path = keyRevealPath(key) { reveal(path) }
        case .github: if let url = keyWebURL(key) { open(url) }
        }
    }

    /// 清单上的键、点按交给产品的那一组（窗口里的 BatchList 和自检喂键用的是这同一组）。
    var keyHandlers: BatchHandlers {
        var handlers = BatchHandlers()
        handlers.open = { [weak self] id in self?.openKey(id) }
        handlers.copy = { [weak self] ids in self?.copyKeys(ids) }
        handlers.menu = { [weak self] ids in self?.keyMenu(ids) ?? [] }
        handlers.onMenu = { [weak self] action, ids in self?.runKeyMenu(action, ids) }
        return handlers
    }
}

/// 快捷键页的清单：一行一个键（按键｜说明 / 组件 · 模式 / 来源），选中是淡色整块、不描边。
struct KeyListView: View {
    @EnvironmentObject var model: AppModel
    let rows: [KeyBinding]

    var body: some View {
        let handlers = model.keyHandlers
        BatchList(groups: model.keyGroups(rows), selection: model.keySelection, focus: $model.keyFocus, open: .constant([]),
                  onOpen: handlers.open, onCopy: handlers.copy, scrollKey: "keys", style: .rows(multiple: false),
                  menu: handlers.menu, onMenu: handlers.onMenu) { id in
            if let key = model.keyIndex[id] { row(key) }
        }
    }

    private func row(_ key: KeyBinding) -> some View {
        HStack(alignment: .top, spacing: 16) {
            Text(key.key).font(.system(.body, design: .monospaced).bold()).frame(width: 150, alignment: .leading)
            VStack(alignment: .leading, spacing: 3) {
                Text(L10n.text(key.description))
                Text("\(key.component) · \(key.mode)").font(.caption).foregroundStyle(.secondary)
                Text(key.source).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 6).padding(.vertical, 3)
        .help(model.keyFile(key) != nil ? L10n.text("在配置文件里打开") : "")
    }
}
