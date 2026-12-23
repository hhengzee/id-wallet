import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import UIKit

// 添加 / 编辑证件表单。接口按已定约定使用（Models / Store / OCRService /
// Validators / PhotoViews / ReminderService），不在此重定义。
// 行为对照 Flutter document_edit_screen.dart 与 spec-features §5、§7。

/// 表单内暂存的一张照片：已入库照片（existingId 非空）与本次新加照片统一展示，
/// 保存时才真正入库 / 删除 / 改标注，取消则丢弃暂存。
private struct PendingPhoto: Identifiable {
    let id: String               // 本地唯一 id（新照片为小写 UUID）
    var existingId: String?      // 已入库照片的 DocPhoto.id，新照片为 nil
    var image: UIImage?          // 已入库照片文件丢失时为 nil（占位显示）
    var label: String
    var originalLabel: String    // 已入库照片原标注，用于判断是否需要改标注
    var imageDirty: Bool         // 已入库照片被裁剪过：保存时换新文件（删旧加新）
}

struct DocumentEditView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store: Store

    private let original: DocumentRecord?
    private let documentId: String

    // MARK: 表单状态
    @State private var typeId: String?          // nil = 未分类
    @State private var memberId: String?
    @State private var label: String
    @State private var number: String
    @State private var issueDate: Date?
    @State private var expiryDate: Date?
    @State private var fieldValues: [String: String]
    @State private var fieldConfidence: [String: Double]
    @State private var notes: String
    @State private var ocrText: String
    @State private var debugText: String = ""   // 识别原文（调试文本，只存内存）
    @State private var sourcePdfPath: String?   // 暂存的原 PDF 文件名
    private let originalSourcePdfPath: String?
    @State private var replacedSourcePdfPath: String?  // 被新 PDF 替换的旧文件，保存后删

    @State private var photos: [PendingPhoto]
    @State private var removedExistingIds: [String] = []

    @State private var isBusy = false           // 识别 / 导入中
    @State private var confirmedWithIssues = false
    @State private var toast: String?

    // MARK: 弹层状态
    @State private var showCamera = false
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var showPDFImporter = false
    @State private var showNewTypeAlert = false
    @State private var newTypeName = ""
    @State private var renameTargetId: String?
    @State private var renameText = ""
    @State private var previewTargetId: String?
    @State private var cropTargetId: String?
    @State private var showRawText = false
    @State private var alertTitle = ""
    @State private var alertMessage = ""
    @State private var showAlert = false

    init(document: DocumentRecord?, store: Store) {
        self.original = document
        self._store = ObservedObject(wrappedValue: store)
        self.documentId = document?.id ?? UUID().uuidString.lowercased()
        self.originalSourcePdfPath = document?.sourcePdfPath

        let primaryId = store.members.first(where: { $0.isPrimary })?.id
            ?? store.members.first?.id
        _typeId = State(initialValue: {
            guard let t = document?.typeId, !t.isEmpty else { return nil }
            return t
        }())
        _memberId = State(initialValue: document?.memberId ?? primaryId)
        _label = State(initialValue: document?.label ?? "")
        _number = State(initialValue: document?.number ?? "")
        _issueDate = State(initialValue: document?.issueDate)
        _expiryDate = State(initialValue: document?.expiryDate)
        _fieldValues = State(initialValue: document?.fields ?? [:])
        _fieldConfidence = State(initialValue: document?.fieldConfidence ?? [:])
        _notes = State(initialValue: document?.notes ?? "")
        _ocrText = State(initialValue: document?.ocrText ?? "")
        _sourcePdfPath = State(initialValue: document?.sourcePdfPath)

        if let document {
            let existing = store.photos(for: document.id).map { photo in
                PendingPhoto(
                    id: photo.id,
                    existingId: photo.id,
                    image: UIImage(contentsOfFile: store.photoURL(photo.path).path),
                    label: photo.label,
                    originalLabel: photo.label,
                    imageDirty: false
                )
            }
            _photos = State(initialValue: existing)
        } else {
            _photos = State(initialValue: [])
        }
    }

    private var isNew: Bool { original == nil }
    private var typeKey: String { typeId ?? "" }

    private var typeName: String {
        guard let typeId else { return "未分类" }
        return store.types.first(where: { $0.id == typeId })?.name ?? "未分类"
    }

    /// 结构化字段：去掉核心行已覆盖的号码键 / 期限键（及户口本签发日期），姓名最前。
    private var structuredFields: [FieldDef] {
        var covered = Schemas.coreCoveredKeys(for: typeKey)
        covered.insert("number")  // 通用号码与核心号码重复，不再展示
        var list = Schemas.fields(for: typeKey).filter { !covered.contains($0.key) }
        // 车牌仅在已有值时显示（非车险不出现该行）
        list = list.filter { def in
            def.key != "plate_number"
                || !(fieldValues[def.key] ?? "").trimmingCharacters(in: .whitespaces).isEmpty
        }
        if let nameKey = Schemas.primaryNameKey(for: typeKey),
           let idx = list.firstIndex(where: { $0.key == nameKey }), idx > 0 {
            let nameDef = list.remove(at: idx)
            list.insert(nameDef, at: 0)
        }
        return list
    }

    private func issue(forKey key: String, value: String) -> String? {
        let v = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !v.isEmpty else { return nil }
        return Validators.issue(typeId: typeKey, key: key, value: v)
    }

    private var numberIssue: String? {
        issue(forKey: Schemas.numberKey(for: typeKey) ?? "number", value: number)
    }

    private var issueCount: Int {
        var count = numberIssue == nil ? 0 : 1
        for def in structuredFields {
            if issue(forKey: def.key, value: fieldValues[def.key] ?? "") != nil {
                count += 1
            }
        }
        return count
    }

    // MARK: - 界面

    var body: some View {
        NavigationStack {
            Form {
                uploadSection
                typeSection
                memberSection
                basicSection
                structuredSection
                notesSection
            }
            .navigationTitle(isNew ? "添加证件" : "编辑证件")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { cancel() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { save() }
                        .disabled(isBusy)
                }
            }
            .overlay(alignment: .bottom) { toastView }
            .overlay { if isBusy { busyView } }
            .onAppear { ensureMember() }
            .sheet(isPresented: $showCamera) {
                CameraPicker { image in
                    showCamera = false
                    Task { await addImages([image], pdfPageLabels: false, recognizeAll: true) }
                }
            }
            .sheet(item: previewBinding) { photo in
                previewSheet(photo)
            }
            .sheet(item: cropBinding) { photo in
                if let image = photo.image {
                    CropView(image: image) { cropped in
                        cropTargetId = nil
                        applyCrop(photoId: photo.id, image: cropped)
                    }
                }
            }
            .sheet(isPresented: $showRawText) { rawTextSheet }
            .fileImporter(
                isPresented: $showPDFImporter,
                allowedContentTypes: [.pdf],
                allowsMultipleSelection: false
            ) { result in
                handlePDFImport(result)
            }
            .onChange(of: pickerItems) { _, items in
                guard !items.isEmpty else { return }
                pickerItems = []
                Task { await loadPickedItems(items) }
            }
            .alert("新建证件类型", isPresented: $showNewTypeAlert) {
                TextField("如：结婚证、房产证", text: $newTypeName)
                Button("取消", role: .cancel) { newTypeName = "" }
                Button("创建") { createCustomType() }
            } message: {
                Text("类型名称")
            }
            .alert("照片标注", isPresented: renameBinding) {
                TextField("如：正面、反面", text: $renameText)
                Button("取消", role: .cancel) { renameTargetId = nil }
                Button("保存") { applyRename() }
            }
            .alert(alertTitle, isPresented: $showAlert) {
                Button("知道了", role: .cancel) {}
            } message: {
                Text(alertMessage)
            }
        }
    }

    private var previewBinding: Binding<PendingPhoto?> {
        Binding(
            get: { photos.first(where: { $0.id == previewTargetId }) },
            set: { if $0 == nil { previewTargetId = nil } }
        )
    }

    private var cropBinding: Binding<PendingPhoto?> {
        Binding(
            get: { photos.first(where: { $0.id == cropTargetId }) },
            set: { if $0 == nil { cropTargetId = nil } }
        )
    }

    private var renameBinding: Binding<Bool> {
        Binding(
            get: { renameTargetId != nil },
            set: { if !$0 { renameTargetId = nil } }
        )
    }

    @ViewBuilder
    private var toastView: some View {
        if let toast {
            Text(toast)
                .font(.subheadline)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.black.opacity(0.75), in: Capsule())
                .foregroundStyle(.white)
                .padding(.bottom, 24)
        }
    }

    private var busyView: some View {
        ZStack {
            Color.black.opacity(0.25).ignoresSafeArea()
            VStack(spacing: 12) {
                ProgressView()
                Text("正在识别…").font(.subheadline)
            }
            .padding(24)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        }
    }

    // MARK: 证件上传区

    private var uploadSection: some View {
        Section {
            Text(Schemas.shootingTip(for: typeKey))
                .font(.footnote)
                .foregroundStyle(.secondary)

            if photos.isEmpty {
                Text("还没有照片。建议拍摄证件正反面，照片只保存在本机。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                LazyVGrid(
                    columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())],
                    spacing: 10
                ) {
                    ForEach(photos) { photo in
                        photoCell(photo)
                    }
                }
                Text("已添加 \(photos.count) 张")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 12) {
                Button {
                    showCamera = true
                } label: {
                    Label("拍照", systemImage: "camera")
                }
                PhotosPicker(selection: $pickerItems, matching: .images) {
                    Label("从相册选择", systemImage: "photo.on.rectangle")
                }
                Button {
                    showPDFImporter = true
                } label: {
                    Label(typeKey == "insurance" ? "上传 PDF 保单" : "上传 PDF",
                          systemImage: "doc.richtext")
                }
            }
            .buttonStyle(.borderless)
            .font(.subheadline)
            .disabled(isBusy)

            if !debugText.isEmpty || !ocrText.isEmpty {
                Button("识别原文") { showRawText = true }
                    .font(.subheadline)
            }
        } header: {
            Text("证件上传")
        }
    }

    private func photoCell(_ photo: PendingPhoto) -> some View {
        VStack(spacing: 4) {
            ZStack(alignment: .topTrailing) {
                Group {
                    if let image = photo.image {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                    } else {
                        ZStack {
                            Color.secondary.opacity(0.15)
                            Image(systemName: "photo")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .frame(height: 84)
                .frame(maxWidth: .infinity)
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .onTapGesture { previewTargetId = photo.id }

                Button {
                    removePhoto(photo)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.white, .black.opacity(0.55))
                }
                .buttonStyle(.plain)
                .padding(4)
            }

            HStack(spacing: 6) {
                Text(photo.label.isEmpty ? "照片" : photo.label)
                    .font(.caption)
                    .lineLimit(1)
                Spacer()
                Button {
                    renameText = photo.label
                    renameTargetId = photo.id
                } label: {
                    Image(systemName: "pencil").font(.caption)
                }
                .buttonStyle(.plain)
                if photo.image != nil {
                    Button {
                        cropTargetId = photo.id
                    } label: {
                        Image(systemName: "crop").font(.caption)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func previewSheet(_ photo: PendingPhoto) -> some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                if let image = photo.image {
                    ScrollView([.horizontal, .vertical]) {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                    }
                } else {
                    Text("照片文件已丢失，可删除后重新上传")
                        .foregroundStyle(.white)
                }
            }
            .navigationTitle(photo.label)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("关闭") { previewTargetId = nil }
                }
            }
        }
    }

    private var rawTextSheet: some View {
        NavigationStack {
            ScrollView {
                Text(debugText.isEmpty ? ocrText : debugText)
                    .font(.footnote)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
            }
            .navigationTitle("识别原文")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { showRawText = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("复制") {
                        UIPasteboard.general.string = debugText.isEmpty ? ocrText : debugText
                        showToast("已复制识别原文")
                    }
                }
            }
        }
    }

    // MARK: 类型 / 成员

    private var typeSection: some View {
        Section("证件类型") {
            Picker("证件类型", selection: Binding(
                get: { typeId ?? "" },
                set: { typeId = $0.isEmpty ? nil : $0 }
            )) {
                Text("未分类").tag("")
                ForEach(store.types, id: \.id) { type in
                    Text(type.name).tag(type.id)
                }
            }
            Button("+ 新建类型…") {
                newTypeName = ""
                showNewTypeAlert = true
            }
        }
    }

    private var memberSection: some View {
        Section("所属成员") {
            if store.members.isEmpty {
                Text("暂无成员").foregroundStyle(.secondary)
            } else {
                Picker("所属成员", selection: Binding(
                    get: { memberId ?? "" },
                    set: { memberId = $0.isEmpty ? nil : $0 }
                )) {
                    ForEach(store.members, id: \.id) { member in
                        Text(member.isPrimary ? "\(member.name)（主成员）" : member.name)
                            .tag(member.id)
                    }
                }
            }
        }
    }

    // MARK: 名称 / 号码 / 日期

    private var basicSection: some View {
        Section {
            HStack {
                Text("名称")
                TextField("如：\(typeName)", text: $label)
                    .multilineTextAlignment(.trailing)
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("证件号码")
                    TextField("仅保存在本机，可在详情页打码显示", text: $number)
                        .multilineTextAlignment(.trailing)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.characters)
                    if !number.isEmpty {
                        Button {
                            UIPasteboard.general.string = number
                            showToast("已复制")
                        } label: {
                            Image(systemName: "doc.on.doc").font(.footnote)
                        }
                        .buttonStyle(.plain)
                    }
                }
                if let numberIssue {
                    Text(numberIssue)
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
            dateRow(title: "签发日期", date: $issueDate)
            dateRow(title: typeKey == "insurance" ? "保险期至" : "有效期至", date: $expiryDate)
            if let expiryDate {
                Text(expiryStatusText(expiryDate))
                    .font(.footnote)
                    .foregroundStyle(expiryDays(expiryDate) <= 30 ? .red : .secondary)
            }
        }
    }

    private func dateRow(title: String, date: Binding<Date?>) -> some View {
        HStack {
            Text(title)
            Spacer()
            if date.wrappedValue != nil {
                DatePicker(
                    "",
                    selection: Binding(
                        get: { date.wrappedValue ?? Date() },
                        set: { date.wrappedValue = $0 }
                    ),
                    displayedComponents: .date
                )
                .labelsHidden()
                Button {
                    date.wrappedValue = nil
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            } else {
                Button("未选择") { date.wrappedValue = Date() }
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func expiryDays(_ date: Date) -> Int {
        let cal = Calendar.current
        let from = cal.startOfDay(for: Date())
        let to = cal.startOfDay(for: date)
        return cal.dateComponents([.day], from: from, to: to).day ?? 0
    }

    private func expiryStatusText(_ date: Date) -> String {
        let days = expiryDays(date)
        if days < 0 { return "已过期 \(-days) 天" }
        if days == 0 { return "今天到期" }
        if days == 1 { return "明天到期" }
        return "还有 \(days) 天到期"
    }

    // MARK: 结构化字段

    private var structuredSection: some View {
        Section {
            Text("由本机识别自动填写，可手动修改；橙色为校验出的问题，请核对")
                .font(.footnote)
                .foregroundStyle(.secondary)
            ForEach(structuredFields, id: \.key) { def in
                fieldRow(def)
            }
        } header: {
            Text("证件信息")
        }
    }

    @ViewBuilder
    private func fieldRow(_ def: FieldDef) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if let options = def.options, !options.isEmpty {
                Picker(def.label, selection: fieldBinding(def.key)) {
                    Text("请选择").tag("")
                    ForEach(options, id: \.self) { option in
                        Text(option).tag(option)
                    }
                }
            } else {
                HStack {
                    Text(def.label)
                    TextField(fieldPlaceholder(def), text: fieldBinding(def.key))
                        .multilineTextAlignment(.trailing)
                        .autocorrectionDisabled()
                        .keyboardType(def.key == "security_code" ? .numberPad : .default)
                    if !(fieldValues[def.key] ?? "").isEmpty {
                        Button {
                            UIPasteboard.general.string = fieldValues[def.key]
                            showToast("已复制")
                        } label: {
                            Image(systemName: "doc.on.doc").font(.footnote)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            if let issue = issue(forKey: def.key, value: fieldValues[def.key] ?? "") {
                Text(issue)
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
    }

    private func fieldPlaceholder(_ def: FieldDef) -> String {
        switch def.kind {
        case .date: return "如：2020年1月1日"
        case .period: return "如：2020年1月1日 — 2040年1月1日"
        case .monthYear: return "如：09/28"
        case .text, .number: return ""
        }
    }

    /// 字段绑定：手动修改的字段置信度记为 1.0，后续识别不再覆盖。
    private func fieldBinding(_ key: String) -> Binding<String> {
        Binding(
            get: { fieldValues[key] ?? "" },
            set: { newValue in
                fieldValues[key] = newValue
                fieldConfidence[key] = 1.0
            }
        )
    }

    private var notesSection: some View {
        Section("备注") {
            TextField("如：放在家里抽屉第二格", text: $notes, axis: .vertical)
                .lineLimit(3...6)
        }
    }

    // MARK: - 成员 / 类型

    private func ensureMember() {
        if store.members.isEmpty {
            _ = store.addMember(name: "我")
        }
        if memberId == nil {
            memberId = store.members.first(where: { $0.isPrimary })?.id
                ?? store.members.first?.id
        }
    }

    private func createCustomType() {
        let name = String(newTypeName.trimmingCharacters(in: .whitespaces).prefix(10))
        newTypeName = ""
        guard !name.isEmpty else { return }
        _ = store.addCustomType(name: name)
        if let created = store.types.last(where: { $0.name == name }) {
            typeId = created.id
        }
    }

    // MARK: - 照片增删 / 标注 / 裁剪

    private func nextPhotoLabel() -> String {
        if photos.isEmpty { return "正面" }
        if photos.count == 1 { return "反面" }
        return "照片 \(photos.count + 1)"
    }

    private func removePhoto(_ photo: PendingPhoto) {
        photos.removeAll(where: { $0.id == photo.id })
        if let existingId = photo.existingId {
            removedExistingIds.append(existingId)
        }
    }

    private func applyRename() {
        guard let targetId = renameTargetId else { return }
        let name = String(renameText.trimmingCharacters(in: .whitespaces).prefix(10))
        renameTargetId = nil
        guard !name.isEmpty,
              let idx = photos.firstIndex(where: { $0.id == targetId }) else { return }
        photos[idx].label = name
    }

    private func applyCrop(photoId: String, image: UIImage) {
        guard let idx = photos.firstIndex(where: { $0.id == photoId }) else { return }
        photos[idx].image = normalizedImage(image)
        if photos[idx].existingId != nil {
            photos[idx].imageDirty = true
        }
        let cropped = photos[idx].image
        Task {
            if let cropped {
                await recognize(image: cropped, photoId: photoId)
            }
        }
    }

    private func loadPickedItems(_ items: [PhotosPickerItem]) async {
        var images: [UIImage] = []
        for item in items {
            if let data = try? await item.loadTransferable(type: Data.self),
               let image = UIImage(data: data) {
                images.append(image)
            }
        }
        if images.isEmpty {
            showError(title: "照片添加失败",
                      message: "这张照片无法读取，请换一张照片试试。")
            return
        }
        await addImages(images, pdfPageLabels: false, recognizeAll: true)
    }

    /// 新照片先暂存进表单，再逐张 OCR（PDF 只识别首页）。
    private func addImages(_ images: [UIImage], pdfPageLabels: Bool, recognizeAll: Bool) async {
        var added: [(id: String, image: UIImage)] = []
        for image in images {
            let normalized = normalizedImage(image)
            let label = pdfPageLabels ? "第 \(photos.count + 1) 页" : nextPhotoLabel()
            let pending = PendingPhoto(
                id: UUID().uuidString.lowercased(),
                existingId: nil,
                image: normalized,
                label: label,
                originalLabel: label,
                imageDirty: false
            )
            photos.append(pending)
            added.append((pending.id, normalized))
        }
        let targets = recognizeAll ? added : Array(added.prefix(1))
        for target in targets {
            await recognize(image: target.image, photoId: target.id)
        }
    }

    // MARK: - PDF

    private func handlePDFImport(_ result: Result<[URL], Error>) {
        switch result {
        case .failure:
            showError(title: "PDF 选择失败", message: "未能读取所选文件，请重试。")
        case .success(let urls):
            guard let url = urls.first else {
                showError(title: "PDF 选择失败", message: "未能读取所选文件，请重试。")
                return
            }
            Task { await importPDF(url: url) }
        }
    }

    private func importPDF(url: URL) async {
        isBusy = true
        defer { isBusy = false }
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        guard let data = try? Data(contentsOf: url) else {
            showError(title: "PDF 导入失败",
                      message: "这个 PDF 文件还没有下载到本机。请先在“文件”App 里打开这个 PDF，等它下载完成后再导入。")
            return
        }
        if data.isEmpty {
            showError(title: "PDF 导入失败", message: "这个 PDF 文件是空的，请换一个 PDF 试试。")
            return
        }
        let pages = renderPDFPages(url: url)
        if pages.isEmpty {
            showError(title: "PDF 导入失败",
                      message: "这个 PDF 没有可识别的页面，请换一个 PDF 试试。")
            return
        }
        // 原 PDF 拷入 pdfsDir，记录只存相对文件名；旧文件保存成功后才删。
        let fileName = UUID().uuidString.lowercased() + ".pdf"
        let dest = store.pdfsDir.appendingPathComponent(fileName)
        do {
            try FileManager.default.createDirectory(
                at: store.pdfsDir, withIntermediateDirectories: true)
            try data.write(to: dest)
        } catch {
            showError(title: "PDF 导入失败", message: "无法读取这个 PDF 文件，请重试或换一个 PDF 试试。")
            return
        }
        if let old = sourcePdfPath, old != fileName {
            replacedSourcePdfPath = old
        }
        sourcePdfPath = fileName
        await addImages(pages, pdfPageLabels: true, recognizeAll: false)
    }

    // MARK: - OCR 合并（只填空、不覆盖已填）

    private func recognize(image: UIImage, photoId: String) async {
        isBusy = true
        let result = await OCRService.recognize(image: image, hintTypeId: typeId ?? "")
        isBusy = false

        // 转正后的图片替换暂存图，保存时存盘
        if let corrected = result.correctedImage,
           let idx = photos.firstIndex(where: { $0.id == photoId }) {
            photos[idx].image = corrected
            if photos[idx].existingId != nil {
                photos[idx].imageDirty = true
            }
        }

        if typeId == nil, let recognized = result.typeId, !recognized.isEmpty {
            typeId = recognized
            if let name = store.types.first(where: { $0.id == recognized })?.name {
                showToast("已识别为\(name)")
                if label.isEmpty { label = name }
            }
        }

        let numberKey = Schemas.numberKey(for: typeKey)
        let periodKey = Schemas.periodKey(for: typeKey)

        for (key, rawValue) in result.fields {
            let value = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty else { continue }

            if key == numberKey || key == "number" {
                if number.trimmingCharacters(in: .whitespaces).isEmpty {
                    number = value
                }
            }
            if (fieldValues[key] ?? "").trimmingCharacters(in: .whitespaces).isEmpty {
                fieldValues[key] = value
                if let confidence = result.confidence[key] {
                    fieldConfidence[key] = confidence
                }
            }

            if key == periodKey || key == "valid_period" || key == "insurance_period" {
                applyPeriodText(value)
            }
            if key == "expiry_date" || key == periodKey {
                if expiryDate == nil, let monthEnd = parseMonthYear(value) {
                    expiryDate = monthEnd
                }
            }
            if key == "issue_date", issueDate == nil {
                let parsed = parseDateText(value)
                issueDate = parsed.end ?? parsed.start
            }
        }

        // 银行卡：卡组织为空时按卡号 BIN 推断
        if typeKey == "bank_card",
           (fieldValues["card_scheme"] ?? "").isEmpty,
           !number.isEmpty,
           let scheme = cardSchemeFromBin(number) {
            fieldValues["card_scheme"] = scheme
        }

        let raw = result.rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !raw.isEmpty {
            ocrText = ocrText.isEmpty ? raw : ocrText + "\n" + raw
        }
        let debug = result.debugText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !debug.isEmpty {
            let photoLabel = photos.first(where: { $0.id == photoId })?.label ?? "照片"
            let block = "【\(photoLabel)】\n\(debug)"
            debugText = debugText.isEmpty ? block : debugText + "\n\n" + block
        }
    }

    /// 期限文本解析起止，只填空；「长期」不设到期日。
    private func applyPeriodText(_ text: String) {
        let parsed = parseDateText(text)
        if parsed.isLongTerm {
            if issueDate == nil { issueDate = parsed.start }
            return
        }
        if issueDate == nil { issueDate = parsed.start }
        if expiryDate == nil { expiryDate = parsed.end }
    }

    // MARK: - 保存 / 取消

    private func cancel() {
        // 本次新导入、未保存的原 PDF 清理掉；被替换的旧文件保留
        if let staged = sourcePdfPath, staged != originalSourcePdfPath {
            try? FileManager.default.removeItem(
                at: store.pdfsDir.appendingPathComponent(staged))
        }
        dismiss()
    }

    private func save() {
        let count = issueCount
        if count > 0 && !confirmedWithIssues {
            confirmedWithIssues = true
            showError(
                title: "请核对字段",
                message: "有 \(count) 个字段可能有误（橙色标出），请核对；确认无误可再点一次保存")
            return
        }

        // 结构化字段：只存非空；日期类转回存储格式，解析不出原样保留
        var fieldsOut: [String: String] = [:]
        for (key, value) in fieldValues {
            let v = value.trimmingCharacters(in: .whitespacesAndNewlines)
            if !v.isEmpty { fieldsOut[key] = v }
        }
        for def in Schemas.fields(for: typeKey) {
            guard let raw = fieldsOut[def.key] else { continue }
            switch def.kind {
            case .date:
                let parsed = parseDateText(raw)
                if let date = parsed.end ?? parsed.start {
                    fieldsOut[def.key] = isoDateString(date)
                }
            case .monthYear:
                if let date = parseMonthYear(raw) {
                    fieldsOut[def.key] = monthYearString(date)
                }
            case .text, .number, .period:
                break
            }
        }
        // 核心字段同步回结构化字段（号码键 / 期限键 / 月年 / 签发日期）
        let trimmedNumber = number.trimmingCharacters(in: .whitespacesAndNewlines)
        if let numberKey = Schemas.numberKey(for: typeKey) {
            if trimmedNumber.isEmpty {
                fieldsOut.removeValue(forKey: numberKey)
            } else {
                fieldsOut[numberKey] = trimmedNumber
            }
        } else if !trimmedNumber.isEmpty {
            fieldsOut["number"] = trimmedNumber
        }
        if let periodKey = Schemas.periodKey(for: typeKey) {
            let periodText = formatPeriodText(issueDate, expiryDate)
            if periodText.isEmpty {
                fieldsOut.removeValue(forKey: periodKey)
            } else {
                fieldsOut[periodKey] = periodText
            }
        }
        if typeKey == "bank_card" {
            if let expiryDate {
                fieldsOut["expiry_date"] = monthYearString(expiryDate)
            } else {
                fieldsOut.removeValue(forKey: "expiry_date")
            }
        }
        if typeKey == "household" {
            if let issueDate {
                fieldsOut["issue_date"] = isoDateString(issueDate)
            } else {
                fieldsOut.removeValue(forKey: "issue_date")
            }
        }
        let confidenceOut = fieldConfidence.filter { fieldsOut[$0.key] != nil }

        let trimmedLabel = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let now = Date()
        let record = DocumentRecord(
            id: documentId,
            typeId: typeKey,
            label: trimmedLabel.isEmpty ? (typeId == nil ? "证件" : typeName) : trimmedLabel,
            number: trimmedNumber,
            issueDate: issueDate,
            expiryDate: expiryDate,
            notes: notes.trimmingCharacters(in: .whitespacesAndNewlines),
            fields: fieldsOut,
            fieldConfidence: confidenceOut,
            ocrText: ocrText.isEmpty ? nil : ocrText,
            createdAt: original?.createdAt ?? now,
            updatedAt: now,
            sortOrder: original?.sortOrder ?? store.nextSortOrder(),
            memberId: memberId,
            hidden: original?.hidden ?? false,
            deletedAt: original?.deletedAt,
            sourcePdfPath: sourcePdfPath
        )
        store.save(record)

        // 照片：新照片 / 裁剪过的已有照片先存文件再入库；改标注；删除待删照片
        for photo in photos {
            if photo.existingId == nil || photo.imageDirty {
                guard let image = photo.image else { continue }
                let fileName = savePhotoImage(image, store: store)
                store.addPhoto(DocPhoto(
                    id: UUID().uuidString.lowercased(),
                    documentId: documentId,
                    path: fileName,
                    label: photo.label,
                    createdAt: Date()
                ))
                if let existingId = photo.existingId {
                    store.removePhoto(id: existingId)
                }
            } else if let existingId = photo.existingId, photo.label != photo.originalLabel {
                store.updatePhotoLabel(id: existingId, label: photo.label)
            }
        }
        for id in removedExistingIds {
            store.removePhoto(id: id)
        }
        // 被新 PDF 替换的旧原 PDF 保存成功后删除
        if let replaced = replacedSourcePdfPath, replaced != sourcePdfPath {
            try? FileManager.default.removeItem(
                at: store.pdfsDir.appendingPathComponent(replaced))
        }

        ReminderService.rescheduleAll(store: store)
        dismiss()
    }

    // MARK: - 小工具

    private func isoDateString(_ date: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    private func monthYearString(_ date: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month], from: date)
        return String(format: "%02d/%02d", c.month ?? 0, (c.year ?? 0) % 100)
    }

    /// 期限字段存储序列化（照 Flutter formatPeriodText）
    private func formatPeriodText(_ start: Date?, _ end: Date?) -> String {
        func text(_ date: Date) -> String {
            let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
            return String(format: "%04d年%02d月%02d日", c.year ?? 0, c.month ?? 0, c.day ?? 0)
        }
        switch (start, end) {
        case let (s?, e?): return "\(text(s)) — \(text(e))"
        case let (s?, nil): return "\(text(s)) —"
        case let (nil, e?): return text(e)
        case (nil, nil): return ""
        }
    }

    private func showToast(_ message: String) {
        toast = message
        Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            if toast == message { toast = nil }
        }
    }

    private func showError(title: String, message: String) {
        alertTitle = title
        alertMessage = message
        showAlert = true
    }
}
