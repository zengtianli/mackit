#if APP_STORE
import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct StoreTemplate: Decodable, Identifiable {
    let id: String
    let path: String
    let content: String
}

struct StoreCatalog: Decodable {
    let version: String
    let keys: [KeyBinding]
    let profiles: [String: [String]]
    let templates: [StoreTemplate]
    let license: String
    let thirdParty: String
}

struct ConfigurationDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.plainText] }
    var text: String
    init(text: String) { self.text = text }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents, let text = String(data: data, encoding: .utf8) else {
            throw CocoaError(.fileReadInapplicableStringEncoding)
        }
        self.text = text
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}

@MainActor final class StoreModel: ObservableObject {
    @Published var page = "keys"
    @Published var query = ""
    @Published var component = "all"
    @Published var profile = "developer"
    @Published var advanced = false
    @Published var templateID: String?
    @Published var error = ""
    @Published private(set) var drafts: [String: String] = [:]
    @Published private(set) var draftsReadable = true
    let catalog: StoreCatalog?
    let draftsURL: URL

    init(draftsURL: URL? = nil) {
        self.draftsURL = draftsURL ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MacKit/StoreDrafts.json")
        do {
            guard let url = Bundle.main.url(forResource: "Catalog", withExtension: "json") else {
                throw CocoaError(.fileNoSuchFile)
            }
            catalog = try JSONDecoder().decode(StoreCatalog.self, from: Data(contentsOf: url))
        } catch { catalog = nil; self.error = "无法读取内置配置：\(error.localizedDescription)" }
        templateID = catalog?.templates.first?.id
        if FileManager.default.fileExists(atPath: self.draftsURL.path) {
            do { drafts = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: self.draftsURL)) }
            catch { draftsReadable = false; self.error = "草稿文件未能读取，原文件已保留：\(error.localizedDescription)" }
        }
    }
    var selectedTemplate: StoreTemplate? { catalog?.templates.first { $0.id == templateID } }
    var editor: String { selectedTemplate.map { drafts[$0.id] ?? $0.content } ?? "" }
    var hasDraft: Bool { templateID.map { drafts[$0] != nil } ?? false }
    var components: [String] { Set(catalog?.keys.map(\.component) ?? []).sorted() }
    var filteredKeys: [KeyBinding] {
        (catalog?.keys ?? []).filter {
            (advanced || !$0.advanced || !query.isEmpty) && (component == "all" || $0.component == component)
            && ($0.profile == nil || $0.profile == profile)
            && (query.isEmpty || [$0.key, $0.description, $0.source, $0.component].joined(separator: " ").localizedCaseInsensitiveContains(query))
        }
    }
    func saveDraft(_ text: String?) {
        guard let id = templateID else { return }
        // A malformed draft file is never silently overwritten by an edit.
        guard draftsReadable else { return }
        var next = drafts
        next[id] = text
        do {
            try FileManager.default.createDirectory(at: draftsURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(next).write(to: draftsURL, options: .atomic)
            drafts = next
            error = ""
        } catch { self.error = "草稿保存失败：\(error.localizedDescription)" }
    }
    func importText(from url: URL) {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        do { saveDraft(try String(contentsOf: url, encoding: .utf8)) }
        catch { self.error = "导入失败：\(error.localizedDescription)" }
    }
}

