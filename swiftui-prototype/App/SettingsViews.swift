import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - 设置页

struct SettingsView: View {
    @ObservedObject var store: Store
    @ObservedObject var lock: LockManager

    @State private var reminderEnabled = ReminderService.isEnabled
    @State private var exportURL: URL?
    @State private var showExporter = false
    @State private var showImporter = false
    @State private var pendingImport: (url: URL, manifest: BackupManifest)?
    @State private var alertTitle = ""
    @State private var alertMessage = ""
    @State private var showAlert = false
    @State private var toast: String?

    private var hiddenCount: Int {
        store.documents.filter { $0.hidden && $0.deletedAt == nil }.count
    }
    private var trashCount: Int {
        store.documents.filter { $0.deletedAt != nil }.count
    }

    var body: some View {
        NavigationStack {
            List {
                Section("安全") {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("应用锁")
                        Text(lock.faceIDEnabled
                             ? "始终开启：每次打开应用或从后台返回时都需要验证身份"
                             : "面容 ID 已关闭：打开应用直接进入首页，无需验证")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Toggle(isOn: Binding(
                        get: { lock.faceIDEnabled },
                        set: { lock.faceIDEnabled = $0 }
                    )) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(lock.biometryName)
                            Text(lock.faceIDEnabled
                                 ? "打开应用时优先验证；\(lock.biometryName)不可用时用密码解锁"
                                 : "已关闭：打开应用不再验证\(lock.biometryName)，直接进入首页")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    if lock.hasPIN {
                        NavigationLink {
                            ChangePINView(lock: lock)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("修改解锁密码")
                                Text("面容 ID 不可用时用密码解锁")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                Section("提醒") {
                    Toggle(isOn: $reminderEnabled) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("到期提醒")
                            Text("到期前 30 天、7 天、1 天本地提醒")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .onChange(of: reminderEnabled) { enabled in
                        UserDefaults.standard.set(enabled, forKey: ReminderService.enabledKey)
                        if enabled { ReminderService.requestAuthorization() }
                        ReminderService.rescheduleAll(store: store)
                    }
                }

                Section("卡片管理") {
                    NavigationLink {
                        MembersView(store: store)
                    } label: {
                        settingsRow("成员管理", "查看与添加家庭成员", "person.2")
                    }
                    NavigationLink {
                        HiddenView(store: store)
                    } label: {
                        settingsRow("已隐藏",
                                    hiddenCount == 0 ? "暂无已隐藏的卡片" : "\(hiddenCount) 张",
                                    "eye.slash")
                    }
                    NavigationLink {
                        TrashView(store: store)
                    } label: {
                        settingsRow("最近删除",
                                    trashCount == 0 ? "暂无删除的卡片" : "\(trashCount) 张 · 30 天内可恢复",
                                    "trash")
                    }
                }

                Section("数据迁移") {
                    Button {
                        exportBackup()
                    } label: {
                        settingsRow("导出备份", "把全部证件、照片和原 PDF 打包，通过隔空投送发到新手机", "square.and.arrow.up")
                    }
                    Button {
                        showImporter = true
                    } label: {
                        settingsRow("导入备份", "从收到的备份文件恢复，会覆盖本机现有数据", "square.and.arrow.down")
                    }
                }

                Section("关于") {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("证件夹夹")
                        Text("所有证件照片与信息只保存在本机，不联网、不上传、不备份到云端。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    HStack {
                        Text("版本")
                        Spacer()
                        Text("1.0.0").foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("设置")
            .overlay(alignment: .bottom) {
                if let toast {
                    Text(toast)
                        .font(.subheadline)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(Capsule().fill(Color.black.opacity(0.75)))
                        .foregroundStyle(.white)
                        .padding(.bottom, 24)
                }
            }
            .sheet(isPresented: $showExporter) {
                if let exportURL {
                    SettingsActivitySheet(items: [exportURL])
                }
            }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [.zip]) { result in
                handleImportSelection(result)
            }
            .alert("导入会覆盖现有数据", isPresented: Binding(
                get: { pendingImport != nil },
                set: { if !$0 { pendingImport = nil } }
            )) {
                Button("取消", role: .cancel) { pendingImport = nil }
                Button("导入并覆盖", role: .destructive) {
                    if let pending = pendingImport {
                        pendingImport = nil
                        performImport(url: pending.url)
                    }
                }
            } message: {
                if let pending = pendingImport {
                    Text("本机已有 \(store.documents.count) 张证件，导入后会被备份里的 \(pending.manifest.counts.documents) 张证件替换。导入前会自动备份一份本机现有数据。确定导入吗？")
                }
            }
            .alert(alertTitle, isPresented: $showAlert) {
                Button("知道了", role: .cancel) {}
            } message: {
                Text(alertMessage)
            }
        }
    }

    private func settingsRow(_ title: String, _ subtitle: String, _ symbol: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .foregroundStyle(.secondary)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundStyle(.primary)
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func exportBackup() {
        do {
            exportURL = try BackupService.exportBackup(store: store, appVersion: "1.0.0")
            showExporter = true
        } catch {
            showError(title: "导出备份失败", error: error)
        }
    }

    private func handleImportSelection(_ result: Result<URL, Error>) {
        switch result {
        case .failure(let error):
            showError(title: "无法导入这个备份", error: error)
        case .success(let url):
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let manifest = try BackupService.inspect(url: url)
                if store.documents.isEmpty {
                    performImport(url: url)
                } else {
                    // 拷到临时目录，确认弹窗期间文件选择器的安全域可能失效
                    let copy = FileManager.default.temporaryDirectory
                        .appendingPathComponent("import-\(UUID().uuidString).zip")
                    try? FileManager.default.copyItem(at: url, to: copy)
                    pendingImport = (url: copy, manifest: manifest)
                }
            } catch {
                showError(title: "无法导入这个备份", error: error)
            }
        }
    }

    private func performImport(url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let result = try BackupService.importBackup(url: url, store: store)
            store.reload()
            ReminderService.rescheduleAll(store: store)
            showToast("已导入 \(result.documents) 张证件")
        } catch {
            showError(title: "导入备份失败", error: error)
        }
    }

    private func showError(title: String, error: Error) {
        alertTitle = title
        if let backupError = error as? BackupError, case .message(let message) = backupError {
            alertMessage = message
        } else {
            alertMessage = error.localizedDescription
        }
        showAlert = true
    }

    private func showToast(_ text: String) {
        toast = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            if toast == text { toast = nil }
        }
    }
}

/// 系统分享菜单（文件内私有）。
private struct SettingsActivitySheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

// MARK: - 小卡片列表行（文件内私有）

private struct SettingsDocRow: View {
    let doc: DocumentRecord
    let store: Store
    var subtitle: String?

    private var typeName: String {
        store.types.first { $0.id == doc.typeId }?.name ?? "其他"
    }

    private var accent: Color { Palettes.palette(for: doc.typeId).accent }

    var body: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 8)
                .fill(accent)
                .frame(width: 44, height: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(typeName).font(.body)
                Text(subtitle ?? "\(doc.label) · \(maskNumber(doc.number))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
        }
        .padding(.vertical, 2)
    }
}

// MARK: - 成员管理

struct MembersView: View {
    @ObservedObject var store: Store
    @State private var showAdd = false
    @State private var newName = ""

    private var sortedMembers: [Member] {
        store.members.sorted {
            if $0.isPrimary != $1.isPrimary { return $0.isPrimary }
            return $0.createdAt < $1.createdAt
        }
    }

    var body: some View {
        List {
            if sortedMembers.isEmpty {
                VStack(spacing: 6) {
                    Text("暂无成员").font(.headline)
                    Text("添加成员后可按成员筛选证件")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
            } else {
                ForEach(sortedMembers, id: \.id) { member in
                    HStack(spacing: 12) {
                        Image(systemName: "person.circle")
                            .font(.title3)
                            .foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(member.name)
                            if member.isPrimary {
                                Text("主成员").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        if member.isPrimary {
                            Text("主成员")
                                .font(.caption2)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Capsule().fill(Color.secondary.opacity(0.15)))
                        }
                    }
                }
            }
            Button {
                newName = ""
                showAdd = true
            } label: {
                Label("添加成员", systemImage: "plus")
            }
        }
        .navigationTitle("成员管理")
        .navigationBarTitleDisplayMode(.inline)
        .alert("添加成员", isPresented: $showAdd) {
            TextField("如：宝宝、妈妈", text: $newName)
            Button("取消", role: .cancel) {}
            Button("添加") {
                let name = String(newName.trimmingCharacters(in: .whitespaces).prefix(8))
                if !name.isEmpty { store.addMember(name: name) }
            }
        } message: {
            Text("成员名字")
        }
    }
}

// MARK: - 已隐藏

struct HiddenView: View {
    @ObservedObject var store: Store
    @State private var toast: String?

    private var hiddenDocs: [DocumentRecord] {
        store.documents
            .filter { $0.hidden && $0.deletedAt == nil }
            .sorted {
                if $0.sortOrder != $1.sortOrder { return $0.sortOrder < $1.sortOrder }
                return $0.updatedAt > $1.updatedAt
            }
    }

    var body: some View {
        List {
            if hiddenDocs.isEmpty {
                VStack(spacing: 6) {
                    Text("暂无已隐藏的卡片").font(.headline)
                    Text("在首页左滑卡片点“隐藏”，可在这里恢复")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
            } else {
                ForEach(hiddenDocs, id: \.id) { doc in
                    HStack {
                        NavigationLink {
                            DocumentDetailView(documentId: doc.id, store: store)
                        } label: {
                            SettingsDocRow(doc: doc, store: store)
                        }
                        Button("取消隐藏") {
                            store.setHidden(id: doc.id, hidden: false)
                            showToast("已恢复到首页")
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }
        }
        .navigationTitle("已隐藏")
        .navigationBarTitleDisplayMode(.inline)
        .overlay(alignment: .bottom) { toastView }
    }

    @ViewBuilder
    private var toastView: some View {
        if let toast {
            Text(toast)
                .font(.subheadline)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(Capsule().fill(Color.black.opacity(0.75)))
                .foregroundStyle(.white)
                .padding(.bottom, 24)
        }
    }

    private func showToast(_ text: String) {
        toast = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
            if toast == text { toast = nil }
        }
    }
}

// MARK: - 最近删除

struct TrashView: View {
    @ObservedObject var store: Store
    @State private var purgeTarget: DocumentRecord?
    @State private var toast: String?

    private var trashDocs: [DocumentRecord] {
        store.documents
            .filter { $0.deletedAt != nil }
            .sorted { ($0.deletedAt ?? .distantPast) > ($1.deletedAt ?? .distantPast) }
    }

    var body: some View {
        List {
            if trashDocs.isEmpty {
                VStack(spacing: 6) {
                    Text("暂无删除的卡片").font(.headline)
                    Text("删除的卡片会在这里保留 30 天，逾期自动彻底删除")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
            } else {
                ForEach(trashDocs, id: \.id) { doc in
                    VStack(alignment: .leading, spacing: 8) {
                        SettingsDocRow(doc: doc, store: store,
                                       subtitle: "\(doc.label) · \(remainingText(doc))")
                        HStack(spacing: 12) {
                            Button("恢复") {
                                store.restore(id: doc.id)
                                ReminderService.rescheduleAll(store: store)
                                showToast("已恢复到首页")
                            }
                            .buttonStyle(.bordered)
                            Button("彻底删除", role: .destructive) {
                                purgeTarget = doc
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .navigationTitle("最近删除")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            store.purgeExpiredTrash()
        }
        .alert("彻底删除「\(typeName(purgeTarget))」？", isPresented: Binding(
            get: { purgeTarget != nil },
            set: { if !$0 { purgeTarget = nil } }
        )) {
            Button("取消", role: .cancel) { purgeTarget = nil }
            Button("彻底删除", role: .destructive) {
                if let doc = purgeTarget {
                    store.purge(id: doc.id)
                    ReminderService.cancel(documentId: doc.id)
                    showToast("已彻底删除")
                }
                purgeTarget = nil
            }
        } message: {
            Text("将立即销毁这张证件及其全部照片，此操作无法恢复。")
        }
        .overlay(alignment: .bottom) {
            if let toast {
                Text(toast)
                    .font(.subheadline)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(Capsule().fill(Color.black.opacity(0.75)))
                    .foregroundStyle(.white)
                    .padding(.bottom, 24)
            }
        }
    }

    private func typeName(_ doc: DocumentRecord?) -> String {
        guard let doc else { return "" }
        return store.types.first { $0.id == doc.typeId }?.name ?? "其他"
    }

    private func remainingText(_ doc: DocumentRecord) -> String {
        guard let deletedAt = doc.deletedAt else { return "" }
        let calendar = Calendar.current
        let elapsed = calendar.dateComponents(
            [.day],
            from: calendar.startOfDay(for: deletedAt),
            to: calendar.startOfDay(for: Date())
        ).day ?? 0
        let remaining = 30 - elapsed
        return remaining <= 0 ? "今天到期" : "剩余 \(remaining) 天"
    }

    private func showToast(_ text: String) {
        toast = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
            if toast == text { toast = nil }
        }
    }
}
