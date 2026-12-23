import AppKit
import SwiftUI

@main enum MacKitMain {
    static func main() {
        // `mackit config …` and `mackit update check`: the engine starts this executable with the words after `mackit`
        // (mackit/cli.py lifecycle_command) and the shared command layer answers on the window's own configuration and
        // release channel. It returns before any NSApplication exists: no window, no Dock icon, no prompt. A MacKit
        // that is already running is left alone; it follows through AppLifecycleCLI.follow.
        if let code = Lifecycle.command(CommandLine.arguments) { exit(code) }
        // The running App of tests/test_lifecycle_cli.py; refused (exit 64) outside an isolated run.
        if CommandLine.arguments.contains(Lifecycle.probeFlag) { Lifecycle.probe(CommandLine.arguments) }
        if CommandLine.arguments.contains("--background-measure"), LaneSignal.quiet {
            MainActor.assumeIsolated {
                let app = NSApplication.shared
                app.setActivationPolicy(.prohibited)
                Task { await QuietMeasure.run() }
                app.run()
            }
            return
        }
        guard CommandLine.arguments.contains("--ui-self-test") else { MacKitApp.main(); return }
        MainActor.assumeIsolated {
            let app = NSApplication.shared
            app.setActivationPolicy(.prohibited)
            Task { await UISelfTest.run() }
            app.run()
        }
    }
}

/// Read the production snapshot and render the initial view without preferences or system writes.
@MainActor private enum QuietMeasure {
    static var window: NSWindow?
    static var model: AppModel?
    static func run() async {
        let deadline = Timer.scheduledTimer(withTimeInterval: 30, repeats: false) { _ in
            fputs("MacKit quiet readiness timed out\n", stderr)
            exit(1)
        }
        do {
            let state = AppModel(readOnly: true)
            model = state
            try await state.refreshSnapshot(reset: true)
            guard let snapshot = state.snapshot, !snapshot.components.isEmpty else {
                throw EngineError.message("Missing production configuration snapshot")
            }
            let view = NSHostingView(rootView: ContentView().environmentObject(state))
            let frame = NSRect(x: 0, y: 0, width: 1080, height: 790)
            let host = NSWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: false)
            host.contentView = view
            window = host
            view.frame = frame
            view.layoutSubtreeIfNeeded()
            guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
                throw EngineError.message("Cannot render the production initial view")
            }
            view.cacheDisplay(in: view.bounds, to: bitmap)
            guard bitmap.pixelsWide > 0, bitmap.pixelsHigh > 0 else {
                throw EngineError.message("Empty production initial view")
            }
            deadline.invalidate()
            LaneSignal.ready("configuration")
        } catch {
            deadline.invalidate()
            fputs("MacKit quiet readiness failed: \(error.localizedDescription)\n", stderr)
            exit(1)
        }
    }
}

/// Runs the production views and action methods without presenting a window or input events.
@MainActor private final class UISelfTest: NSObject, NSWindowDelegate {
    var closed = false
    func windowWillClose(_ notification: Notification) { closed = true }

