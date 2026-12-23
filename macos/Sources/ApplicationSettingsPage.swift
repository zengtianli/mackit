import AppKit
import Darwin
import SwiftUI
import UniformTypeIdentifiers

struct ApplicationLanguage: Decodable, Identifiable { let id: String; let label: String }
struct ApplicationRow: Decodable, Identifiable {
    let id: String; let name: String; let path: String
    let languages: [ApplicationLanguage]; let selected: String; let digest: String
    let running: Bool; let status: String; let office: Bool
    func matches(_ query: String) -> Bool {
        query.isEmpty || ([name, id, office ? L10n.text("Office 办公 中文") : ""] + languages.map(\.label) + languages.map { L10n.text($0.label) })
            .joined(separator: " ").localizedCaseInsensitiveContains(query)
    }
}
struct ApplicationSnapshot: Decodable {
    let apps: [ApplicationRow]; let copy: [String: String]; let problems: [String]
    let isolated: Bool; let latestTransaction: String
}
struct ApplicationResponse: Decodable { let applications: ApplicationSnapshot }

/// Watch the existing recovery directory; commands and the page follow the same disk state.
/// No polling, global input events or writes are needed to observe it.
@MainActor final class ApplicationSettingsObserver: ObservableObject {
    @Published var revision = 0
    private var source: DispatchSourceFileSystemObject?
    func start(home: String) {
        stop()
        let base = URL(fileURLWithPath:home).resolvingSymlinksInPath()
        var target = base.appendingPathComponent(".local/state/mackit/application-languages")
        while !FileManager.default.fileExists(atPath:target.path), target.path != base.path {
            target.deleteLastPathComponent()
        }
        let resolved = target.resolvingSymlinksInPath()
        guard resolved.path == base.path || resolved.path.hasPrefix(base.path+"/") else { return }
        let descriptor = Darwin.open(target.path, O_EVTONLY)
        guard descriptor >= 0 else { return }
        let events = DispatchSource.makeFileSystemObjectSource(fileDescriptor:descriptor, eventMask:[.write,.rename,.delete], queue:.main)
        events.setEventHandler { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.source != nil else { return }
                self.revision += 1
                self.start(home:home)
            }
        }
        events.setCancelHandler { Darwin.close(descriptor) }
        source = events
        events.resume()
    }
    func stop() { source?.cancel(); source = nil }
    deinit { source?.cancel() }
}

extension AppModel {
    func loadApplications() { readApplications() }
    /// 恢复记录目录有变化时的自动重读。本页自己的修改也会触发它，所以不清掉那次修改的结果提示。
    func followApplications() { readApplications(keepBanner: true) }
    private func readApplications(keepBanner: Bool = false) {
        run(L10n.text("读取应用语言设置…"), keepBanner: keepBanner) {
            self.applications = try await self.client.call(["action":"applicationSnapshot"], as: ApplicationResponse.self).applications
        }
    }
    func setApplicationLanguages(_ changes: [[String: String]]) {
        guard !readOnly else { return }
        run(L10n.text("备份并保存应用语言…")) {
            let result = try await self.client.call(["action":"applicationLanguage", "changes":changes], as: MessageResponse.self)
            self.message = result.message
            self.applications = try await self.client.call(["action":"applicationSnapshot"], as: ApplicationResponse.self).applications
        }
    }
    func officeInChinese() {
        let changes = (applications?.apps ?? []).filter(\.office).map {
            ["id":$0.id, "language":"zh-Hans", "digest":$0.digest]
        }
        setApplicationLanguages(changes)
    }
    func restoreApplicationLanguages() {
        guard !readOnly, let transaction = applications?.latestTransaction, !transaction.isEmpty else { return }
        run(L10n.text("恢复上次语言修改…")) {
            let result = try await self.client.call(["action":"applicationRestore", "transaction":transaction], as: MessageResponse.self)
            self.message = result.message
            self.applications = try await self.client.call(["action":"applicationSnapshot"], as: ApplicationResponse.self).applications
        }
    }
}