struct StoreContentView: View {
    @EnvironmentObject var model: StoreModel
    @State private var exporting = false
    @State private var importing = false
    @State private var restoring = false
    @State private var exportDocument = ConfigurationDocument(text: "")
    @State private var exportName = "config.txt"

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "shippingbox.fill").font(.largeTitle).foregroundStyle(.blue)
                VStack(alignment: .leading) {
                    Text("MacKit · 配置助手").font(.title2.bold())
                    Text("快捷键检索 · 配置模板 · 本地草稿与导出").foregroundStyle(.secondary)
                }
                Spacer()
                Text("TestFlight 沙盒版").font(.caption.bold()).padding(8).background(.blue.opacity(0.1), in: Capsule())
            }
            Text("此版本提供内置配置参考与编辑，不读取或修改本机已安装配置，不安装软件、创建命令链接或启停窗口服务。导出的模板需在目标软件中手动配置。")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if !model.error.isEmpty { Text(model.error).foregroundStyle(.red).textSelection(.enabled) }
            Picker("页面", selection: $model.page) {
                Text("快捷键").tag("keys")
                Text("配置模板").tag("templates")
                Text("版本与说明").tag("about")
            }.pickerStyle(.segmented).labelsHidden()
            Group {
                switch model.page {
                case "templates": templates
                case "about": about
                default: keys
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(20).frame(minWidth: 960, minHeight: 700)
        .background(Color(nsColor: .windowBackgroundColor))
        .fileExporter(isPresented: $exporting, document: exportDocument, contentType: .plainText, defaultFilename: exportName) { result in
            if case .failure(let error) = result { model.error = "导出失败：\(error.localizedDescription)" }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.plainText, .json, .data]) { result in
            switch result { case .success(let url): model.importText(from: url)
            case .failure(let error): model.error = "导入失败：\(error.localizedDescription)" }
        }
        .confirmationDialog("用内置模板替换当前草稿？", isPresented: $restoring) {
            Button("恢复内置模板", role: .destructive) { model.saveDraft(nil) }
        }
    }
    private var keys: some View {
        VStack(spacing: 12) {
            HStack {
                TextField("搜索按键、动作或来源", text: $model.query).textFieldStyle(.roundedBorder)
                Picker("预设", selection: $model.profile) {
                    Text("Developer").tag("developer"); Text("Tianli").tag("tianli")
                }.frame(width: 190)
                Picker("组件", selection: $model.component) {
                    Text("全部").tag("all")
                    ForEach(model.components, id: \.self) { Text($0).tag($0) }
                }.frame(width: 200)
            }
            HStack {
                Text("\(model.filteredKeys.count) 条快捷键 · 内置参考，未读取本机自定义键位").foregroundStyle(.secondary)
                Spacer()
                Toggle("显示高级键位", isOn: $model.advanced)
            }.font(.callout)
            Table(model.filteredKeys) {
                TableColumn("组件", value: \.component).width(min: 90, ideal: 110, max: 140)
                TableColumn("按键", value: \.key).width(min: 160, ideal: 240, max: 320)
                TableColumn("动作", value: \.description)
                TableColumn("模式", value: \.mode).width(min: 60, ideal: 80, max: 110)
            }.overlay {
                if model.filteredKeys.isEmpty { Text("没有匹配的快捷键").foregroundStyle(.secondary) }
            }
        }.padding(12)
    }
    private var templates: some View {
        HSplitView {
            List(selection: $model.templateID) {
                ForEach(model.catalog?.templates ?? []) { template in
                    VStack(alignment: .leading) {
                        Text(template.id).font(.headline)
                        Text(template.path).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }.padding(.vertical, 3).tag(template.id)
                }
            }.frame(minWidth: 210, idealWidth: 250, maxWidth: 320)
            VStack(alignment: .leading, spacing: 10) {
                if let template = model.selectedTemplate {
                    Text(template.path).font(.headline).textSelection(.enabled)
                    Text("这是配置文件模板。依赖同组件中的其他文件时，需要完整配置环境；单个导出文件不会自动安装或生效。")
                        .font(.callout).foregroundStyle(.secondary)
                    HStack {
                        Button("导入为草稿…") { importing = true }
                        Button("导出当前配置…") {
                            exportDocument = ConfigurationDocument(text: model.editor)
                            exportName = URL(fileURLWithPath: template.path).lastPathComponent
                            exporting = true
                        }.keyboardShortcut("s")
                        Button("恢复内置模板…") { restoring = true }.disabled(!model.hasDraft)
                        Spacer()
                    }
                    Text(model.hasDraft ? "草稿已自动保存在此 App 的沙盒内" : "内置模板 · 编辑后自动保存草稿")
                        .font(.caption).foregroundStyle(.secondary)
                    TextEditor(text: Binding(get: { model.editor }, set: { model.saveDraft($0) }))
                        .font(.system(.body, design: .monospaced)).border(Color(nsColor: .separatorColor))
                        .disabled(!model.draftsReadable)
                } else { Text("选择一个配置模板").foregroundStyle(.secondary) }
            }.padding(12).frame(minWidth: 580)
        }.padding(8)
    }
    private var about: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("MacKit \(model.catalog?.version ?? "") (\(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""))").font(.title2.bold())
                Text("无需登录，全部内容在本地处理。更新由 TestFlight / App Store 客户端提供。")
                Text("下载版另有配置安装与恢复、Homebrew 依赖安装、窗口服务控制、修改其他 App 的语言、命令行和自带更新功能；这些能力未包含在当前内测包中。")
                Text("内置快捷键与模板来自同一版本的 MacKit 配置源；不会扫描本机软件、Keyboard Maestro 或个人覆盖文件。草稿仅存于本 App 容器，不进行云端同步。")
                Text("代码与内容来源").font(.headline)
                Text(model.catalog?.license ?? "").textSelection(.enabled)
                Text(model.catalog?.thirdParty ?? "").font(.callout).textSelection(.enabled)
            }.frame(maxWidth: .infinity, alignment: .leading).padding(16)
        }
    }
}

struct MacKitStoreApp: App {
    @StateObject private var model = StoreModel()
    var body: some Scene {
        Window("MacKit · 配置助手", id: "main") {
            StoreContentView().environmentObject(model)
        }.defaultSize(width: 1100, height: 780).windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandMenu("MacKit") {
                Button("快捷键") { model.page = "keys" }.keyboardShortcut("1")
                Button("配置模板") { model.page = "templates" }.keyboardShortcut("2")
                Button("版本与说明") { model.page = "about" }.keyboardShortcut("3")
            }
        }
    }
}

@main enum MacKitStoreMain {
    static func main() {
        guard CommandLine.arguments.contains("--ui-self-test") else { MacKitStoreApp.main(); return }
        MainActor.assumeIsolated {
            let app = NSApplication.shared
            app.setActivationPolicy(.prohibited)
            Task { await StoreSelfTest.run() }
            app.run()
        }
    }
}
#endif
