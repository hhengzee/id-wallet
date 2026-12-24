import SwiftUI
import UIKit
import UniformTypeIdentifiers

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
    /// 备份导出/导入等待框文案（「正在导出备份…」/「正在导入备份…」），
    /// 非 nil 时全屏遮罩拦截操作，重活在后台队列执行不假死。
    @State private var busyText: String?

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
                if let databaseError = store.databaseError {
                    Section {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("数据库打开失败")
                                .foregroundStyle(.red)
                            Text(databaseError)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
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
                        ReminderService.setEnabled(enabled)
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
                                    // Flutter 口径：先弹确认，确认后再校验
                                    // 类型下是否还有证件（Store 判定）。
                                    deleteTypeTarget = type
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
            .navigationBarBackButtonHidden(busyText != nil)
            .onAppear {
                // 计数前先清理过期最近删除（Flutter 设置页计数口径），
                // 从子页返回时同样刷新。
                store.purgeExpiredTrash()
            }
            .overlay {
                if let busyText {
                    ZStack {
                        Color.black.opacity(0.25)
                            .ignoresSafeArea()
                        VStack(spacing: 12) {
                            ProgressView()
                            Text(busyText)
                                .font(.subheadline)
                        }
                        .padding(24)
                        .background(RoundedRectangle(cornerRadius: 16)
                            .fill(Color(.systemBackground)))
                    }
                }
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
            .sheet(isPresented: $showExporter) {
                if let exportURL {
                    SettingsActivitySheet(url: exportURL) {
                        // 分享结束（无论是否真发出）删临时 zip 并提示。
                        try? FileManager.default.removeItem(at: exportURL)
                        self.exportURL = nil
                        showToast("备份已分享，临时文件已删除")
                    }
                }
            }
            // 备份是 zip（id-wallet-backup-YYYYMMDD.zip），但经微信/文件
            // App 转手后扩展名可能丢失、UTI 变为动态类型，.zip/.archive/
            // .data 过滤仍会灰色不可选（真机已复现）。全放行 .item，
            // 选错文件由 inspect 的 manifest 校验报错兜底。
            .fileImporter(isPresented: $showImporter,
                          allowedContentTypes: [.item]) { result in
                handleImportSelection(result)
            }
            .alert("导入会覆盖现有数据", isPresented: Binding(
                get: { pendingImport != nil },
                set: { if !$0 { pendingImport = nil } }
            )) {
                Button("取消", role: .cancel) {
                    if let pending = pendingImport {
                        try? FileManager.default.removeItem(at: pending.url)
                    }
                    pendingImport = nil
                }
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
                            if store.renameCustomType(id: target.id, name: name) {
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
                        switch store.deleteCustomType(id: target.id) {
                        case .deleted:
                            showToast("已删除类型「\(target.name)」")
                        case .hasDocuments:
                            showToast("该类型下还有证件，无法删除")
                        case .failed:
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

    /// 删除全部数据（Flutter 口径）：取消提醒 + Store 清证件/照片/
    /// 成员/自定义类型并删照片与原 PDF 文件；内置类型保留、清后
    /// 成员为空（不立即重种）。应用锁（PIN/面容 ID 开关）不受影响。
    /// 确认文案与 Flutter 逐字一致（原文未提成员，照抄不增字）。
    private func deleteAllData() {
        ReminderService.cancelAll()
        let ok = store.deleteAllData()
        showToast(ok ? "已删除全部数据" : "删除失败，请重试")
    }

    /// 导出：等待框「正在导出备份…」，打包在后台队列执行，
    /// 完成后弹系统分享菜单（subject「证件夹夹备份」）。
    private func exportBackup() {
        guard busyText == nil else { return }
        if bundleVersion.isEmpty {
            alertTitle = "导出备份失败"
            alertMessage = "读不到应用版本号，请重试。"
            showAlert = true
            return
        }
        busyText = "正在导出备份…"
        let store = self.store
        let version = bundleVersion
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let url = try BackupService.exportBackup(
                    store: store, appVersion: version)
                DispatchQueue.main.async {
                    busyText = nil
                    exportURL = url
                    showExporter = true
                }
            } catch {
                DispatchQueue.main.async {
                    busyText = nil
                    showError(title: "导出备份失败", error: error)
                }
            }
        }
    }

    /// 选文件后：后台拷到临时目录并校验（等待框「正在导入备份…」）。
    /// 导入的是这份收到的副本：成功后 BackupService 删除它，
    /// 用户在「文件」里的原备份不受影响；取消确认也删副本。
    private func handleImportSelection(_ result: Result<URL, Error>) {
        switch result {
        case .failure(let error):
            showError(title: "无法导入这个备份", error: error)
        case .success(let url):
            guard busyText == nil else { return }
            busyText = "正在导入备份…"
            let store = self.store
            DispatchQueue.global(qos: .userInitiated).async {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                let copy = FileManager.default.temporaryDirectory
                    .appendingPathComponent(
                        "import-\(UUID().uuidString.lowercased()).zip")
                do {
                    try FileManager.default.copyItem(at: url, to: copy)
                    let manifest = try BackupService.inspect(url: copy)
                    DispatchQueue.main.async {
                        if store.documents.isEmpty {
                            performImport(url: copy)
                        } else {
                            busyText = nil
                            pendingImport = (url: copy, manifest: manifest)
                        }
                    }
                } catch {
                    try? FileManager.default.removeItem(at: copy)
                    DispatchQueue.main.async {
                        busyText = nil
                        showError(title: "无法导入这个备份", error: error)
                    }
                }
            }
        }
    }

    /// 导入：等待框「正在导入备份…」，整库替换在后台队列执行；
    /// 成功后收到的 zip 已被 BackupService 删除，按新库重排提醒。
    private func performImport(url: URL) {
        busyText = "正在导入备份…"
        let store = self.store
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let result = try BackupService.importBackup(url: url, store: store)
                DispatchQueue.main.async {
                    busyText = nil
                    store.reload()
                    ReminderService.rescheduleAll(store: store)
                    showToast("已导入 \(result.documents) 张证件")
                }
            } catch {
                // 失败保留原备份供重试，临时副本删掉不累积。
                try? FileManager.default.removeItem(at: url)
                DispatchQueue.main.async {
                    busyText = nil
                    store.reload()
                    showError(title: "导入备份失败", error: error)
                }
            }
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

/// 系统分享菜单（文件内私有）：subject「证件夹夹备份」，
/// 分享结束回调（无论是否真发出/取消）由调用方删临时 zip。
private struct SettingsActivitySheet: UIViewControllerRepresentable {
    let url: URL
    let onFinish: () -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(
            activityItems: [BackupShareItemSource(url: url)],
            applicationActivities: nil)
        controller.completionWithItemsHandler = { _, _, _, _ in
            onFinish()
        }
        return controller
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

/// 分享条目源：文件 URL + subject「证件夹夹备份」
/// （邮件等渠道用作主题，Flutter share_plus subject 口径）。
private final class BackupShareItemSource: NSObject, UIActivityItemSource {
    private let url: URL

    init(url: URL) {
        self.url = url
        super.init()
    }

    func activityViewControllerPlaceholderItem(
        _ activityViewController: UIActivityViewController) -> Any {
        return url
    }

    func activityViewController(
        _ activityViewController: UIActivityViewController,
        itemForActivityType activityType: UIActivity.ActivityType?) -> Any? {
        return url
    }

    func activityViewController(
        _ activityViewController: UIActivityViewController,
        subjectForActivityType activityType: UIActivity.ActivityType?) -> String {
        return "证件夹夹备份"
    }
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
                        // 已隐藏行不可点进详情（Flutter 口径），只能取消隐藏。
                        SettingsDocRow(doc: doc, store: store)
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
                    Text("最近删除为空").font(.headline)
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