struct ApplicationSettingsPage: View {
    @EnvironmentObject var model: AppModel
    let accent: Color
    @State private var query = ""
    @State private var refreshPending = false
    @StateObject private var observer = ApplicationSettingsObserver()
    @FocusState private var searchFocused: Bool
    private var rows: [ApplicationRow] { (model.applications?.apps ?? []).filter { $0.matches(query) } }
    private var office: [ApplicationRow] { (model.applications?.apps ?? []).filter(\.office) }
    private func copy(_ key: String, _ fallback: String) -> String { L10n.text(model.applications?.copy[key] ?? fallback) }
    /// Asking LaunchServices for a bundle's icon registers that bundle on this Mac. Apps found in an isolated home (the
    /// self-test's demo folder, a clean-environment run) are not this Mac's apps: they get the generic app icon, so the
    /// demo's Word/Excel/PowerPoint, which carry Microsoft's real bundle ids, never land in the owner's LaunchServices
    /// (2026-11-18: every self-test left three such entries behind).
    private func icon(_ row: ApplicationRow) -> NSImage {
        model.applications?.isolated == true ? NSWorkspace.shared.icon(for:.applicationBundle) : NSWorkspace.shared.icon(forFile:row.path)
    }
    var body: some View {
        VStack(alignment:.leading, spacing:18) {
            VStack(alignment:.leading, spacing:8) {
                Text("06 / APPLICATIONS").font(.caption.monospaced().weight(.semibold)).foregroundStyle(accent)
                Text(copy("title", L10n.text("把常用软件，设成顺手的语言。"))).font(.system(size:29,weight:.bold))
                Text(copy("subtitle", L10n.text("集中管理软件的界面语言。重新打开对应应用后生效。"))).foregroundStyle(.secondary)
            }
            OwnLanguageCard(accent:accent)
            HStack(spacing:14) {
                VStack(alignment:.leading, spacing:5) {
                    Label(L10n.text("Office 常用设置"), systemImage:"character.bubble").font(.headline)
                    Text(L10n.text("已找到 \(office.count) 个 Office 应用")).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button(L10n.text("Office 一起改成简体中文"), action:model.officeInChinese)
                    .buttonStyle(.borderedProminent).disabled(model.busy || model.readOnly || office.isEmpty)
            }.padding(18).background(accent.opacity(0.07), in:RoundedRectangle(cornerRadius:12))
            HStack {
                TextField(L10n.text("搜索软件，例如：Office、Word、中文"), text:$query)
                    .textFieldStyle(.roundedBorder).focused($searchFocused).accessibilityIdentifier("application-search")
                    .onExitCommand { query = "" }   // Esc 清空搜索框
                Button(L10n.text("重新读取"), action:model.loadApplications).disabled(model.busy)
            }
            HStack {
                Text(L10n.text("\(rows.count) 个应用")).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button(L10n.text("恢复上次语言修改"), action:model.restoreApplicationLanguages)
                    .disabled(model.busy || model.readOnly || (model.applications?.latestTransaction.isEmpty ?? true))
            }
            if model.applications == nil {
                Spacer(); HStack { Spacer(); ProgressView(L10n.text("读取应用设置…")); Spacer() }; Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing:10) {
                        ForEach(rows) { row in
                            HStack(alignment:.center, spacing:14) {
                                Image(nsImage:icon(row)).resizable().frame(width:36,height:36).accessibilityHidden(true)
                                VStack(alignment:.leading, spacing:5) {
                                    Text(row.name).font(.headline)
                                    Label(L10n.text(row.status), systemImage:row.running ? "clock" : row.selected == "system" ? "globe" : "checkmark.circle.fill")
                                        .font(.caption).foregroundStyle(row.running ? Color.orange : row.selected == "system" ? Color.secondary : accent)
                                }.frame(maxWidth:.infinity,alignment:.leading)
                                Picker(L10n.text("\(row.name) 的界面语言"), selection:Binding(get:{ row.selected }, set:{ language in
                                    model.setApplicationLanguages([["id":row.id, "language":language, "digest":row.digest]])
                                })) {
                                    ForEach(row.languages) { language in Text(L10n.text(language.label)).tag(language.id) }
                                }.labelsHidden().frame(width:200).disabled(model.busy || model.readOnly || row.languages.count < 2)
                                    .help(row.languages.count < 2 ? copy("unavailable", L10n.text("未声明可切换的语言")) : L10n.text("选择后保存，重新打开应用时生效"))
                            }.padding(16).background(.background, in:RoundedRectangle(cornerRadius:12))
                        }
                        if rows.isEmpty { ContentUnavailableView.search(text:query).padding(.top,25) }
                    }
                }
            }
            if let problems = model.applications?.problems, !problems.isEmpty {
                DisclosureGroup(L10n.text("\(problems.count) 个应用未能读取")) {
                    ScrollView { Text(problems.joined(separator:"\n")).font(.caption).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading) }.frame(maxHeight:100)
                }.font(.caption).foregroundStyle(.secondary)
            }
            Text(copy("footnote", L10n.text("修改会保留恢复记录；重新打开对应应用后生效。"))).font(.caption).foregroundStyle(.secondary)
        }.padding(28).background(Color(nsColor:.windowBackgroundColor))
        .task {
            for _ in 0..<600 {
                if Task.isCancelled { return }
                if !model.busy { observer.start(home:model.client.home); model.loadApplications(); return }
                try? await Task.sleep(for:.milliseconds(50))
            }
        }
        .onDisappear { observer.stop() }
        .onReceive(observer.$revision.dropFirst()) { _ in
            if model.busy { refreshPending = true } else { model.followApplications() }
        }
        .onChange(of:model.busy) { _, busy in
            if !busy && refreshPending { refreshPending = false; model.followApplications() }
        }
        // ⌘F 在这一页就是光标进本页搜索框（共享 PageFindHandover(field:)，FindInPage.swift 里设），不换页
        .onChange(of:model.searchFocusTick) { _, _ in DispatchQueue.main.async { searchFocused = true } }
    }
}

/// MacKit's own interface language, on the page people open to change languages: the shared language row
/// (LifecycleLanguagePicker, the same choice as ⌘, 设置…) inside this page's card; no hand-written picker.
private struct OwnLanguageCard: View {
    let accent: Color
    var body: some View {
        HStack(spacing:14) {
            Image(systemName:"globe").font(.headline)
            LifecycleLanguagePicker()
        }.padding(18).frame(maxWidth:.infinity, alignment:.leading)
        .background(accent.opacity(0.07), in:RoundedRectangle(cornerRadius:12))
    }
}
