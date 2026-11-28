import AppKit
import SwiftUI

/// `--ui-self-test` 里第 6 条（照苹果的直觉）那部分：把每个键喂给窗口里用的同一个分派（共享 BatchCursor.press + AppModel.keyHandlers，
/// 共享 PageFindModel.menu + 各页的目标），核对办了什么。不发真按键、不动鼠标、不碰本人的剪贴板（拷贝写进一个私有剪贴板），
/// 不开访达、不开浏览器（在 Finder 显示、打开网页记下来不办）。
@MainActor enum GestureSelfTest {
    static func wait(_ model: AppModel) async throws {
        for _ in 0..<600 {
            if !model.busy {
                if !model.error.isEmpty { throw EngineError.message(model.error) }
                return
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw EngineError.message("UI action timed out")
    }

    /// 快捷键页的清单：↑↓ Home End、点选、⌘C、回车 / 双击 / ⌘↓、右键菜单、没排的键交回窗口、有未保存修改时不丢。
    static func keys(_ model: AppModel) async throws -> [String: Bool] {
        var c: [String: Bool] = [:]
        let board = NSPasteboard(name: NSPasteboard.Name("cyou.tianli.mackit.self-test.\(UUID().uuidString)"))
        final class Log { var revealed: [String] = []; var opened: [URL] = [] }
        let log = Log()
        model.pasteboard = board
        model.revealHook = { log.revealed.append($0) }
        model.openHook = { log.opened.append($0) }
        defer { model.pasteboard = .general; model.revealHook = nil; model.openHook = nil; board.releaseGlobally() }

        model.page = .keys; model.query = ""; model.keyComponent = "all"
        let rows = model.filteredKeys, ids = rows.map(\.id)
        let groups = model.keyGroups(rows), selection = model.keySelection
        let style = BatchListStyle.rows(multiple: false)
        let handlers = model.keyHandlers
        var cursor = BatchCursor()
        selection.clear()
        func press(_ key: BatchKey) -> BatchKeyResult {
            let result = cursor.press(key, groups: groups, selection: selection, style: style, handlers: handlers)
            if case .run(let effect) = result { handlers.run(effect) }
            return result
        }
        func click(_ id: String) { cursor.click(id, rows: ids, selection: selection, style: style) }
        c["keys.list_rows"] = ids.count > 100 && Set(ids).count == ids.count && groups.count == 1 && groups[0].showsHeader == false
        guard ids.count > 2 else { return c }

        _ = press(.init(.down)); let first = cursor.focus == ids[0] && selection.picked == [ids[0]]
        _ = press(.init(.down)); let second = cursor.focus == ids[1] && selection.picked == [ids[1]]
        _ = press(.init(.up)); let back = cursor.focus == ids[0] && selection.picked == [ids[0]]
        c["keys.up_down_select"] = first && second && back
        _ = press(.init(.end)); let end = cursor.focus == ids.last
        _ = press(.init(.home)); let home = cursor.focus == ids[0]
        c["keys.home_end"] = end && home

        // 回车：在配置文件页打开它所在的文件（挑一个不是当前文件的）
        guard let target = rows.first(where: { model.keyFile($0) != nil && model.keyFile($0)?.id != model.fileID }),
              let targetFile = model.keyFile(target) else { c["keys.file_row_found"] = false; return c }
        click(target.id)
        c["keys.click_selects"] = selection.picked == [target.id] && cursor.focus == target.id
        c["keys.copy_key"] = press(.init(.text("c"), command: true)) == .run(.copy([target.id])) && board.string(forType: .string) == target.key
        c["keys.enter_opens_file"] = press(.init(.enter)) == .run(.open(target.id))
        try await wait(model)
        c["keys.enter_lands_on_files_page"] = model.page == .files && model.fileID == targetFile.id && model.file?.path == targetFile.path && !model.dirty
        model.page = .keys
        c["keys.enter_held_does_not_repeat"] = press(.init(.enter, isRepeat: true)) == .handled && model.page == .keys
        c["keys.command_down_opens"] = press(.init(.down, command: true)) == .run(.open(target.id)) && model.page == .files
        try await wait(model)
        model.page = .keys

        // 不在文件清单里的本机文件（窗口页生成的 skhdrc）：回车在访达里显示
        if let loose = rows.first(where: { model.keyFile($0) == nil && model.keyRevealPath($0) != nil }), let path = model.keyRevealPath(loose) {
            click(loose.id)
            c["keys.enter_reveals_unlisted_file"] = press(.init(.enter)) == .run(.open(loose.id)) && log.revealed.last == path && model.page == .keys
        } else { c["keys.enter_reveals_unlisted_file"] = false }

        // 这一轮没排的键：交回窗口，什么都不办
        click(target.id)
        let before = (model.page, board.changeCount, log.revealed.count, log.opened.count)
        let unbound: [BatchKey] = [.init(.space), .init(.text("a"), command: true), .init(.delete), .init(.delete, command: true),
                                   .init(.escape), .init(.text("j")), .init(.text("c"), command: true, shift: true), .init(.left), .init(.right)]
        c["keys.unbound_keys_pass_through"] = unbound.allSatisfy { press($0) == .ignored }
            && (model.page, board.changeCount, log.revealed.count, log.opened.count) == before && selection.picked == [target.id]

        // 右键菜单：作用到点的那行（点在别的行上就只是那一行）；每项办的事
        let menu = model.keyMenu([target.id])
        c["keys.menu_items"] = menu.map(\.id) == KeyRowAction.allCases.map(\.rawValue) && menu.allSatisfy { !$0.disabled } && menu[2].lead != nil
        c["keys.menu_targets_clicked_row"] = BatchCursor.menuTargets(ids[0], rows: ids, selection: selection) == [ids[0]]
            && BatchCursor.menuTargets(target.id, rows: ids, selection: selection) == [target.id]
        func run(_ action: KeyRowAction) { if let item = menu.first(where: { $0.id == action.rawValue }) { model.runKeyMenu(item, [target.id]) } }
        run(.copyDescription)
        let description = board.string(forType: .string) == L10n.text(target.description)
        run(.copyKey)
        let key = board.string(forType: .string) == target.key
        run(.github)
        let web = log.opened.last?.absoluteString == "https://github.com/zengtianli/mackit/blob/main/" + target.source
        run(.reveal)
        let shown = log.revealed.last == model.keySourcePath(target)
        c["keys.menu_actions"] = description && key && web && shown && model.page == .keys
        // 不是文件的来源（“Sift 用户设置”这类）：只能拷贝，别的置灰
        let loose = try JSONDecoder().decode(KeyBinding.self, from: Data(#"{"component":"sift","key":"⌘K","description":"打开搜索","mode":"app:Sift","source":"Sift 用户设置"}"#.utf8))
        let looseMenu = model.keyMenu(for: loose)
        c["keys.menu_greys_what_cannot_be_done"] = looseMenu.filter(\.disabled).map(\.id) == [KeyRowAction.openFile, .reveal, .github].map(\.rawValue)
            && model.keySourcePath(loose) == nil && model.keyWebURL(loose) == nil

        // 配置文件页有没保存的修改：回车只过去、说一句，不换文件、不丢修改
        guard let other = rows.first(where: { model.keyFile($0) != nil && model.keyFile($0)?.id != model.fileID }) else { c["keys.dirty_kept"] = false; return c }
        let open = model.fileID
        model.editor += "\n# unsaved self-test draft\n"
        click(other.id)
        _ = press(.init(.enter))
        c["keys.dirty_kept"] = model.page == .files && model.fileID == open && model.dirty && !model.message.isEmpty && !model.busy
        model.editor = model.file?.content ?? ""; model.message = ""
        // 引擎在忙：回车不办
        model.page = .keys; model.busy = true
        handlers.run(.open(other.id))
        c["keys.busy_ignores_open"] = model.page == .keys && model.fileID == open
        model.busy = false

        selection.clear(); model.keyFocus = nil
        return c
    }

    /// ⌘F 每页找的是谁：快捷键、应用设置 = 本页搜索框；配置文件 = 编辑器的系统查找条；窗口 = 共享查找条逐处跳；另两页变灰。⌥⌘F 去快捷键页。
    static func find(_ model: AppModel) -> [String: Bool] {
        var c: [String: Bool] = [:]
        let silent = PageFind.silent
        PageFind.silent = true
        defer { PageFind.silent = silent }
        let find = model.find
        model.page = .install; let install = !find.canFind
        model.page = .health; let health = !find.canFind
        c["find.grey_where_nothing_to_find"] = install && health && find.menu(.show, key: nil) == "page" && !find.active

        model.page = .keys
        var tick = model.searchFocusTick
        let keys = find.canFind && find.target === model.searchHandoff && find.menu(.show, key: nil) == "page" && !find.active && model.searchFocusTick == tick + 1
        tick = model.searchFocusTick
        let keysNext = find.menu(.next, key: nil) == "page" && !find.active && model.searchFocusTick == tick + 1 && model.page == .keys
        c["find.keys_page_focuses_its_search"] = keys && keysNext
        model.page = .applications
        tick = model.searchFocusTick
        c["find.applications_page_focuses_its_search"] = find.canFind && find.menu(.show, key: nil) == "page" && !find.active
            && model.searchFocusTick == tick + 1 && model.page == .applications
        model.page = .health
        tick = model.searchFocusTick
        model.findAll()
        c["find.find_all_is_the_keys_search"] = model.page == .keys && model.searchFocusTick == tick + 1 && !find.active

        model.page = .files
        let saved = model.file
        let withFile = saved != nil && find.canFind && find.target === model.editorHandoff
        model.file = nil
        let noFile = !find.canFind
        model.file = saved
        c["find.files_page_needs_an_open_file"] = withFile && noFile && find.canFind

        model.page = .window
        guard let w = model.window, let hotkey = model.windowDraft.hotkeys.first(where: { !$0.key.isEmpty }) else { c["find.window_rows"] = false; return c }
        c["find.window_page_has_find"] = find.canFind && find.target === model.windowFind
        let wanted = model.windowFindMatches(hotkey.key)
        find.text = hotkey.key
        let opened = find.menu(.show, key: nil) == "page" && find.active && find.total == wanted.count && wanted.contains(hotkey.uid.uuidString)
            && model.windowFindHit == wanted.first
        _ = find.menu(.next, key: nil)
        let next = model.windowFindHit == wanted[wanted.count > 1 ? 1 : 0] && find.current == (wanted.count > 1 ? 2 : 1)
        _ = find.menu(.previous, key: nil)
        let previous = model.windowFindHit == wanted.first && find.current == 1
        c["find.window_hotkeys_step"] = opened && next && previous
        if let gap = w.settingSpecs.first(where: { $0.key == "window_gap" }) {
            find.text = L10n.text(gap.label); find.textChanged()
            c["find.window_settings_found"] = model.windowFind === find.target && model.windowFindHit == model.windowFindMatches(L10n.text(gap.label)).first
                && model.windowFindMatches(L10n.text(gap.label)).contains("setting.window_gap")
        } else { c["find.window_settings_found"] = false }
        find.text = "__no_such_mackit_entry__"; find.textChanged()
        c["find.window_none"] = find.total == 0 && find.status == PageFindText.none && model.windowFindHit == nil
        find.text = hotkey.key; find.textChanged()
        let lit = model.windowFindHit != nil
        find.end()
        c["find.window_end_clears"] = lit && !find.active && model.windowFindHit == nil
        find.begin()
        let openAgain = find.active && model.windowFindHit != nil
        model.page = .keys
        c["find.page_change_closes_bar"] = openAgain && !find.active && model.windowFindHit == nil && find.target === model.searchHandoff
        find.text = ""
        return c
    }

    /// 配置文件页的编辑器（窗口里真画出来的那个）：系统查找条的设置、打字回到模型、焦点在编辑器或它查找条的输入框里转给它、不在时交接过去。
    static func editor(_ model: AppModel, window: NSWindow) async throws -> [String: Bool] {
        var c: [String: Bool] = [:]
        let silent = PageFind.silent
        PageFind.silent = true
        defer { PageFind.silent = silent }
        model.page = .files
        try await Task.sleep(for: .milliseconds(150))
        window.contentView?.layoutSubtreeIfNeeded()
        guard let view = model.editorView, view.window === window, let scroll = view.enclosingScrollView else { c["editor.mounted"] = false; return c }
        c["editor.mounted"] = view.string == model.editor && !model.editor.isEmpty
        c["editor.system_find_bar"] = view.usesFindBar && view.isIncrementalSearchingEnabled && view.allowsUndo && !view.isRichText
            && !view.isAutomaticQuoteSubstitutionEnabled && !view.isAutomaticDashSubstitutionEnabled && !view.isAutomaticSpellingCorrectionEnabled
        view.setSelectedRange(NSRange(location: 0, length: 0))
        view.insertText("x", replacementRange: NSRange(location: 0, length: 0))
        c["editor.typing_reaches_model"] = model.dirty && model.editor.hasPrefix("x") && model.editor == view.string
        // 真窗口里打字和点“放弃未保存修改”之间总会重画一遍；离屏窗口照截图那样排版、画一遍
        func render() async throws {
            try await Task.sleep(for: .milliseconds(100))
            window.contentView?.layoutSubtreeIfNeeded(); window.contentView?.displayIfNeeded()
        }
        try await render()
        model.editor = model.file?.content ?? ""
        for _ in 0..<10 where view.string != model.editor { try await render() }
        c["editor.discard_reaches_view"] = view.string == model.editor && !model.dirty

        let find = model.find
        window.makeFirstResponder(view)
        let focused = window.firstResponder === view
        let handed = find.menu(.show, key: window) == "system" && !find.active
        let shown = scroll.isFindBarVisible
        c["editor.focused_find_goes_to_system_bar"] = focused && handed && shown
        // 打开后光标在系统查找条自己的输入框里（刚按过 ⌘F 正在打字）：共享 PageFind.systemFinder 认得这个输入框（2026-11-28 起），
        // ⌘G / ⇧⌘G 直接转给编辑器的查找条找下一处 / 上一处——光标留在查找条里、不挪进编辑器（挪进去再打字会盖掉选中的那一处），
        // 共享查找条不开，编辑器的字不变。不往查找条里打字：系统查找条的词进的是各 App 共用的查找剪贴板，自检不改它。
        func inBar() -> Bool { window.firstResponder !== view && PageFind.systemFinder(in: window) === view }
        let text = view.string
        let barFocused = inBar()
        let barNext = find.menu(.next, key: window) == "system" && inBar()
        let barPrevious = find.menu(.previous, key: window) == "system" && inBar()
        c["editor.find_next_in_bar_stays_in_bar"] = barFocused && barNext && barPrevious && !find.active && scroll.isFindBarVisible && view.string == text
        window.makeFirstResponder(view)
        let next = find.menu(.next, key: window) == "system" && !find.active && window.firstResponder === view
        c["editor.find_next_in_bar_and_in_editor"] = barNext && next
        // 焦点在侧栏（不在编辑器、也不在它的查找条里）：⌘F 由本页的 PageFindHandover(textView:) 开编辑器的查找条，不把光标挪进编辑器
        scroll.isFindBarVisible = false
        window.makeFirstResponder(nil)
        let away = !(window.firstResponder is NSTextView)
        let page = find.menu(.show, key: window) == "page"
        c["editor.unfocused_find_hands_over"] = away && page && !find.active && scroll.isFindBarVisible
            && find.target === model.editorHandoff && window.firstResponder !== view
        // 焦点在侧栏时按 ⌘G：同样交给编辑器的查找条找下一处，光标不挪进编辑器（本款原来那份先把光标挪进去再转交）
        window.makeFirstResponder(nil)
        c["editor.unfocused_find_next_keeps_focus"] = find.menu(.next, key: window) == "page" && !find.active && window.firstResponder !== view
        scroll.isFindBarVisible = false
        window.makeFirstResponder(nil)
        return c
    }
}
