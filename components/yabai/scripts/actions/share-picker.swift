// 在鼠标位置弹出系统共享面板（隔空投送、微信、邮件……），共享给定的文件。
// 用法：share-picker <文件…>。由 share.sh 编译和调用；选完一项发出去、或点空白处取消，就退出。
import AppKit

let urls = CommandLine.arguments.dropFirst().map { URL(fileURLWithPath: $0) }.filter { FileManager.default.fileExists(atPath: $0.path) }
guard !urls.isEmpty else { exit(1) }

final class Delegate: NSObject, NSSharingServicePickerDelegate, NSSharingServiceDelegate {
    func sharingServicePicker(_ picker: NSSharingServicePicker, delegateFor service: NSSharingService) -> NSSharingServiceDelegate? { self }
    // 没选（点了空白处）就退；选了一项，等它发完或失败再退（隔空投送、邮件的窗口要留着）。
    func sharingServicePicker(_ picker: NSSharingServicePicker, didChoose service: NSSharingService?) {
        if service == nil { quitSoon() }
    }
    func sharingService(_ s: NSSharingService, didShareItems items: [Any]) { quitSoon() }
    func sharingService(_ s: NSSharingService, didFailToShareItems items: [Any], error: Error) { quitSoon() }
    func quitSoon() { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { NSApp.terminate(nil) } }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = Delegate()

// 面板要锚在一个视图上：在鼠标处放一个 1×1 的透明窗口。
let mouse = NSEvent.mouseLocation
let window = NSPanel(contentRect: NSRect(x: mouse.x, y: mouse.y, width: 1, height: 1), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
window.isOpaque = false
window.backgroundColor = .clear
window.level = .popUpMenu
window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
window.orderFrontRegardless()

let picker = NSSharingServicePicker(items: urls)
picker.delegate = delegate
DispatchQueue.main.async {
    app.activate(ignoringOtherApps: true)
    picker.show(relativeTo: window.contentView!.bounds, of: window.contentView!, preferredEdge: .minY)
}
// 兜底：10 分钟后不管怎样都退出，不留后台进程。
DispatchQueue.main.asyncAfter(deadline: .now() + 600) { app.terminate(nil) }
app.run()
