import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import UIKit

// 添加 / 编辑证件表单。接口按已定约定使用（Models / Store / OCRService /
// Validators / PhotoViews / ReminderService），不在此重定义。
// 行为对照 Flutter document_edit_screen.dart 与 spec-features §5、§7。
// 合并策略：多图/多路按置信度取优（校验通过优先于校验失败），手动改过
// 的字段置信度记 1.0 不被识别覆盖；无「名称」输入框，label 新建存类型名、
// 编辑保留旧 label。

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
    @State private var number: String
    @State private var numberConfidence: Double
    @State private var issueDate: Date?
    @State private var issueDateConfidence: Double
    @State private var expiryDate: Date?
    @State private var expiryDateConfidence: Double
    @State private var expiryIsLongTerm: Bool   // 期限为「长期」（无到期日）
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
    // 上传逐张裁剪队列（拍照/选图）：逐张进裁剪，取消跳过用原图，全部裁完再识别
    @State private var uploadCropQueue: [String] = []
    @State private var uploadCropCurrentId: String?
    @State private var uploadCropDoneIds: [String] = []
    @State private var cropResultReceived = false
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
        _number = State(initialValue: document?.number ?? "")
        _issueDate = State(initialValue: document?.issueDate)
        _expiryDate = State(initialValue: document?.expiryDate)
        _fieldValues = State(initialValue: document?.fields ?? [:])
        // 已有非空字段若无置信度记录（旧数据/手动填），按 1.0 保护不被新识别覆盖
        var initialConfidence = document?.fieldConfidence ?? [:]
        for (key, value) in document?.fields ?? [:] {
            if !value.trimmingCharacters(in: .whitespaces).isEmpty,
               initialConfidence[key] == nil {
                initialConfidence[key] = 1.0
            }
        }
        _fieldConfidence = State(initialValue: initialConfidence)
        let docTypeKey = document?.typeId ?? ""
        let numberKey = Schemas.numberKey(for: docTypeKey) ?? "number"
        let initialNumberConfidence: Double = (document?.number ?? "").isEmpty
            ? 0 : (initialConfidence[numberKey] ?? 1.0)
        _numberConfidence = State(initialValue: initialNumberConfidence)
        let periodKey = Schemas.periodKey(for: docTypeKey)
        let periodConfidence = periodKey.flatMap { initialConfidence[$0] }
        let initialIssueConfidence: Double = document?.issueDate == nil
            ? 0 : (periodConfidence ?? initialConfidence["issue_date"] ?? 1.0)
        _issueDateConfidence = State(initialValue: initialIssueConfidence)
        let periodText = periodKey.flatMap { document?.fields[$0] } ?? ""
        let initialLongTerm = document?.expiryDate == nil
            && periodText.contains("长期")
        let initialExpiryConfidence: Double =
            document?.expiryDate == nil && !initialLongTerm
                ? 0
                : (periodConfidence ?? initialConfidence["expiry_date"] ?? 1.0)
        _expiryDateConfidence = State(initialValue: initialExpiryConfidence)
        _expiryIsLongTerm = State(initialValue: initialLongTerm)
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

    /// 号码类字段键（按值去重范围，照 spec §11 并含保险单号）。
    private var numberClassKeys: Set<String> {
        ["number", "id_number", "passport_number", "license_number",
         "card_number", "social_number", "household_number", "policy_number"]
    }

    private func normalizedNumberValue(_ value: String) -> String {
        value.filter { !$0.isWhitespace }.uppercased()
    }

    /// 车牌行显示条件：已有值，或保单名/识别全文含车辆关键词（车险保单
    /// 即使车牌没认出来也留行手填；非车险不出现该行）。
    private var plateShouldShow: Bool {
        if !(fieldValues["plate_number"] ?? "")
            .trimmingCharacters(in: .whitespaces).isEmpty {
            return true
        }
        let vehicleWords = ["交强险", "商业险", "机动车", "车牌", "号牌号码",
                            "车架号", "发动机号", "车辆识别代号", "VIN"]
        let fullText = [fieldValues["policy_name"] ?? "", ocrText, debugText]
            .joined(separator: "\n").uppercased()
        return vehicleWords.contains { fullText.contains($0) }
    }

    /// 结构化字段：去掉核心行已覆盖的号码键 / 期限键（及户口本签发日期），
    /// 号码类字段按值去重（与核心号码同值不重复显示、两号码字段同值只留
    /// 标签更长者），姓名最前。空值行保留供手动填写。
    private var structuredFields: [FieldDef] {
        var covered = Schemas.coreCoveredKeys(for: typeKey)
        covered.insert("number")  // 通用号码与核心号码重复，不再展示
        var list = Schemas.fields(for: typeKey).filter { !covered.contains($0.key) }
        list = list.filter { $0.key != "plate_number" || plateShouldShow }
        let coreNormalized = normalizedNumberValue(number)
        var kept: [FieldDef] = []
        for def in list {
            guard numberClassKeys.contains(def.key) else {
                kept.append(def)
                continue
            }
            let value = normalizedNumberValue(fieldValues[def.key] ?? "")
            guard !value.isEmpty else {
                kept.append(def)
                continue
            }
            if !coreNormalized.isEmpty && value == coreNormalized {
                continue
            }
            if let idx = kept.firstIndex(where: {
                numberClassKeys.contains($0.key)
                    && normalizedNumberValue(fieldValues[$0.key] ?? "") == value
            }) {
                if def.label.count > kept[idx].label.count {
                    kept[idx] = def
                }
                continue
            }
            kept.append(def)
        }
        list = kept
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
        // 出生/性别与身份证号（证号）内嵌信息交叉校验，橙色提示优先于格式校验
        if key == "birth_date" || key == "gender" {
            let idNumber = !number.trimmingCharacters(in: .whitespaces).isEmpty
                ? number
                : (Schemas.numberKey(for: typeKey)
                    .flatMap { fieldValues[$0] } ?? "")
            if let cross = Validators.crossIssue(
                typeId: typeKey, key: key, value: v, idNumber: idNumber) {
                return cross
            }
        }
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
                periodSection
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
                        .disabled(isBusy || isCropQueueActive)
                }
            }
            .overlay(alignment: .bottom) { toastView }
            .overlay { if isBusy { busyView } }
            .onAppear { ensureMember() }
            .onChange(of: typeId) { _, newValue in
                if newValue == "bank_card" { applyBankHolderDefaultIfNeeded() }
            }
            .sheet(isPresented: $showCamera) {
                CameraPicker { image in
                    showCamera = false
                    // 相机弹层收起后再进裁剪，避免两个 sheet 抢呈现
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                        startUploadCropQueue([image])
                    }
                }
            }
            .sheet(item: previewBinding) { photo in
                previewSheet(photo)
            }
            .sheet(item: cropBinding, onDismiss: { handleCropSheetDismissed() }) { photo in
                if let image = photo.image {
                    CropView(image: image) { cropped in
                        cropTargetId = nil
                        if uploadCropCurrentId == photo.id {
                            // 上传队列中：先换图，全部裁完再统一识别合并
                            cropResultReceived = true
                            applyCrop(photoId: photo.id, image: cropped,
                                      recognizeAfter: false)
                        } else {
                            applyCrop(photoId: photo.id, image: cropped)
                        }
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
            .disabled(isBusy || isCropQueueActive)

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

    // MARK: 号码 / 期限（无「名称」输入框：label 新建存类型名、编辑保留旧值）

    /// 号码绑定：手动修改置信度记 1.0，后续识别不再覆盖（清空同样保护）。
    private var numberBinding: Binding<String> {
        Binding(
            get: { number },
            set: { newValue in
                number = newValue
                numberConfidence = 1.0
            }
        )
    }

    /// 起始日期绑定：手动选/清置信度记 1.0，识别不再覆盖。
    private var issueDateBinding: Binding<Date?> {
        Binding(
            get: { issueDate },
            set: { newValue in
                issueDate = newValue
                issueDateConfidence = 1.0
            }
        )
    }

    /// 结束日期绑定：手动选/清置信度记 1.0；选了具体日期即不再是「长期」。
    private var expiryDateBinding: Binding<Date?> {
        Binding(
            get: { expiryDate },
            set: { newValue in
                expiryDate = newValue
                expiryDateConfidence = 1.0
                if newValue != nil { expiryIsLongTerm = false }
            }
        )
    }

    private var basicSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("证件号码")
                    TextField("仅保存在本机，可在详情页打码显示", text: numberBinding)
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
        }
    }

    /// 期限区段标题按类型：保险「保险期」、银行卡「有效期」（月/年）、
    /// 户口本「签发日期」（单框），其余「有效期限」双日期框。
    private var periodLabel: String {
        switch typeKey {
        case "insurance": return "保险期"
        case "bank_card": return "有效期"
        case "household": return "签发日期"
        default: return "有效期限"
        }
    }

    private var periodSection: some View {
        Section(periodLabel) {
            if typeKey == "bank_card" {
                bankExpiryRow
            } else if typeKey == "household" {
                dateBox(title: "签发日期", date: issueDateBinding)
            } else {
                HStack(spacing: 8) {
                    dateBox(title: "开始日期", date: issueDateBinding)
                    Text("—")
                        .foregroundStyle(.secondary)
                    dateBox(title: "结束日期", date: expiryDateBinding)
                }
            }
            if expiryIsLongTerm && expiryDate == nil
                && typeKey != "bank_card" && typeKey != "household" {
                Text("长期有效")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if let expiryDate, typeKey != "household" {
                Text(expiryStatusText(expiryDate))
                    .font(.footnote)
                    .foregroundStyle(expiryDays(expiryDate) <= 30 ? .red : .secondary)
            }
        }
    }

    /// 单个日期框：已选显示日期选择器 + 清除钮，未选显示占位标题点选今天。
    private func dateBox(title: String, date: Binding<Date?>) -> some View {
        HStack(spacing: 4) {
            if date.wrappedValue != nil {
                DatePicker(
                    title,
                    selection: Binding(
                        get: { date.wrappedValue ?? Date() },
                        set: { date.wrappedValue = $0 }
                    ),
                    displayedComponents: .date
                )
                .labelsHidden()
                .datePickerStyle(.compact)
                .controlSize(.small)
                .environment(\.locale, Locale(identifier: "zh_Hans"))
                Spacer(minLength: 0)
                Button {
                    date.wrappedValue = nil
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            } else {
                Button(title) { date.wrappedValue = Date() }
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Color.secondary.opacity(0.08),
                    in: RoundedRectangle(cornerRadius: 8))
    }

    // MARK: 银行卡有效期（月/年同框，存该月最后一天）

    private func monthEndDate(year: Int, month: Int) -> Date? {
        var comps = DateComponents()
        comps.year = year
        comps.month = month
        comps.day = 1
        let cal = Calendar.current
        guard let first = cal.date(from: comps),
              let range = cal.range(of: .day, in: .month, for: first)
        else { return nil }
        comps.day = range.count
        return cal.date(from: comps)
    }

    private var bankExpiryYearRange: [Int] {
        let currentYear = Calendar.current.component(.year, from: Date())
        var lower = currentYear - 10
        var upper = currentYear + 20
        if let expiryDate {
            let year = Calendar.current.component(.year, from: expiryDate)
            lower = min(lower, year)
            upper = max(upper, year)
        }
        return Array(lower...upper)
    }

    private var bankExpiryMonthBinding: Binding<Int> {
        Binding(
            get: {
                Calendar.current.component(.month, from: expiryDate ?? Date())
            },
            set: { newMonth in
                let year = Calendar.current.component(
                    .year, from: expiryDate ?? Date())
                expiryDateBinding.wrappedValue = monthEndDate(year: year,
                                                              month: newMonth)
            }
        )
    }

    private var bankExpiryYearBinding: Binding<Int> {
        Binding(
            get: {
                Calendar.current.component(.year, from: expiryDate ?? Date())
            },
            set: { newYear in
                let month = Calendar.current.component(
                    .month, from: expiryDate ?? Date())
                expiryDateBinding.wrappedValue = monthEndDate(year: newYear,
                                                              month: month)
            }
        )
    }

    private var bankExpiryRow: some View {
        HStack(spacing: 8) {
            if expiryDate != nil {
                Picker("月", selection: bankExpiryMonthBinding) {
                    ForEach(1...12, id: \.self) { month in
                        Text("\(month)月").tag(month)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                Text("/")
                    .foregroundStyle(.secondary)
                Picker("年", selection: bankExpiryYearBinding) {
                    ForEach(bankExpiryYearRange, id: \.self) { year in
                        Text("\(String(year))年").tag(year)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                if let expiryDate {
                    Text(monthYearString(expiryDate))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Button {
                    expiryDateBinding.wrappedValue = nil
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            } else {
                Button("未选择") {
                    let now = Date()
                    let cal = Calendar.current
                    expiryDateBinding.wrappedValue = monthEndDate(
                        year: cal.component(.year, from: now),
                        month: cal.component(.month, from: now))
                }
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Color.secondary.opacity(0.08),
                    in: RoundedRectangle(cornerRadius: 8))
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

    private func applyCrop(photoId: String, image: UIImage,
                           recognizeAfter: Bool = true) {
        guard let idx = photos.firstIndex(where: { $0.id == photoId }) else { return }
        photos[idx].image = normalizedImage(image)
        if photos[idx].existingId != nil {
            photos[idx].imageDirty = true
        }
        guard recognizeAfter else { return }
        let cropped = photos[idx].image
        Task {
            if let cropped {
                await recognize(image: cropped, photoId: photoId)
            }
        }
    }

    // MARK: 上传逐张裁剪（拍照/选图；PDF 不逐页裁）

    private var isCropQueueActive: Bool {
        uploadCropCurrentId != nil || !uploadCropQueue.isEmpty
    }

    /// 新照片先暂存，再逐张进裁剪：确认用裁后图、取消跳过用原图，
    /// 全部裁完后逐张识别按置信度合并。
    private func startUploadCropQueue(_ images: [UIImage]) {
        let added = appendPhotos(images, pdfPageLabels: false)
        uploadCropQueue = added.map { $0.id }
        uploadCropDoneIds = []
        advanceUploadCropQueue()
    }

    private func advanceUploadCropQueue() {
        guard !uploadCropQueue.isEmpty else {
            let doneIds = uploadCropDoneIds
            uploadCropDoneIds = []
            uploadCropCurrentId = nil
            Task { await recognizePhotos(ids: doneIds) }
            return
        }
        let nextId = uploadCropQueue.removeFirst()
        uploadCropCurrentId = nextId
        cropResultReceived = false
        cropTargetId = nextId
    }

    /// 裁剪弹层关闭（确认或取消）后推进队列；取消即跳过裁剪、原图继续。
    /// 延时再呈现下一张，避免 sheet 关闭动画期间呈现失败。
    private func handleCropSheetDismissed() {
        guard let currentId = uploadCropCurrentId else { return }
        // 确认时已在 onCrop 换图（cropResultReceived），取消保留原图继续
        uploadCropDoneIds.append(currentId)
        uploadCropCurrentId = nil
        cropTargetId = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            advanceUploadCropQueue()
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
        startUploadCropQueue(images)
    }

    /// 新照片暂存进表单（保存时才入库），返回暂存 id 与图片。
    private func appendPhotos(_ images: [UIImage],
                              pdfPageLabels: Bool) -> [(id: String, image: UIImage)] {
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
        return added
    }

    /// 逐张识别暂存照片并合并（多图按置信度取优，见 recognize 合并层）。
    private func recognizePhotos(ids: [String]) async {
        isBusy = true
        for id in ids {
            if let image = photos.first(where: { $0.id == id })?.image {
                await recognize(image: image, photoId: id, manageBusy: false)
            }
        }
        isBusy = false
    }

    /// 新照片先暂存进表单，再逐张 OCR（PDF 全页识别合并，不逐页裁剪）。
    private func addImages(_ images: [UIImage], pdfPageLabels: Bool,
                           recognizeAll: Bool) async {
        let added = appendPhotos(images, pdfPageLabels: pdfPageLabels)
        let targets = recognizeAll ? added : Array(added.prefix(1))
        await recognizePhotos(ids: targets.map { $0.id })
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
        // PDF 不逐页裁剪，全页逐张识别按置信度合并
        await addImages(pages, pdfPageLabels: true, recognizeAll: true)
    }

    // MARK: - OCR 合并（多图/多路按置信度取优，手动改过 1.0 不覆盖）

    /// 是否用新识别值替换现有值：现有为空（且非手动清空）填入；手动改过
    /// （置信度 1.0）永不覆盖；校验通过者优先于校验失败者（含出生/性别
    /// 交叉校验）；同为通过/失败时置信度高者胜，平局保留现有。
    private func shouldReplace(existing: String, existingConfidence: Double,
                               incoming: String, incomingConfidence: Double,
                               key: String) -> Bool {
        let existingTrimmed = existing
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if existingTrimmed.isEmpty {
            return existingConfidence < 1.0
        }
        if existingConfidence >= 1.0 { return false }
        let existingValid = issue(forKey: key, value: existingTrimmed) == nil
        let incomingValid = issue(forKey: key, value: incoming) == nil
        if existingValid != incomingValid { return incomingValid }
        return incomingConfidence > existingConfidence
    }

    /// 结构化字段按置信度合并；同值只抬升置信度记录。
    private func mergeField(key: String, value: String, confidence: Double) {
        let existing = fieldValues[key] ?? ""
        let existingConfidence = fieldConfidence[key]
            ?? (existing.trimmingCharacters(in: .whitespaces).isEmpty ? 0 : 1.0)
        if existing.trimmingCharacters(in: .whitespacesAndNewlines) == value {
            fieldConfidence[key] = max(existingConfidence, confidence)
            return
        }
        guard shouldReplace(existing: existing,
                            existingConfidence: existingConfidence,
                            incoming: value,
                            incomingConfidence: confidence,
                            key: key) else { return }
        fieldValues[key] = value
        fieldConfidence[key] = confidence
    }

    /// 核心号码按置信度合并，并同步回结构化号码键（保存去重以核心为准）。
    private func mergeNumber(value: String, confidence: Double, key: String) {
        if normalizedNumberValue(number) == normalizedNumberValue(value),
           !number.isEmpty {
            numberConfidence = max(numberConfidence, confidence)
        } else if shouldReplace(existing: number,
                                existingConfidence: numberConfidence,
                                incoming: value,
                                incomingConfidence: confidence,
                                key: key) {
            number = value
            numberConfidence = confidence
        }
        let syncKey = Schemas.numberKey(for: typeKey) ?? "number"
        if number.trimmingCharacters(in: .whitespaces).isEmpty {
            fieldValues.removeValue(forKey: syncKey)
            fieldConfidence.removeValue(forKey: syncKey)
        } else {
            fieldValues[syncKey] = number
            fieldConfidence[syncKey] = numberConfidence
        }
    }

    /// 起始日期按置信度合并（手动选/清为 1.0 保护）。
    private func mergeIssueDate(_ date: Date?, confidence: Double) {
        guard let date else { return }
        if let existing = issueDate {
            if Calendar.current.isDate(existing, inSameDayAs: date) {
                issueDateConfidence = max(issueDateConfidence, confidence)
            } else if issueDateConfidence < 1.0,
                      confidence > issueDateConfidence {
                issueDate = date
                issueDateConfidence = confidence
            }
        } else if issueDateConfidence < 1.0 {
            issueDate = date
            issueDateConfidence = confidence
        }
    }

    /// 结束日期按置信度合并；现有为「长期」时具体日期须置信度更高才替换。
    private func mergeExpiryDate(_ date: Date?, confidence: Double) {
        guard let date else { return }
        if let existing = expiryDate {
            if Calendar.current.isDate(existing, inSameDayAs: date) {
                expiryDateConfidence = max(expiryDateConfidence, confidence)
            } else if expiryDateConfidence < 1.0,
                      confidence > expiryDateConfidence {
                expiryDate = date
                expiryDateConfidence = confidence
                expiryIsLongTerm = false
            }
        } else if expiryDateConfidence < 1.0,
                  !expiryIsLongTerm || confidence > expiryDateConfidence {
            expiryDate = date
            expiryDateConfidence = confidence
            expiryIsLongTerm = false
        }
    }

    /// 「长期」按置信度合并：覆盖已有具体到期日须置信度更高。
    private func mergeLongTermExpiry(confidence: Double) {
        guard expiryDateConfidence < 1.0 else { return }
        if expiryDate != nil {
            guard confidence > expiryDateConfidence else { return }
            expiryDate = nil
        }
        expiryIsLongTerm = true
        expiryDateConfidence = max(expiryDateConfidence, confidence)
    }

    /// 期限文本解析起止，逐边按置信度合并；「长期」不设到期日。
    private func applyPeriodText(_ text: String, confidence: Double) {
        let parsed = parseDateText(text)
        mergeIssueDate(parsed.start, confidence: confidence)
        if parsed.isLongTerm {
            mergeLongTermExpiry(confidence: confidence)
        } else {
            mergeExpiryDate(parsed.end, confidence: confidence)
        }
    }

    /// 银行卡持卡人为空时默认主成员真实姓名：成员名非「我」用成员名，
    /// 否则取其身份证姓名；都没有留空，绝不填「我」。置信度 0.5，
    /// 后续真识别（>0.5）可覆盖；手动清空（1.0）不回填。
    private func applyBankHolderDefaultIfNeeded() {
        guard typeKey == "bank_card" else { return }
        let existing = (fieldValues["holder_name"] ?? "")
            .trimmingCharacters(in: .whitespaces)
        guard existing.isEmpty,
              (fieldConfidence["holder_name"] ?? 0) < 1.0 else { return }
        guard let primary = store.members.first(where: { $0.isPrimary })
            ?? store.members.first else { return }
        let memberName = primary.name
            .trimmingCharacters(in: .whitespaces)
        var candidate: String?
        if !memberName.isEmpty && memberName != "我" {
            candidate = memberName
        } else {
            let idCards = store.documents.filter {
                $0.typeId == "id_card" && $0.deletedAt == nil
            }
            let own = idCards.first(where: { $0.memberId == primary.id })
                ?? idCards.first(where: { $0.memberId == nil })
            candidate = own?.fields["name"]?
                .trimmingCharacters(in: .whitespaces)
        }
        guard let name = candidate, !name.isEmpty, name != "我",
              Validators.issue(typeId: "bank_card", key: "holder_name",
                               value: name) == nil else { return }
        fieldValues["holder_name"] = name
        fieldConfidence["holder_name"] = 0.5
    }

    private func recognize(image: UIImage, photoId: String,
                           manageBusy: Bool = true) async {
        if manageBusy { isBusy = true }
        let result = await OCRService.recognize(image: image, hintTypeId: typeId ?? "")
        if manageBusy { isBusy = false }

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
            }
        }

        let numberKey = Schemas.numberKey(for: typeKey)
        let periodKey = Schemas.periodKey(for: typeKey)

        // 合并顺序：号码先行（出生/性别交叉校验要用最新号码），其余按
        // schema 序，未知键最后按 key 排序，保证多图合并结果确定。
        let schemaOrder = Schemas.fields(for: typeKey).map { $0.key }
        let orderedKeys = result.fields.keys.sorted { lhs, rhs in
            func rank(_ key: String) -> Int {
                if key == numberKey || key == "number" { return -1 }
                return schemaOrder.firstIndex(of: key) ?? Int.max
            }
            let lhsRank = rank(lhs)
            let rhsRank = rank(rhs)
            return lhsRank != rhsRank ? lhsRank < rhsRank : lhs < rhs
        }

        for key in orderedKeys {
            guard let rawValue = result.fields[key] else { continue }
            let value = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty else { continue }
            let confidence = result.confidence[key] ?? 0.55

            if key == numberKey || key == "number" {
                mergeNumber(value: value, confidence: confidence, key: key)
                continue
            }
            mergeField(key: key, value: value, confidence: confidence)
            if key == periodKey || key == "valid_period"
                || key == "insurance_period" {
                applyPeriodText(value, confidence: confidence)
            }
            if key == "expiry_date" {
                mergeExpiryDate(parseMonthYear(value), confidence: confidence)
            }
            if key == "issue_date" {
                let parsed = parseDateText(value)
                mergeIssueDate(parsed.end ?? parsed.start,
                               confidence: confidence)
            }
        }

        // 银行卡：卡组织按卡号 BIN 推断（空缺补填；BIN 推导值随卡号更新，
        // 卡面文字识别 0.9 与手动选择 1.0 不动）
        if typeKey == "bank_card", !number.isEmpty,
           let scheme = cardSchemeFromBin(number) {
            let existingScheme = (fieldValues["card_scheme"] ?? "")
                .trimmingCharacters(in: .whitespaces)
            if (existingScheme.isEmpty
                    && (fieldConfidence["card_scheme"] ?? 0) < 1.0)
                || ((fieldConfidence["card_scheme"] ?? 0) <= 0.85
                    && existingScheme != scheme) {
                fieldValues["card_scheme"] = scheme
                fieldConfidence["card_scheme"] = 0.85
            }
        }
        applyBankHolderDefaultIfNeeded()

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
        } else if trimmedNumber.isEmpty {
            fieldsOut.removeValue(forKey: "number")
        } else {
            fieldsOut["number"] = trimmedNumber
        }
        if let periodKey = Schemas.periodKey(for: typeKey) {
            let periodText = formatPeriodText(issueDate, expiryDate,
                                              longTerm: expiryIsLongTerm)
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
        // 号码类字段按值去重（忽略空格/大小写）：同值只留一个，优先当前
        // 类型号码键，其余按标签长度（更具体者）保留，防类型切换后旧号码键
        // 与新号码键同值重复保存。
        let numberLabelLengths: [String: Int] = [
            "social_number": 6, "id_number": 4, "passport_number": 4,
            "policy_number": 4, "license_number": 2, "card_number": 2,
            "household_number": 2, "number": 2,
        ]
        let dedupeOrder = ([Schemas.numberKey(for: typeKey)].compactMap { $0 }
            + numberClassKeys
                .filter { $0 != Schemas.numberKey(for: typeKey) }
                .sorted {
                    let lhsLength = numberLabelLengths[$0] ?? 0
                    let rhsLength = numberLabelLengths[$1] ?? 0
                    return lhsLength != rhsLength
                        ? lhsLength > rhsLength : $0 < $1
                })
        var seenNumberValues: Set<String> = []
        for key in dedupeOrder {
            guard let value = fieldsOut[key] else { continue }
            let normalized = normalizedNumberValue(value)
            guard !normalized.isEmpty else { continue }
            if seenNumberValues.contains(normalized) {
                fieldsOut.removeValue(forKey: key)
            } else {
                seenNumberValues.insert(normalized)
            }
        }

        var confidenceOut = fieldConfidence.filter { fieldsOut[$0.key] != nil }
        // 核心字段置信度同步回结构化键，供下次编辑合并比较
        if let numberKey = Schemas.numberKey(for: typeKey),
           fieldsOut[numberKey] != nil, numberConfidence > 0 {
            confidenceOut[numberKey] = numberConfidence
        }
        if fieldsOut["number"] != nil, numberConfidence > 0 {
            confidenceOut["number"] = numberConfidence
        }
        if let periodKey = Schemas.periodKey(for: typeKey),
           fieldsOut[periodKey] != nil {
            var sideConfidences: [Double] = []
            if issueDate != nil { sideConfidences.append(issueDateConfidence) }
            if expiryDate != nil || expiryIsLongTerm {
                sideConfidences.append(expiryDateConfidence)
            }
            if let periodConfidence = sideConfidences.min(),
               periodConfidence > 0 {
                confidenceOut[periodKey] = periodConfidence
            }
        }
        if typeKey == "bank_card", fieldsOut["expiry_date"] != nil,
           expiryDateConfidence > 0 {
            confidenceOut["expiry_date"] = expiryDateConfidence
        }
        if typeKey == "household", fieldsOut["issue_date"] != nil,
           issueDateConfidence > 0 {
            confidenceOut["issue_date"] = issueDateConfidence
        }

        // 无名称输入框：新建 label 存类型名（未分类存「证件」），
        // 编辑老证件 label 原样保留兼容旧数据。
        let savedLabel: String = {
            if let originalLabel = original?.label
                .trimmingCharacters(in: .whitespacesAndNewlines),
               !originalLabel.isEmpty {
                return originalLabel
            }
            return typeId == nil ? "证件" : typeName
        }()
        let now = Date()
        let record = DocumentRecord(
            id: documentId,
            typeId: typeKey,
            label: savedLabel,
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

    /// 期限字段存储序列化（照 Flutter formatPeriodText）；长期无到期日。
    private func formatPeriodText(_ start: Date?, _ end: Date?,
                                  longTerm: Bool = false) -> String {
        func text(_ date: Date) -> String {
            let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
            return String(format: "%04d年%02d月%02d日", c.year ?? 0, c.month ?? 0, c.day ?? 0)
        }
        switch (start, end) {
        case let (s?, e?): return "\(text(s)) — \(text(e))"
        case let (s?, nil): return longTerm ? "\(text(s)) — 长期" : "\(text(s)) —"
        case let (nil, e?): return text(e)
        case (nil, nil): return longTerm ? "长期" : ""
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
