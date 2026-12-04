import AppKit
import SwiftUI

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var model: AppModel?
    func applicationWillFinishLaunching(_ notification: Notification) {
        LaneSignal.enterQuietIfAsked()
    }

    func applicationShouldTerminate(_ sender:NSApplication) -> NSApplication.TerminateReply {
        if model?.busy == true {
            let alert=NSAlert(); alert.messageText=L10n.text("操作进行中"); alert.informativeText=L10n.text("请等当前操作完成后再退出，避免中断安装或恢复。"); alert.addButton(withTitle:L10n.text("继续等待")); alert.runModal()
            return .terminateCancel
        }
        if model?.dirty == true || model?.windowDirty == true {
            let alert=NSAlert(); alert.messageText=L10n.text("配置还有未保存修改"); alert.informativeText=L10n.text("退出后将丢弃编辑器中的修改，磁盘上的配置不会改变。"); alert.addButton(withTitle:L10n.text("返回编辑")); alert.addButton(withTitle:L10n.text("放弃并退出"))
            return alert.runModal() == .alertSecondButtonReturn ? .terminateNow : .terminateCancel
        }
        return .terminateNow
    }
}

struct MacKitApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var model: AppModel
    init() {
        let args=CommandLine.arguments
        let home: String
        if let i=args.firstIndex(of:"--demo-home"),args.count>i+1 { home=args[i+1] } else { home=NSHomeDirectory() }
        let model = AppModel(home:home, readOnly:LaneSignal.quiet)
        _model=StateObject(wrappedValue:model)
        if !model.demo && !model.readOnly {
            model.seedPortablePreferences()
            // The「设置…」window, re-reading after an import or a sync, and following `mackit config …`:
            // one factory (Lifecycle.swift) that the command line uses too.
            Lifecycle.installApp(model:model,store:Lifecycle.Store(defaults:Lifecycle.hostDefaults,home:URL(fileURLWithPath:home)))
        }
    }
    var body: some Scene {
        Window(L10n.text("MacKit · 配置助手"),id:"main") {
            ContentView().environmentObject(model)
                .onAppear {
                    delegate.model = model
                    LaneSignal.applyWindowFrame()
                }
                .onChange(of: initialPageLoaded, initial: true) { _, loaded in
                    if loaded && LaneSignal.quiet { LaneSignal.ready(String(describing: model.page)) }
                }
        }.defaultSize(width:1080,height:790).windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing:.newItem) { }
            CommandMenu("MacKit") {
                ForEach(Array(Page.allCases.enumerated()),id:\.offset) { index,page in
                    Button(L10n.text(page.rawValue)) { model.page=page }.keyboardShortcut(KeyEquivalent(Character(String(index+1))))
                }
                Divider()
                Button(L10n.text("打开在线手册")) { model.open("https://mackit.tianli.cyou/keys.html") }
            }
            // 编辑菜单：查找… ⌘F（当前这一页）、查找下一个 ⌘G、查找上一个 ⇧⌘G、全部里查找… ⌥⌘F（= 搜快捷键）。共享 PageFind，见 FindInPage.swift。
            PageFindCommands(model:model.find,searchAll:{ model.findAll() })
        }
    }

    private var initialPageLoaded: Bool {
        switch model.page {
        case .applications: model.applications != nil
        case .window: model.window != nil
        default: model.snapshot != nil
        }
    }
}
