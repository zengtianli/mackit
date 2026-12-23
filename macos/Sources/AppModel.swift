import AppKit
import SwiftUI

@MainActor final class AppModel: ObservableObject {
    @Published var page: Page = .install { didSet { if page != oldValue { retargetFind() } } }
    @Published var snapshot: Snapshot? { didSet { keyIndex = Dictionary((snapshot?.keys ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }) } }
    @Published var profile = "developer"
    @Published var selected = Set<String>()
    @Published var preview: Preview?
    @Published var dependencies: [Dependency] = []
    @Published var diagnosis: Diagnosis?
    @Published var busy = false
    @Published var activity = ""
    @Published var message = ""
    @Published var error = ""
    @Published var log = ""
    @Published var query = ""
    @Published var keyComponent = "all"
    @Published var showAdvanced = false
    @Published var fileID = "nvim-keys"
    @Published var file: FileResponse? { didSet { if (file == nil) != (oldValue == nil) { retargetFind() } } }
    @Published var editor = ""
    @Published var confirmInstall = false
    @Published var confirmRestore = false
    @Published var window: WindowSnapshot? { didSet { if (window == nil) != (oldValue == nil) { retargetFind() } } }
    @Published var windowDraft = WindowDraft()
    @Published var windowSaved = WindowDraft()
    @Published var applications: ApplicationSnapshot?
    // 第 6 条（照苹果的直觉）：⌘F 页内查找（FindInPage.swift）与快捷键页的行（KeyList.swift）。
    /// ⌘F / ⌘G / ⇧⌘G 的那一条（共享 PageFind）；现在找的是谁由 retargetFind 按页定。
    let find = PageFindModel()
    /// 快捷键页：选中的那一行、键盘停着的那一行（共享 BatchList 不带方框的清单）。
    let keySelection = BatchSelection()
    @Published var keyFocus: String?
    /// 本页搜索框要接键盘时加一（快捷键页、应用设置页各自盯着它）。
    @Published private(set) var searchFocusTick = 0
    /// 配置文件页的编辑器（ConfigEditor 报上来的），⌘F 交给它自己的系统查找条。
    weak var editorView: NSTextView?
    /// 窗口页查找停在哪一项（WindowPage 滚到它并标亮）。
    @Published var windowFindHit: String?
    private(set) var keyIndex: [String: KeyBinding] = [:]
    private(set) lazy var searchHandoff = makeSearchHandoff()
    private(set) lazy var editorHandoff = makeEditorHandoff()
    private(set) lazy var windowFind = makeWindowFind()
    /// 快捷键页拷贝写到哪个剪贴板、在访达显示和打开网页怎么办：默认是系统的；自检换成私有剪贴板和记录器，不碰本人的剪贴板、不开访达。
    var pasteboard: NSPasteboard = .general
    var revealHook: ((String) -> Void)?
    var openHook: ((URL) -> Void)?
    let client: EngineClient
    let demo: Bool
    let readOnly: Bool
    init(home: String = NSHomeDirectory(), readOnly: Bool = false) {
        self.readOnly = readOnly
        client = EngineClient(home: home); demo = home != NSHomeDirectory()
        // 验证通道：`-page window` 等启动参数直接落到某页（生产路径上为空，同 iOS 的 `-tab`）。
        if let name = UserDefaults.standard.string(forKey: "page"), let target = Page.allCases.first(where: { "\($0)" == name }) { page = target }
        // Start the read-only state query at launch so the engine runs while SwiftUI builds
        // the window; the first refresh (onAppear) takes this result instead of starting late.
        let client = client
        launchSnapshot = Task.detached(priority: .userInitiated) { try await client.call(["action":"snapshot"], as: Snapshot.self) }
    }
    private var launchSnapshot: Task<Snapshot, Error>?
    private var preferenceWriter: Task<Void, Never>?
    @Published private(set) var preferencesPending = false
    var canInstallUpdate: Bool { !busy && !dirty && !windowDirty && !preferencesPending && launchSnapshot == nil }
    private var preferenceRevision = 0
    var dirty: Bool { file != nil && editor != file?.content }
    var windowDirty: Bool { window != nil && windowDraft != windowSaved }
    var newest: Transaction? { snapshot?.transactions.first { ["applied", "installing", "restoring"].contains($0.status) } }
    var filteredKeys: [KeyBinding] {
        (snapshot?.keys ?? []).filter {
            (showAdvanced || !$0.advanced || !query.isEmpty) && (keyComponent == "all" || $0.component == keyComponent)
            && ($0.profile == nil || $0.profile == profile)
            && (query.isEmpty || [$0.key, $0.description, L10n.text($0.description), $0.source, $0.component].joined(separator: " ").localizedCaseInsensitiveContains(query))
        }
    }
    func request(_ action: String) -> [String: Any] { ["action":action,"profile":profile,"components":selected.sorted()] }
    func invalidate() { preview = nil; dependencies = []; diagnosis = nil }
    func choose(_ name: String) {
        profile = name; selected = Set(snapshot?.profiles[name] ?? []); invalidate(); rememberPreferences()
    }
    func seedPortablePreferences() {
        guard !demo, !readOnly else { return }
        Task { do { _ = try await client.call(["action":"savePreferences","seed":true], as: MessageResponse.self) } catch { self.error = error.localizedDescription } }
    }
    /// A single writer drains the latest selection; a cloud restore never applies Mac system configuration.
    func rememberPreferences() {
        guard !demo, !readOnly else { return }
        preferenceRevision += 1
        guard preferenceWriter == nil else { return }
        preferencesPending = true
        preferenceWriter = Task {
            defer { preferenceWriter = nil; preferencesPending = false }
            while true {
                let revision = preferenceRevision
                do { _ = try await client.call(request("savePreferences"), as: MessageResponse.self) }
                catch { self.error = error.localizedDescription }
                if revision == preferenceRevision { break }
            }
        }
    }
    /// `keepBanner`：不是本人点的自动跟随刷新，不清掉上一步操作留下的提示，自己读失败也不盖住已有的错误。
    func run(_ label: String, keepBanner: Bool = false, _ body: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true; activity = label
        if !keepBanner { error = ""; message = "" }
        Task {
            defer { busy = false; activity = ""; if selectionPending { followSelection() } }
            do { try await body() } catch { if !keepBanner || self.error.isEmpty { self.error = error.localizedDescription } }
        }
    }
    private var selectionPending = false
    /// 导入或 iCloud 同步换了组件选择：停在哪一页都重读（下次勾选会把内存里的整份选择写回去）；正忙就记下，忙完补一次。
    func followSelection() {
        selectionPending = busy
        guard !busy else { return }
        launchSnapshot = nil   // 启动时预读的是换之前的选择
        run(L10n.text("读取配置状态…"), keepBanner: true) { try await self.refreshSnapshot(reset: true) }
    }
    func refreshSnapshot(reset: Bool = false) async throws {
        let value: Snapshot
        if let pending = launchSnapshot { launchSnapshot = nil; value = try await pending.value }
        else { value = try await client.call(["action":"snapshot"], as: Snapshot.self) }
        snapshot = value
        if reset { profile = value.profile; selected = Set(value.selected); invalidate() }
    }
    func refresh() {
        if page == .applications { loadApplications(); return }
        run(L10n.text("读取配置状态…")) { try await self.refreshSnapshot(reset: true) }
    }
    func prepare() {
        run(L10n.text("准备并预览配置…")) {
            let result = try await self.client.call(self.request("preview"), as: Preview.self)
            self.preview = result; self.dependencies = result.dependencies
            try await self.refreshSnapshot()
        }
    }
    func apply() {
        guard let preview else { return }
        var req = request("apply"); req["token"] = preview.token
        run(L10n.text("备份并安装配置…")) {
            let result = try await self.client.call(req, as: MessageResponse.self)
            self.message = result.message; self.preview = nil
            try await self.refreshSnapshot(reset: true)
            let check = try await self.client.call(self.request("doctor"), as: DiagnosisResponse.self)
            self.diagnosis = check.diagnosis
        }
    }
    func installDependencies() {
        run(L10n.text("安装所选软件与依赖…")) { [self] in
            self.log = ""
            let result = try await self.client.call(self.request("installDependencies"), as: MessageResponse.self) { [weak self] chunk in
                Task { @MainActor in
                    self?.log.append(chunk)
                    if let count = self?.log.count, count > 60000 { self?.log = String(self!.log.suffix(40000)) }
                }
            }
            self.message = result.message
            let check = try await self.client.call(self.request("dependencies"), as: DependenciesResponse.self)
            self.dependencies = check.dependencies
            try await self.refreshSnapshot()
        }
    }
    func check() {
        run(L10n.text("检查配置和依赖…")) {
            let result = try await self.client.call(self.request("doctor"), as: DiagnosisResponse.self)
            self.diagnosis = result.diagnosis
            try await self.refreshSnapshot()
        }
    }
    func restore() {
        guard let newest else { return }
        run(L10n.text("恢复安装前的配置…")) {
            let result = try await self.client.call(["action":"restore","transaction":newest.id], as: MessageResponse.self)
            self.message = result.message; self.diagnosis = nil
            try await self.refreshSnapshot(reset: true)
        }
    }
    func readFile() {
        run(L10n.text("读取配置文件…")) {
            let value = try await self.client.call(["action":"readFile","file":self.fileID], as: FileResponse.self)
            self.file = value; self.editor = value.content
        }
    }
    func saveFile() {
        guard let file else { return }
        run(L10n.text("备份并保存文件…")) {
            let value = try await self.client.call(["action":"saveFile","file":self.fileID,"content":self.editor,"digest":file.digest], as: FileResponse.self)
            self.file = value; self.editor = value.content; self.message = value.message ?? L10n.text("已保存")
        }
    }
    func loadWindow() {
        run(L10n.text("读取窗口设置…")) {
            let value = try await self.client.call(["action":"windowSnapshot"], as: WindowResponse.self).window
            self.adoptWindow(value, reload: true)
        }
    }
    /// 读回的窗口快照进页面。有未保存修改时草稿和它依据的摘要都不动：文件若已被别处改过，保存时引擎照常报冲突。
    /// 没有未保存修改时，文件变了（或本来就是重新读取）就按文件重建草稿。
    func adoptWindow(_ value: WindowSnapshot, reload: Bool = false) {
        if windowDirty, let base = window?.digest {
            var kept = value; kept.digest = base
            window = kept
            return
        }
        let changed = value.digest != window?.digest
        window = value
        guard reload || changed else { return }
        var draft = WindowDraft()
        for spec in value.settingSpecs { draft.settings[spec.key] = value.settings[spec.key]?.text ?? "" }
        draft.hotkeys = value.hotkeys; draft.rules = value.rules
        windowDraft = draft; windowSaved = draft
    }
    func saveWindow(applyNow: Bool) {
        guard let window else { return }
        let sent = windowDraft   // 保存途中还能继续改，只有送出去的这份算已保存
        let settings = sent.settings.filter { !$0.value.isEmpty }
        let req: [String: Any] = ["action":"windowSave","digest":window.digest,"applyNow":applyNow,
            "settings":settings,"hotkeys":sent.hotkeys.map(\.payload),"rules":sent.rules.map(\.payload)]
        run(applyNow ? L10n.text("保存并在运行中的 yabai / skhd 生效…") : L10n.text("保存窗口设置…")) {
            let result = try await self.client.call(req, as: WindowSaveResponse.self)
            self.message = result.message
            self.window?.digest = result.digest; self.windowSaved = sent
            if let failed = result.liveErrors, !failed.isEmpty {
                self.error = ([L10n.text("已保存，但以下内容没有立即生效：")] + failed.map(L10n.text)).joined(separator: "\n")
            }
            let value = try await self.client.call(["action":"windowSnapshot"], as: WindowResponse.self).window
            self.adoptWindow(value)
        }
    }
    func windowService(_ name: String, start: Bool) {
        run(start ? L10n.text("启动 \(name)…") : L10n.text("停止 \(name)…")) {
            let result = try await self.client.call(["action":"windowService","service":name,"start":start], as: MessageResponse.self)
            self.message = result.message
            try? await Task.sleep(for: .milliseconds(600))
            let value = try await self.client.call(["action":"windowSnapshot"], as: WindowResponse.self).window
            self.adoptWindow(value)
        }
    }
    /// 与其他工具的全局键冲突（skhd 是全局热键）。判定规则只在引擎（localkeys.clash_key）：
    /// 快照给每行算好 clash，录制键与窗口快照里的键本身就是同一规范写法，这里只比较字符串。
    func conflicts(for key: String) -> [KeyBinding] {
        guard !key.isEmpty else { return [] }
        return (snapshot?.keys ?? []).filter { row in
            row.clash == key && (row.profile == nil || row.profile == profile)
        }
    }
    func reveal(_ path: String) {
        if let revealHook { revealHook(path); return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath:path)])
    }
    func open(_ url: String) {
        guard let value = URL(string:url) else { return }
        if let openHook { openHook(value); return }
        NSWorkspace.shared.open(value)
    }
    /// 本页搜索框接键盘（⌘F 在快捷键页、应用设置页就是它）。
    func focusSearch() { searchFocusTick += 1 }
    func installHomebrew() {
        run(L10n.text("下载 Homebrew 官方安装包…")) {
            if self.demo { throw EngineError.message(L10n.text("演示目录不会安装本机软件。")) }
            let url = URL(string:"https://github.com/Homebrew/brew/releases/latest/download/Homebrew.pkg")!
            let (temp,response) = try await URLSession.shared.download(from:url)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw EngineError.message(L10n.text("下载未成功，请检查网络后重试，或打开 Homebrew 官网。")) }
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("MacKit-Homebrew-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
            let pkg = folder.appendingPathComponent("Homebrew.pkg")
            try FileManager.default.moveItem(at:temp,to:pkg)
            // The system Installer validates the signed package and asks for privileges.
            guard NSWorkspace.shared.open(pkg) else { throw EngineError.message(L10n.text("无法打开系统安装器，请从 Homebrew 官网安装。")) }
            self.message = L10n.text("在系统安装器完成 Homebrew 安装后，回到这里点“刷新”。管理员密码只在系统安装器输入。")
        }
    }
}
