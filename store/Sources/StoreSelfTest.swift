#if APP_STORE
import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Mirrors the original offscreen UI acceptance for the subset shipped by this target.
/// No activation, input events, production drafts, configuration installation or services.
@MainActor enum StoreSelfTest {
    static func run() async {
        var checks: [String: Bool] = [:]
        var probes: [String: Any] = [:]
        var screenshots: [String] = []
        var failure = ""
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("mackit-store-selftest-\(UUID().uuidString)")
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let model = StoreModel(draftsURL: root.appendingPathComponent("drafts.json"))
            guard let catalog = model.catalog, model.error.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
            checks["original_catalog_loaded"] = catalog.keys.count > 100 && catalog.templates.count >= 15
            checks["initial_state"] = model.profile == "developer" && !model.filteredKeys.isEmpty && !model.hasDraft
            let developerCount = model.filteredKeys.count
            model.profile = "tianli"
            checks["profile_selection"] = model.filteredKeys.contains { $0.profile == "tianli" }
            model.component = "nvim"
            checks["component_filter"] = !model.filteredKeys.isEmpty && model.filteredKeys.allSatisfy { $0.component == "nvim" }
            model.query = "__no_such_mackit_key__"
            checks["empty_search"] = model.filteredKeys.isEmpty
            model.query = "编号"
            checks["description_search"] = !model.filteredKeys.isEmpty
            model.query = ""; model.component = "all"; model.profile = "developer"
            checks["reset_filters"] = model.filteredKeys.count == developerCount

            guard let template = model.selectedTemplate else { throw CocoaError(.fileNoSuchFile) }
            checks["file_read"] = model.editor == template.content && !model.editor.isEmpty
            let edited = model.editor + "\n# MacKit sandbox self-test\n"
            model.saveDraft(edited)
            let reopened = StoreModel(draftsURL: model.draftsURL)
            checks["draft_save_and_reopen"] = reopened.editor == edited && reopened.hasDraft && reopened.error.isEmpty
            let export = root.appendingPathComponent("exported-config.txt")
            // FileDocument is the same UTF-8 serialization used by the system save panel.
            let document = ConfigurationDocument(text: reopened.editor)
            try Data(document.text.utf8).write(to: export, options: .atomic)
            checks["export_roundtrip"] = try String(contentsOf: export, encoding: .utf8) == edited
            model.importText(from: export)
            checks["import_as_draft"] = model.editor == edited
            model.saveDraft(nil)
            checks["restore_builtin"] = model.editor == template.content && !model.hasDraft
            checks["restore_persisted"] = StoreModel(draftsURL: model.draftsURL).editor == template.content
            let badDraft = root.appendingPathComponent("corrupt-drafts.json")
            try Data("not json".utf8).write(to: badDraft)
            let bad = StoreModel(draftsURL: badDraft)
            bad.saveDraft("must not overwrite")
            let preserved = try String(contentsOf: badDraft, encoding: .utf8)
            checks["corrupt_drafts_preserved"] = !bad.error.isEmpty && preserved == "not json"

            // Check the actual signed sandbox, not the CLI's unrelated --home isolation.
            let container = NSHomeDirectory()
            checks["sandbox_home"] = container.contains("/Library/Containers/cyou.tianli.mackit/")
            if let account = getpwuid(getuid()) {
                let realHome = String(cString: account.pointee.pw_dir)
                let config = realHome + "/.config"
                do {
                    _ = try FileManager.default.contentsOfDirectory(atPath: config)
                    probes["real_config_readable"] = true
                } catch {
                    probes["real_config_readable"] = false
                    probes["real_config_error"] = (error as NSError).code
                }
                probes["real_config_writable"] = access(config, W_OK) == 0
                checks["real_configuration_denied"] = probes["real_config_readable"] as? Bool == false && probes["real_config_writable"] as? Bool == false
            }
            let host = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 1100, height: 780),
                                styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            host.isReleasedWhenClosed = false
            host.appearance = NSAppearance(named: .aqua)
            let view = NSHostingView(rootView: StoreContentView().environmentObject(model))
            host.contentView = view
            for page in ["keys", "templates", "about"] {
                model.page = page
                try await Task.sleep(for: .milliseconds(200))
                view.layoutSubtreeIfNeeded(); view.displayIfNeeded()
                guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw CocoaError(.fileWriteUnknown) }
                view.cacheDisplay(in: view.bounds, to: bitmap)
                // Use the original self-test's opaque window-surface capture, so text
                // and controls never disappear against a transparent PNG background.
                guard let source = bitmap.cgImage,
                      let context = CGContext(data: nil, width: source.width, height: source.height,
                                              bitsPerComponent: 8, bytesPerRow: source.width * 4,
                                              space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw CocoaError(.fileWriteUnknown) }
                let bounds = CGRect(x: 0, y: 0, width: source.width, height: source.height)
                context.setFillColor(CGColor(gray: 1, alpha: 1)); context.fill(bounds)
                context.draw(source, in: bounds)
                guard let image = context.makeImage(), let pixels = context.data?.assumingMemoryBound(to: UInt8.self),
                      let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
                let path = root.appendingPathComponent("store-\(page).png")
                try png.write(to: path)
                screenshots.append(path.path)
                checks["render_\(page)"] = png.count > 10000 && bitmap.pixelsWide >= 1000 && bitmap.pixelsHigh >= 700
                checks["render_opaque_\(page)"] = (0..<source.height).allSatisfy { y in
                    (0..<source.width).allSatisfy { x in pixels[y * context.bytesPerRow + x * 4 + 3] == 255 }
                }
            }
            checks["never_visible_or_key"] = !host.isVisible && !host.isKeyWindow && !NSApp.isActive && NSApp.activationPolicy() == .prohibited
            host.close()
            checks["close_action"] = !host.isVisible
        } catch { failure = error.localizedDescription }
        let passed = failure.isEmpty && !checks.isEmpty && checks.values.allSatisfy { $0 }
        let result: [String: Any] = ["ok": passed, "checks": checks, "sandbox_probes": probes,
                                  "screenshots": screenshots, "output": root.path, "error": failure,
                                  "scope": "Original key model/catalog, profile/component/search, template drafts/save/reopen/restore, UTF-8 export/import and three production views rendered offscreen under the signed App Sandbox. System file-panel authorization and TestFlight client installation are not covered."]
        if let data = try? JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys]) {
            print(String(decoding: data, as: UTF8.self))
        }
        exit(passed ? 0 : 1)
    }
}
#endif
