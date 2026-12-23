import SwiftUI
import UIKit
import UniformTypeIdentifiers
import SQLite3

// MARK: - 设置页

struct SettingsView: View {
    @ObservedObject var store: Store
    @ObservedObject var lock: LockManager
    @ObservedObject private var themeStore = CardThemeStore.shared

    @State private var reminderEnabled = ReminderService.isEnabled
    @State private var showCreateType = false
    @State private var newTypeName = ""
    @State private var renameTarget: DocType?
    @State private var renameText = ""
    @State private var deleteTypeTarget: DocType?
    @State private var showDeleteAllConfirm = false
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

    /// 自定义类型（内置不显示、不可改删），按排序号排列。
    private var customTypes: [DocType] {
        store.types.filter { !$0.isBuiltin }
            .sorted { $0.sortOrder < $1.sortOrder }
    }

    /// 版本号+构建号读 Bundle，读不到不显示（不写死）。
    private var versionFooterText: String? {
        guard let version = Bundle.main.object(
                forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
              !version.isEmpty,
              let build = Bundle.main.object(
                forInfoDictionaryKey: "CFBundleVersion") as? String,
              !build.isEmpty else { return nil }
        return "版本号 v\(version)（构建 \(build)）"
    }

    private var bundleVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString")
            as? String ?? ""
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
                    if lock.biometryAvailable {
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
                    } else {
                        // 未录入生物识别：隐藏开关，只显示说明（Flutter 口径）。
                        VStack(alignment: .leading, spacing: 2) {
                            Text(lock.biometryName)
                            Text(lock.faceIDEnabled
                                 ? "未录入\(lock.biometryName)，将使用密码解锁；在系统设置中录入后自动启用"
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

                Section("卡片颜色") {
                    ForEach(CardColorTheme.allCases) { theme in
                        Button {
                            themeStore.setTheme(theme)
                        } label: {
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(theme.displayName)
                                        .foregroundStyle(.primary)
                                    Text(theme.subtitle)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                HStack(spacing: 4) {
                                    ForEach(Array(Palettes.themeSwatches(for: theme).enumerated()),
                                            id: \.offset) { _, color in
                                        RoundedRectangle(cornerRadius: 4)
                                            .fill(color)
                                            .frame(width: 18, height: 24)
                                            .overlay {
                                                RoundedRectangle(cornerRadius: 4)
                                                    .strokeBorder(Color.primary.opacity(0.12),
                                                                  lineWidth: 1)
                                            }
                                    }
                                }
                                if themeStore.theme == theme {
                                    Image(systemName: "checkmark")
                                        .font(.body.weight(.semibold))
                                        .foregroundStyle(.tint)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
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

                Section {
                    if customTypes.isEmpty {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("暂无自定义类型")
                            Text("新建类型后可在添加证件时选择")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        ForEach(customTypes) { type in
                            HStack(spacing: 12) {
                                RoundedRectangle(cornerRadius: 6)
                                    .fill(Palettes.palette(for: type.id).accent)
                                    .frame(width: 28, height: 20)
                                Text(type.name)
                                Spacer()
                                Button {
                                    renameTarget = type
                                    renameText = type.name
                                } label: {
                                    Image(systemName: "pencil")
                                }
                                .buttonStyle(.borderless)
                                .accessibilityLabel("重命名")
                                Button(role: .destructive) {
                                    // 类型下有证件（含已隐藏/最近删除）不可删。
                                    if store.documents.contains(where: { $0.typeId == type.id }) {
                                        showToast("该类型下还有证件，无法删除")
                                    } else {
                                        deleteTypeTarget = type
                                    }
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.borderless)
                                .accessibilityLabel("删除")
                            }
                        }
                    }
                } header: {
                    HStack {
                        Text("自定义证件类型")
                        Spacer()
                        Button("新建类型") {
                            newTypeName = ""
                            showCreateType = true
                        }
                        .font(.subheadline)
                        .textCase(nil)
                    }
                }

                Section("关于") {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("证件夹夹")
                        Text("所有证件照片与信息只保存在本机，不联网、不上传、不备份到云端。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Section("危险操作") {
                    Button(role: .destructive) {
                        showDeleteAllConfirm = true
                    } label: {
                        Text("删除全部数据")
                    }
                }

                if let versionFooterText {
                    Section {
                        Text(versionFooterText)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .listRowBackground(Color.clear)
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
            .alert("新建证件类型", isPresented: $showCreateType) {
                TextField("如：结婚证、房产证", text: $newTypeName)
                Button("取消", role: .cancel) {}
                Button("创建") {
                    let name = String(newTypeName
                        .trimmingCharacters(in: .whitespacesAndNewlines).prefix(10))
                    if !name.isEmpty {
                        _ = store.addCustomType(name: name)
                        showToast("已创建类型「\(name)」")
                    }
                }
            } message: {
                Text("类型名称")
            }
            .alert("重命名类型", isPresented: Binding(
                get: { renameTarget != nil },
                set: { if !$0 { renameTarget = nil } }
            )) {
                TextField("类型名称", text: $renameText)
                Button("取消", role: .cancel) { renameTarget = nil }
                Button("保存") {
                    if let target = renameTarget {
                        let name = String(renameText
                            .trimmingCharacters(in: .whitespacesAndNewlines).prefix(10))
                        if !name.isEmpty && name != target.name {
                            if SettingsDatabase.renameType(store: store, id: target.id, name: name) {
                                store.reload()
                                showToast("已重命名为「\(name)」")
                            } else {
                                showToast("重命名失败，请重试")
                            }
                        }
                    }
                    renameTarget = nil
                }
            } message: {
                Text("类型名称")
            }
            .alert("删除类型「\(deleteTypeTarget?.name ?? "")」？", isPresented: Binding(
                get: { deleteTypeTarget != nil },
                set: { if !$0 { deleteTypeTarget = nil } }
            )) {
                Button("取消", role: .cancel) { deleteTypeTarget = nil }
                Button("删除", role: .destructive) {
                    if let target = deleteTypeTarget {
                        if store.documents.contains(where: { $0.typeId == target.id }) {
                            showToast("该类型下还有证件，无法删除")
                        } else if SettingsDatabase.deleteType(store: store, id: target.id) {
                            store.reload()
                            showToast("已删除类型「\(target.name)」")
                        } else {
                            showToast("删除失败，请重试")
                        }
                    }
                    deleteTypeTarget = nil
                }
            } message: {
                Text("该类型下不能有任何证件，否则无法删除。")
            }
            .alert("删除全部数据？", isPresented: $showDeleteAllConfirm) {
                Button("取消", role: .cancel) {}
                Button("全部删除", role: .destructive) {
                    deleteAllData()
                }
            } message: {
                Text("将删除所有证件、照片和自定义类型，此操作无法恢复。应用锁设置不受影响。")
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

    /// 删除全部数据：取消提醒 + 清证件/照片/自定义类型 + 删照片与原 PDF 文件。
    /// 应用锁（PIN/面容 ID 开关）与成员不受影响。
    private func deleteAllData() {
        ReminderService.cancelAll()
        let ok = SettingsDatabase.deleteAllData(store: store)
        store.reload()
        showToast(ok ? "已删除全部数据" : "删除失败，请重试")
    }

    private func exportBackup() {
        do {
            exportURL = try BackupService.exportBackup(store: store, appVersion: bundleVersion)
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

// MARK: - 设置页直写数据库（Store 未提供改名/删类型/清空接口时的兜底）
//
// Database.swift 不在本路可改范围内，故这里用第二条 SQLite 连接写同一库文件，
// 写完 store.reload() 刷新。后续若 Store 增加 renameCustomType /
// deleteCustomType / deleteAll 接口，应改走 Store 并删除本段。

private enum SettingsDatabase {
    private static let sqliteTransient = unsafeBitCast(
        -1, to: sqlite3_destructor_type.self)

    static func renameType(store: Store, id: String, name: String) -> Bool {
        execute(store: store,
                sql: "UPDATE document_types SET name = ? WHERE id = ? AND is_builtin = 0",
                binds: [name, id])
    }

    static func deleteType(store: Store, id: String) -> Bool {
        execute(store: store,
                sql: "DELETE FROM document_types WHERE id = ? AND is_builtin = 0",
                binds: [id])
    }

    /// 清空证件/照片/自定义类型并删除全部照片与原 PDF 文件（成员保留）。
    static func deleteAllData(store: Store) -> Bool {
        let sql = """
        BEGIN IMMEDIATE;
        DELETE FROM photos;
        DELETE FROM documents;
        DELETE FROM document_types WHERE is_builtin = 0;
        COMMIT;
        """
        guard execScript(store: store, sql: sql) else {
            _ = execScript(store: store, sql: "ROLLBACK;")
            return false
        }
        let fm = FileManager.default
        for dir in [store.photosDir, store.pdfsDir] {
            if let items = try? fm.contentsOfDirectory(
                at: dir, includingPropertiesForKeys: nil) {
                for item in items {
                    try? fm.removeItem(at: item)
                }
            }
        }
        return true
    }

    private static func open(_ store: Store) -> OpaquePointer? {
        var db: OpaquePointer? = nil
        guard sqlite3_open(store.dbURL.path, &db) == SQLITE_OK else {
            if let db { sqlite3_close(db) }
            return nil
        }
        sqlite3_busy_timeout(db, 3000)
        return db
    }

    private static func execute(store: Store, sql: String, binds: [String]) -> Bool {
        guard let db = open(store) else { return false }
        defer { sqlite3_close(db) }
        var stmt: OpaquePointer? = nil
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK,
              let stmt else { return false }
        defer { sqlite3_finalize(stmt) }
        for (offset, value) in binds.enumerated() {
            sqlite3_bind_text(stmt, Int32(offset + 1), value, -1, sqliteTransient)
        }
        let result = sqlite3_step(stmt)
        return result == SQLITE_DONE || result == SQLITE_ROW
    }

    private static func execScript(store: Store, sql: String) -> Bool {
        guard let db = open(store) else { return false }
        defer { sqlite3_close(db) }
        var errorMessage: UnsafeMutablePointer<CChar>? = nil
        let result = sqlite3_exec(db, sql, nil, nil, &errorMessage)
        if let errorMessage { sqlite3_free(errorMessage) }
        return result == SQLITE_OK
    }
}
