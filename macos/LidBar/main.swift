// MacKit Lid: a menu bar icon for "does closing the lid put this Mac to sleep" (pmset disablesleep).
// Cup = keeps running with the lid closed; moon = sleeps when it closes (the macOS default). Click to switch.
//
// Reads pmset -g and IOKit's power sources itself. Switching goes through the App's own engine
// (`mackit lid on|off --json`, Contents/Resources/core/bin/mackit) so the icon, the window and an agent share one path.
// No polling. `mackit lid on|off` and the ⌃⌥⌘L script post the Darwin notification cyou.tianli.mackit.lid after a
// switch, so the icon changes at once. powerd writes /Library/Preferences/com.apple.PowerManagement.plist late and
// not after every change, so the FSEvents watch there only catches other tools, seconds later; wake and opening
// the menu read pmset again.
// Started at login by the LaunchAgent `mackit lid menubar on` writes. Quits by itself on a Mac without a battery.
//   MacKitLid --print-state   one JSON line (awake, power, percent, language, engine) and exit; no icon
import AppKit
import CoreServices
import IOKit.ps
import notify
import os

private let log = Logger(subsystem: "cyou.tianli.mackit.lid", category: "lid")

/// Follows MacKit's own language choice (its AppleLanguages; "follow system" falls through to the system list).
private let chinese: Bool = {
    let mackit = UserDefaults(suiteName: "cyou.tianli.mackit")?.stringArray(forKey: "AppleLanguages")
    return (mackit?.first ?? Locale.preferredLanguages.first ?? "en").hasPrefix("zh")
}()
private func L(_ zh: String, _ en: String) -> String { chinese ? zh : en }

struct Power { var ac: Bool; var percent: Int? }

func readPower() -> Power {
    let info = IOPSCopyPowerSourcesInfo().takeRetainedValue()
    let providing = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String?
    var percent: Int?
    for source in IOPSCopyPowerSourcesList(info).takeRetainedValue() as [CFTypeRef] {
        guard let d = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
              d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
              let current = d[kIOPSCurrentCapacityKey] as? Int, let max = d[kIOPSMaxCapacityKey] as? Int, max > 0
        else { continue }
        percent = current * 100 / max
    }
    return Power(ac: providing == kIOPMACPowerKey, percent: percent)
}

@discardableResult
func run(_ path: String, _ args: [String]) -> (status: Int32, out: String) {
    let p = Process(), pipe = Pipe()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = args
    p.standardOutput = pipe
    p.standardError = pipe
    do { try p.run() } catch { return (-1, error.localizedDescription) }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return (p.terminationStatus, String(decoding: data, as: UTF8.self))
}