    static func run() async {
        var checks: [String: Bool] = [:]
        var images: [String] = []
        var imageStats: [String: [String: Int]] = [:]
        var failure = ""
        do {
            let args = CommandLine.arguments
            guard let index = args.firstIndex(of: "--demo-home"), args.count > index + 1,
                  let output = ProcessInfo.processInfo.environment["SOP_OUT_DIR"] else {
                throw EngineError.message("UI self-test requires --demo-home and SOP_OUT_DIR")
            }
            let home = URL(fileURLWithPath: args[index + 1]).standardizedFileURL
            // The runner creates a disposable home, never a real user configuration directory.
            guard home.lastPathComponent.hasPrefix("mackit-accept-"),
                  home.path != FileManager.default.homeDirectoryForCurrentUser.path else {
                throw EngineError.message("UI self-test requires an isolated temporary home")
            }
            let destination = URL(fileURLWithPath: output)
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
            let model = AppModel(home: home.path)
            model.refresh()
            try await idle(model)
            checks["refresh_real_engine"] = model.snapshot?.components.count == 14 && model.snapshot?.keys.isEmpty == false
            checks["initial_state"] = model.snapshot?.installed == false && model.preview == nil && !model.busy
            checks["localized_navigation"] = L10n.text(Page.install.rawValue) == (L10n.language == "en" ? "Install Configuration" : "安装配置")
            checks["localized_dynamic_footer"] = L10n.text("v0.3.7 · macOS 原生应用") == (L10n.language == "en" ? "v0.3.7 · Native macOS app" : "v0.3.7 · macOS 原生应用")
            checks["recorder_focus_cleanup"] = KeyRecordingSession.cleanupSelfTest()
            // Call the same receiver as Finder drops directly, with no drag session or input event.
            let importController = FileImportController()
            let source = home.appendingPathComponent("notes.txt")
            let material = Data("MacKit keyboard notes".utf8)
            try material.write(to: source)
            checks["import_drop_received"] = importController.receive([source], in: model)
            try await idle(model)
            guard let review = importController.review else { throw EngineError.message("No import review for dropped file") }
            checks["import_drop_preview"] = review.plan.kind == "materials" && review.plan.files == [source.lastPathComponent]
                    && importController.lastDestination == nil
            importController.name = "Reviewed files"
            importController.confirm(review, in: model)
            try await idle(model)
            let saved = importController.lastDestination?.appendingPathComponent(source.lastPathComponent)
            checks["import_drop_confirm"] = saved.flatMap { try? Data(contentsOf: $0) } == material
                    && importController.review == nil
            model.message = ""
            let developerSelection = Set(model.snapshot?.profiles["developer"] ?? [])
            model.choose("tianli")
            checks["profile_selection"] = model.profile == "tianli" && model.selected == Set(model.snapshot?.profiles["tianli"] ?? [])
            model.refresh()
            try await idle(model)
            checks["refresh_resets_selection"] = model.profile == "developer" && model.selected == developerSelection
            model.prepare()
            try await idle(model)
            checks["preview_action"] = model.preview?.plan.entries.isEmpty == false && model.snapshot?.installed == false
            checks["preview_isolated_source"] = model.snapshot?.sourceRoot.hasPrefix(home.path + "/") == true
            model.page = .keys
            let keyCount = model.filteredKeys.count
            model.keyComponent = "nvim"
            checks["component_filter"] = !model.filteredKeys.isEmpty && model.filteredKeys.count < keyCount && model.filteredKeys.allSatisfy { $0.component == "nvim" }
            model.query = "__no_such_mackit_key__"
            checks["empty_search"] = model.filteredKeys.isEmpty
            model.query = ""; model.keyComponent = "all"
            model.readFile()
            try await idle(model)
            checks["file_read"] = model.file?.content.isEmpty == false && !model.dirty
            model.editor += "\n-- unsaved self-test draft\n"
            checks["dirty_state"] = model.dirty
            model.editor = model.file?.content ?? ""
            checks["discard_draft"] = !model.dirty
            // 第 6 条：快捷键页的清单，每个键喂给窗口里同一个分派（GestureSelfTest.swift）
            for (key, value) in try await GestureSelfTest.keys(model) { checks["gesture." + key] = value }
            model.page = .keys; model.fileID = "nvim-keys"; model.readFile()
            try await idle(model)
            model.loadWindow()
            try await idle(model)
            checks["window_settings"] = model.window?.settingSpecs.isEmpty == false && !model.windowDirty
            // ⌘F 每页找的是谁（共享 PageFind 的菜单函数 + 本款各页的目标）
            for (key, value) in GestureSelfTest.find(model) { checks["gesture." + key] = value }
            // The 窗口 page's clash hint compares against the engine's per-row "clash" key (localkeys.clash_key).
            if let held = model.snapshot?.keys.first(where: { $0.clash != nil }), let key = held.clash {
                let shown = model.profile
                model.profile = held.profile ?? shown
                let found = model.conflicts(for: key)
                checks["window_conflict_hint"] = found.contains { $0.id == held.id } && found.allSatisfy { $0.clash == key && $0.component != "yabai" }
                model.profile = shown
            } else { checks["window_conflict_hint"] = false }
            // 保存途中继续改的内容仍算未保存；草稿没存时文件被别处改过，保存照常报冲突；没有草稿就跟着文件走。
            let originalWindow = model.windowDraft
            model.windowDraft.settings["window_gap"] = "7"
            model.saveWindow(applyNow: false)
            model.windowDraft.settings["window_gap"] = "9"
            try await idle(model)
            checks["window_edit_during_save_stays_unsaved"] = model.windowDirty && model.windowSaved.settings["window_gap"] == "7"
                && model.windowDraft.settings["window_gap"] == "9"
            guard let base = model.window?.digest else { throw EngineError.message("No window snapshot") }
            var outside = originalWindow.settings.filter { !$0.value.isEmpty }
            outside["window_gap"] = "11"
            _ = try await model.client.call(["action":"windowSave","digest":base,"settings":outside,"hotkeys":originalWindow.hotkeys.map(\.payload),
                "rules":originalWindow.rules.map(\.payload)], as: MessageResponse.self)
            let external = try await model.client.call(["action":"windowSnapshot"], as: WindowResponse.self).window
            model.adoptWindow(external)
            checks["window_external_change_keeps_draft"] = external.digest != base && model.window?.digest == base
                && model.windowDraft.settings["window_gap"] == "9"
            model.saveWindow(applyNow: false)
            try? await idle(model)
            checks["window_external_change_still_conflicts"] = !model.busy && !model.error.isEmpty && model.windowDirty
            model.error = ""
            model.windowDraft = model.windowSaved
            model.adoptWindow(external)
            checks["window_external_change_followed_when_clean"] = !model.windowDirty && model.window?.digest == external.digest
                && model.windowDraft.settings["window_gap"] == "11"
            model.windowDraft = originalWindow
            model.saveWindow(applyNow: false)
            try await idle(model)
            checks["window_draft_restored"] = !model.windowDirty && model.windowDraft == originalWindow
            // 导入或同步换了组件选择：停在应用设置页、正忙时都跟上，不清掉上一步的提示。
            model.page = .applications
            _ = try await model.client.call(["action":"savePreferences","profile":"tianli","components":["nvim"]], as: MessageResponse.self)
            model.check()
            model.message = "kept"
            model.followSelection()
            try await idle(model)
            checks["selection_followed_after_busy"] = model.profile == "tianli" && model.selected == ["nvim"] && model.message == "kept"
            _ = try await model.client.call(["action":"savePreferences","profile":"developer","components":developerSelection.sorted()], as: MessageResponse.self)
            model.followSelection()
            try await idle(model)
            checks["selection_followed_on_applications_page"] = model.profile == "developer" && model.selected == developerSelection
            model.message = ""
            // Disposable app bundles exercise the production language page and engine.
            for (bundle, name) in [("com.microsoft.Word", "Word"), ("com.microsoft.Excel", "Excel"), ("com.microsoft.Powerpoint", "PowerPoint")] {
                let contents = home.appendingPathComponent("Applications/\(name).app/Contents")
                for language in ["en", "zh_CN"] {
                    try FileManager.default.createDirectory(at:contents.appendingPathComponent("Resources/\(language).lproj"), withIntermediateDirectories:true)
                }
                let info = try PropertyListSerialization.data(fromPropertyList:["CFBundleIdentifier":bundle, "CFBundleName":name], format:.xml, options:0)
                try info.write(to:contents.appendingPathComponent("Info.plist"))
            }
            model.loadApplications()
            try await idle(model)
            checks["applications_discovery_isolated"] = model.applications?.isolated == true && model.applications?.apps.count == 3
            checks["applications_goal_search"] = model.applications?.apps.allSatisfy { $0.matches("Office") } == true
            model.officeInChinese()
            try await idle(model)
            checks["applications_batch_saved"] = model.applications?.apps.allSatisfy { $0.selected == "zh-Hans" } == true
            checks["applications_readback_status"] = model.applications?.apps.allSatisfy { $0.status.contains("下次打开") } == true
            model.restoreApplicationLanguages()
            try await idle(model)
            checks["applications_restore_original"] = model.applications?.apps.allSatisfy { $0.selected == "system" } == true
            model.officeInChinese()
            try await idle(model)
            if let word = model.applications?.apps.first(where: { $0.id == "com.microsoft.Word" }) {
                model.setApplicationLanguages([["id":word.id,"language":"system","digest":word.digest]])
                try await idle(model)
                checks["applications_follow_system"] = model.applications?.apps.first(where: { $0.id == word.id })?.selected == "system"
                model.restoreApplicationLanguages()
                try await idle(model)
                checks["applications_restore_previous_language"] = model.applications?.apps.first(where: { $0.id == word.id })?.selected == "zh-Hans"
            } else { checks["applications_follow_system"] = false }
            let delegate = UISelfTest()
            let window = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 1080, height: 790),
                                  styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.delegate = delegate
            window.appearance = NSAppearance(named: .aqua)
            window.contentView = NSHostingView(rootView: ContentView().environmentObject(model))
            for (name, page) in [("install", Page.install), ("keys", .keys), ("files", .files), ("health", .health), ("window", .window), ("applications", .applications)] {
                model.page = page
                try await Task.sleep(for: .milliseconds(150))
                try await idle(model)
                let path = destination.appendingPathComponent("native-ui-\(name).png")
                let stats = try capture(window, path: path)
                checks["render_\(name)"] = (stats["bytes"] ?? 0) > 10000
                checks["render_dimensions_\(name)"] = (stats["width"] ?? 0) >= 1000 && (stats["height"] ?? 0) >= 700
                checks["render_opaque_\(name)"] = stats["transparent_pixels"] == 0 && stats["minimum_alpha"] == 255
                images.append(path.lastPathComponent)
                imageStats[path.lastPathComponent] = stats
            }
            checks["never_visible_or_key"] = !window.isVisible && !window.isKeyWindow && !NSApp.isActive
            // The page is still mounted. An external engine call must update its displayed model.
            if let word = model.applications?.apps.first(where: { $0.id == "com.microsoft.Word" }) {
                _ = try await model.client.call(["action":"applicationLanguage", "changes":[["id":word.id,"language":"en","digest":word.digest]]], as:MessageResponse.self)
                for _ in 0..<200 {
                    if model.applications?.apps.first(where: { $0.id == word.id })?.selected == "en" && !model.busy { break }
                    try await Task.sleep(for:.milliseconds(50))
                }
                checks["applications_follow_external_command"] = model.applications?.apps.first(where: { $0.id == word.id })?.selected == "en"
                guard let transaction = model.applications?.latestTransaction else { throw EngineError.message("Missing language restore record") }
                _ = try await model.client.call(["action":"applicationRestore","transaction":transaction], as:MessageResponse.self)
                for _ in 0..<200 {
                    if model.applications?.apps.first(where: { $0.id == word.id })?.selected == "zh-Hans" && !model.busy { break }
                    try await Task.sleep(for:.milliseconds(50))
                }
                checks["applications_follow_external_restore"] = model.applications?.apps.first(where: { $0.id == word.id })?.selected == "zh-Hans"
                // 本页自己的修改也写恢复记录、触发自动重读：结果提示要留下来。
                if let current = model.applications?.apps.first(where: { $0.id == word.id }) {
                    model.setApplicationLanguages([["id":current.id,"language":"en","digest":current.digest]])
                    try await idle(model)
                    try await Task.sleep(for: .milliseconds(1500))
                    try await idle(model)
                    checks["applications_result_message_kept"] = !model.message.isEmpty
                        && model.applications?.apps.first(where: { $0.id == word.id })?.selected == "en"
                } else { checks["applications_result_message_kept"] = false }
            }
            // 窗口里真画出来的编辑器：系统查找条、⌘F 转给它或交接过去；再并入共享 PageFind、BatchList 自己的自检
            for (key, value) in try await GestureSelfTest.editor(model, window: window) { checks["gesture." + key] = value }
            checks["gesture.never_visible_or_key"] = !window.isVisible && !window.isKeyWindow && !NSApp.isActive
            for (key, value) in PageFind.selfTest() { checks[key] = value }
            for (key, value) in BatchSelection.selfTest() { checks[key] = value }
            if Lifecycle.isolated, case .success(let store) = Lifecycle.store(home: home.path) {
                guard Lifecycle.hostBundle.bundleIdentifier == ProcessInfo.processInfo.environment[Lifecycle.suiteVariable],
                      Lifecycle.hostBundle.bundleIdentifier?.hasPrefix(Lifecycle.suitePrefix) == true else {
                    throw EngineError.message("Lifecycle UI test requires a private bundle/domain")
                }
                let configuration = Lifecycle.installApp(model: model, store: store)
                _ = configuration
                for (name, appearance, updates) in [("config-light", NSAppearance.Name.aqua, false), ("config-dark", .darkAqua, false),
                                                   ("updates-light", .aqua, true), ("updates-dark", .darkAqua, true)] {
                    let path = destination.appendingPathComponent("native-ui-\(name).png")
                    for (key, value) in try AppLifecycleUI.shared.offscreenSnapshot(to: path, appearance: appearance, showingUpdateOptions: updates) {
                        checks[name + "." + key] = value
                    }
                    images.append(path.lastPathComponent)
                }
                model.busy = true
                try await Task.sleep(for: .milliseconds(50))
                checks["update_busy_gate"] = AppLifecycleUI.shared.canInstallUpdate?() == false
                checks["update_cli_busy_gate"] = !Lifecycle.mayInstall(store)
                model.busy = false
                model.editor += "unsaved"
                checks["update_unsaved_gate"] = AppLifecycleUI.shared.canInstallUpdate?() == false
                model.editor = model.file?.content ?? ""
                checks["update_clean_gate"] = AppLifecycleUI.shared.canInstallUpdate?() == true
            }
            let appDelegate = AppDelegate(); appDelegate.model = model
            checks["clean_quit_allowed"] = appDelegate.applicationShouldTerminate(NSApp) == .terminateNow
            window.performClose(nil)
            checks["close_action"] = delegate.closed && !window.isVisible
        } catch { failure = error.localizedDescription }
        let passed = failure.isEmpty && !checks.isEmpty && checks.values.allSatisfy { $0 }
        let result: [String: Any] = ["ok": passed, "language": L10n.language, "checks": checks, "screenshots": images, "image_stats": imageStats, "error": failure,
            "scope": "Production SwiftUI views and AppModel actions with the real Python engine in a temporary home; six offscreen page renders, application discovery/language batch/follow-system/restore, refresh, selection, search, preview, file draft, window settings, close and clean quit; rule 6 gestures: every keys-page key fed to the window's own dispatch (shared BatchCursor.press + AppModel.keyHandlers) with a private pasteboard and recorded reveal/open, ⌘F targets per page through the shared PageFind menu function, the rendered editor's system find bar, plus the shared PageFind and BatchList self-tests. No input events, activation, installation or service changes."]
        if let data = try? JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys]) {
            print(String(decoding: data, as: UTF8.self))
        }
        exit(passed ? 0 : 1)
    }

    private static func idle(_ model: AppModel) async throws {
        for _ in 0..<600 {
            if !model.busy {
                if !model.error.isEmpty { throw EngineError.message(model.error) }
                return
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw EngineError.message("UI action timed out")
    }

    private static func capture(_ window: NSWindow, path: URL) throws -> [String: Int] {
        guard let view = window.contentView else { throw EngineError.message("No native content view") }
        view.layoutSubtreeIfNeeded(); view.displayIfNeeded()
        guard view.bounds.width >= 1000, view.bounds.height >= 700,
              let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
            throw EngineError.message("Invalid native view dimensions")
        }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        // Offscreen cacheDisplay omits the window compositor's opaque backing. Preserve
        // its real view pixels while supplying the light window background for the PNG.
        guard let source = bitmap.cgImage,
              let context = CGContext(data: nil, width: source.width, height: source.height,
                                      bitsPerComponent: 8, bytesPerRow: source.width * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else {
            throw EngineError.message("Cannot create opaque screenshot context")
        }
        let rect = CGRect(x: 0, y: 0, width: source.width, height: source.height)
        context.setFillColor(CGColor(gray: 1, alpha: 1)); context.fill(rect)
        context.draw(source, in: rect)
        guard let pixels = context.data?.assumingMemoryBound(to: UInt8.self),
              let flattened = context.makeImage(),
              let png = NSBitmapImageRep(cgImage: flattened).representation(using: .png, properties: [:]) else {
            throw EngineError.message("PNG rendering failed")
        }
        var transparentPixels = 0, minimumAlpha = 255
        for y in 0..<source.height {
            for x in 0..<source.width {
                let alpha = Int(pixels[y * context.bytesPerRow + x * 4 + 3])
                minimumAlpha = min(minimumAlpha, alpha)
                if alpha != 255 { transparentPixels += 1 }
            }
        }
        try png.write(to: path)
        return ["bytes": png.count, "width": source.width, "height": source.height,
                "transparent_pixels": transparentPixels, "minimum_alpha": minimumAlpha]
    }
}
