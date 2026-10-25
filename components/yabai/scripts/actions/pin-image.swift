// 把一张图钉在所有窗口上面：无边框浮窗，所有桌面都显示，不进程序坞。
// 拖动=移动，滚轮或触控板捏合=缩放，双击=关掉（点过之后 Esc/⌘W 也行），右键=复制、在访达中显示、关闭。
// 用法：pin-image <图片路径>。由 pin-screenshot.sh 编译和调用。
import AppKit

guard CommandLine.arguments.count > 1, let image = NSImage(contentsOfFile: CommandLine.arguments[1]) else { exit(1) }
let path = CommandLine.arguments[1]

final class PinPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

final class PinView: NSImageView {
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { NSApp.terminate(nil) }
        window?.performDrag(with: event)
    }

    override func keyDown(with event: NSEvent) {
        let closeKey = event.keyCode == 53 || (event.modifierFlags.contains(.command) && event.charactersIgnoringModifiers == "w")
        closeKey ? NSApp.terminate(nil) : super.keyDown(with: event)
    }

    override func scrollWheel(with event: NSEvent) { resize(by: 1 + event.scrollingDeltaY * 0.01) }
    override func magnify(with event: NSEvent) { resize(by: 1 + event.magnification) }

    // 缩放时左上角不动，宽高按原图比例。
    func resize(by factor: CGFloat) {
        guard let window = window, factor > 0 else { return }
        let old = window.frame
        let width = min(max(old.width * factor, 40), image!.size.width * 4)
        let height = width * image!.size.height / image!.size.width
        window.setFrame(NSRect(x: old.minX, y: old.maxY - height, width: width, height: height), display: true)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        menu.addItem(withTitle: "复制", action: #selector(copyImage), keyEquivalent: "").target = self
        menu.addItem(withTitle: "在访达中显示", action: #selector(reveal), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "关闭", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        return menu
    }

    @objc func copyImage() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([image!])
    }

    @objc func reveal() { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
}

// 记下截图前在用的 App，浮窗出来后把焦点还给它，不打断手上的输入。
let previous = NSWorkspace.shared.frontmostApplication
let app = NSApplication.shared
app.setActivationPolicy(.accessory)

// 框选松手时鼠标通常在选区右下角，把图贴回原来的位置；超出屏幕就挪进来。
let mouse = NSEvent.mouseLocation
let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main!
var frame = NSRect(x: mouse.x - image.size.width, y: mouse.y, width: image.size.width, height: image.size.height)
let visible = screen.visibleFrame
if frame.width > visible.width || frame.height > visible.height {
    let scale = min(visible.width / frame.width, visible.height / frame.height) * 0.8
    frame.size = NSSize(width: frame.width * scale, height: frame.height * scale)
}
frame.origin.x = min(max(frame.minX, visible.minX), visible.maxX - frame.width)
frame.origin.y = min(max(frame.minY, visible.minY), visible.maxY - frame.height)

let panel = PinPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
panel.level = .floating
panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
panel.hasShadow = true
panel.isMovableByWindowBackground = true

let view = PinView(frame: NSRect(origin: .zero, size: frame.size))
view.image = image
view.imageScaling = .scaleProportionallyUpOrDown
view.autoresizingMask = [.width, .height]
view.wantsLayer = true
view.layer?.borderWidth = 1
view.layer?.borderColor = NSColor.separatorColor.cgColor
panel.contentView = view
panel.orderFrontRegardless()
panel.makeFirstResponder(view)
DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { previous?.activate() }

app.run()
