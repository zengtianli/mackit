import AppKit
import SwiftUI

struct FileImportPlan: Decodable {
    let kind: String
    let formats: [String]
    let files: [String]
    let skipped: [String]
    let name: String
    let token: String
}

struct FileImportResult: Decodable {
    let imported: Bool
    let destination: String?
}

@MainActor final class FileImportController: ObservableObject {
    struct Review: Identifiable {
        let id = UUID()
        let paths: [String]
        let plan: FileImportPlan
    }
    @Published var review: Review?
    @Published var name = ""
    @Published var lastDestination: URL?

    func choose(in model: AppModel) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = L10n.text("预览导入")
        panel.begin { if $0 == .OK { _ = self.receive(panel.urls, in: model) } }
    }

    @discardableResult func receive(_ urls: [URL], in model: AppModel) -> Bool {
        guard !model.readOnly, !model.busy, !model.preferencesPending, !model.dirty, !model.windowDirty,
              !urls.isEmpty, urls.allSatisfy(\.isFileURL), review == nil else { return false }
        let paths = urls.map(\.path)
        model.run(L10n.text("预览导入")) {
            let plan = try await model.client.call(["action": "importPreview", "paths": paths], as: FileImportPlan.self)
            self.name = plan.name
            self.review = Review(paths: paths, plan: plan)
        }
        return true
    }

    func confirm(_ review: Review, in model: AppModel) {
        guard !model.busy, !model.dirty, !model.windowDirty, !model.preferencesPending else { return }
        self.review = nil
        let name = self.name
        model.run(L10n.text("导入文件")) {
            let result = try await model.client.call(["action": "importApply", "paths": review.paths,
                "name": name, "token": review.plan.token], as: FileImportResult.self)
            if let path = result.destination {
                self.lastDestination = URL(fileURLWithPath: path, isDirectory: true)
                model.message = L10n.text("材料已存入收件夹") + " · " + path
            } else {
                try await model.refreshSnapshot(reset: true)
                model.message = L10n.text("已导入设置")
            }
        }
    }
}

struct FileImportReview: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var controller: FileImportController
    let review: FileImportController.Review
    private var plan: FileImportPlan { review.plan }
    private var formats: String {
        plan.formats.map {
            switch $0 {
            case "folder": return L10n.text("文件夹")
            case "file": return L10n.text("文件")
            default: return $0.uppercased()
            }
        }.joined(separator: ", ")
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L10n.text("预览导入")).font(.title2.bold())
            Text(formats + " · " + L10n.text(plan.kind == "settings" ? "MacKit 设置" : "原始材料"))
            if plan.kind == "settings" {
                Text(L10n.text("导入会替换本机的可迁移设置，旧设置会自动备份。"))
            } else {
                Text(L10n.text("材料将存入本机收件夹，同名文件夹的旧内容会备份。"))
                TextField(L10n.text("收件夹名称"), text: $controller.name)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    Text(L10n.text("将导入")).font(.headline)
                    ForEach(plan.files, id: \.self) { Text(verbatim: $0) }
                    Text(L10n.text("跳过的项目")).font(.headline).padding(.top, 8)
                    if plan.skipped.isEmpty { Text(L10n.text("无")).foregroundStyle(.secondary) }
                    ForEach(Array(plan.skipped.enumerated()), id: \.offset) { _, item in Text(verbatim: item) }
                }.frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
            }.frame(minHeight: 100, maxHeight: 280)
            HStack {
                Spacer()
                Button(L10n.text("取消")) { controller.review = nil }.keyboardShortcut(.cancelAction)
                Button(L10n.text("导入文件")) { controller.confirm(review, in: model) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(plan.kind != "settings" && controller.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.padding(20).frame(width: 500)
    }
}