func lidAwake() -> Bool {
    run("/usr/bin/pmset", ["-g"]).out.range(of: #"SleepDisabled\s+1"#, options: .regularExpression) != nil
}

/// MacKit.app/Contents/Helpers/MacKit Lid.app → MacKit.app/Contents/Resources/core/bin/mackit
let engine = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("Resources/core/bin/mackit").path

final class LidBar: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var item: NSStatusItem!
    private var stream: FSEventStreamRef?
    private var switching = false
    private var notifyToken: Int32 = 0

    func applicationDidFinishLaunching(_ note: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        watch()
        notify_register_dispatch("cyou.tianli.mackit.lid", &notifyToken, .main) { [weak self] _ in self?.refresh("notify") }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in self?.refresh("wake") }
        refresh("launch")
    }

    @discardableResult
    func refresh(_ reason: String) -> Bool {
        let awake = lidAwake()
        let image = NSImage(systemSymbolName: awake ? "cup.and.saucer.fill" : "moon.zzz",
                            accessibilityDescription: awake ? L("合盖不睡眠", "Awake with lid closed") : L("合盖睡眠", "Sleeps when closed"))
        image?.isTemplate = true
        item.button?.image = image
        item.button?.toolTip = awake ? L("合盖不睡眠：盖上继续运行", "Keeps running with the lid closed")
                                     : L("合盖会睡眠（系统默认）", "Sleeps when the lid closes (macOS default)")
        log.info("refresh \(reason, privacy: .public): awake=\(awake)")
        return awake
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let awake = refresh("menu"), power = readPower()
        let toggle = NSMenuItem(title: L("合盖不睡眠", "Stay Awake with Lid Closed"),
                                action: switching ? nil : #selector(toggle), keyEquivalent: "")
        toggle.target = self
        toggle.state = awake ? .on : .off
        menu.addItem(toggle)
        menu.addItem(note(awake ? L("盖上继续运行，长任务不断", "Closing the lid keeps everything running")
                                : L("盖上正常睡眠", "Closing the lid puts the Mac to sleep")))
        menu.addItem(.separator())
        var line = power.ac ? L("电源：插电", "Power: adapter") : L("电源：电池", "Power: battery")
        if let p = power.percent { line += " · \(p)%" }
        menu.addItem(note(line))
        if awake && !power.ac {
            menu.addItem(note(L("⚠️ 用电池时盖上不睡会很快掉电", "⚠️ On battery this drains it quickly")))
        }
        menu.addItem(.separator())
        let quit = NSMenuItem(title: L("退出（下次登录再出现）", "Quit (back at next login)"),
                              action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quit)
    }

    private func note(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    @objc private func toggle() {
        let on = !lidAwake()
        switching = true
        item.button?.appearsDisabled = true
        DispatchQueue.global(qos: .userInitiated).async {
            let result: (status: Int32, out: String) = FileManager.default.isExecutableFile(atPath: engine)
                ? run(engine, ["lid", on ? "on" : "off", "--json"])
                : (-1, L("没有找到 MacKit 的命令：", "MacKit's command is missing: ") + engine)
            DispatchQueue.main.async {
                self.switching = false
                self.item.button?.appearsDisabled = false
                self.refresh("switch")
                if result.status != 0 { self.fail(result.out) }
            }
        }
    }

    /// The engine's JSON error message (it carries the sudo rule to add), else its raw output.
    private func fail(_ output: String) {
        var message = output.trimmingCharacters(in: .whitespacesAndNewlines)
        for line in output.split(separator: "\n") where line.hasPrefix("{") {
            if let data = line.data(using: .utf8),
               let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let error = object["error"] as? [String: Any], let text = error["message"] as? String {
                message = text
            }
        }
        log.error("switch failed: \(message, privacy: .public)")
        let alert = NSAlert()
        alert.messageText = L("没能切换合盖睡眠", "Couldn't change the lid setting")
        let field = NSTextField(wrappingLabelWithString: message)
        field.isSelectable = true
        field.frame.size.width = 420
        alert.accessoryView = field
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    private func watch() {
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, _, paths, _, _ in
            guard let info else { return }
            let me = Unmanaged<LidBar>.fromOpaque(info).takeUnretainedValue()
            let changed = (unsafeBitCast(paths, to: NSArray.self) as? [String]) ?? []
            if changed.contains(where: { $0.contains("com.apple.PowerManagement") }) { me.refresh("fsevents") }
        }
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes)
        guard let s = FSEventStreamCreate(nil, callback, &context, ["/Library/Preferences"] as CFArray,
                                          FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.3, flags) else { return }
        FSEventStreamSetDispatchQueue(s, .main)
        FSEventStreamStart(s)
        stream = s
    }
}

if CommandLine.arguments.contains("--print-state") {
    let power = readPower()
    let state: [String: Any] = ["awake": lidAwake(), "ac": power.ac, "percent": power.percent ?? NSNull(),
                                "language": chinese ? "zh-Hans" : "en", "engine": engine,
                                "engine_present": FileManager.default.isExecutableFile(atPath: engine)]
    let data = try! JSONSerialization.data(withJSONObject: state, options: [.sortedKeys])
    print(String(decoding: data, as: UTF8.self))
    exit(0)
}
if readPower().percent == nil { exit(0) }   // no battery, no lid (Mac mini, iMac, Studio)
let me = Bundle.main.bundleIdentifier ?? "cyou.tianli.mackit.lid"
if NSRunningApplication.runningApplications(withBundleIdentifier: me).contains(where: { $0 != .current }) { exit(0) }

let app = NSApplication.shared
let delegate = LidBar()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
