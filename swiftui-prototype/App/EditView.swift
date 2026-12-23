import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import UIKit
import AVFoundation
import PDFKit
import Photos

// 添加 / 编辑证件表单。接口按已定约定使用（Models / Store / OCRService /
// Validators / PhotoViews / ReminderService），不在此重定义。
// 行为对照 Flutter document_edit_screen.dart 与 spec-features §5、§7。
// 合并策略：多图/多路按置信度取优（校验通过优先于校验失败），手动改过
// 的字段用单独标记集保护、不被识别覆盖（不用置信度 1.0 当哨兵，识别
// 本身也可能给出 1.0）；无「名称」输入框，label 新建存类型名、编辑保留
// 旧 label。照片改动（裁剪/改标注/删除）只影响本页暂存，保存才落盘；
// sheet 下滑关闭与点「取消」一样清理本次暂存的原 PDF。

/// 表单内暂存的一张照片：已入库照片（existingId 非空）与本次新加照片统一展示，
/// 保存时才真正入库 / 删除 / 改标注，取消则丢弃暂存。
private struct PendingPhoto: Identifiable {
    let id: String               // 本地唯一 id（新照片为小写 UUID）
    var existingId: String?      // 已入库照片的 DocPhoto.id，新照片为 nil
    var image: UIImage?          // 已入库照片文件丢失时为 nil（占位显示）
    var label: String
    var originalLabel: String    // 已入库照片原标注，用于判断是否需要改标注
    var imageDirty: Bool         // 已入库照片被裁剪/转正过：保存时就地覆写原文件
    var existingPath: String? = nil     // 已入库照片文件名（就地覆写用，不跳序）
    var existingCreatedAt: Date? = nil  // 已入库照片原创建时间（保序用）
    var orientationLocked: Bool = false // 手动裁剪/旋转过：方向即最终，识别不再自动转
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
    // 手动改过标记集（与置信度分离）：标记过的字段/号码/日期不被识别覆盖，
    // 手动清空同样保护。置信度只作识别合并比较，1.0 不再兼作手动哨兵。
    @State private var manualFieldKeys: Set<String>
    @State private var manualNumber: Bool
    @State private var manualIssueDate: Bool
    @State private var manualExpiryDate: Bool
    @State private var notes: String
    @State private var ocrText: String
    @State private var debugText: String = ""   // 识别原文（调试文本，只存内存）
    @State private var sourcePdfPath: String?   // 暂存的原 PDF 文件名
    private let originalSourcePdfPath: String?
    @State private var replacedSourcePdfPath: String?  // 被新 PDF 替换的旧文件，保存后删

    @State private var photos: [PendingPhoto]
    @State private var removedExistingIds: [String] = []

    @State private var isBusy = false           // 识别 / 导入中（禁用相关按钮）
    @State private var busyMessage: String?     // 等待文案（按入口区分）
    @State private var showBusyOverlay = false  // 等待框：超过 600ms 才出，不闪框
    @State private var busyToken = 0
    @State private var isSaving = false         // 保存转圈态
    @State private var didSaveSuccessfully = false
    @State private var stagedPdfPaths: Set<String> = []  // 本次导入的暂存原 PDF
    @State private var confirmedWithIssues = false
    @State private var toast: String?

    // MARK: 弹层状态
    @State private var showCamera = false
    @State private var showAddPhotoSheet = false
    @State private var showPhotoPicker = false
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var showPDFImporter = false
    /// 添加弹层收起后再呈现的下一层（拍照/相册/PDF），由 sheet onDismiss 触发，
    /// 不靠固定延时猜动画时长（build107 PDF 点了没反应即呈现被吞）。
    @State private var pendingAddAction: (() -> Void)?
    @State private var showNewTypeAlert = false
    @State private var newTypeName = ""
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
    // 权限类失败专用弹框（带「去系统设置」引导）
    @State private var settingsAlertTitle = ""
    @State private var settingsAlertMessage = ""
    @State private var showSettingsAlert = false
    // 多选部分失败：先走裁剪/识别流程，结束后再弹失败原因
    @State private var pendingPhotoFailure: (message: String, needsSettings: Bool)?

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
        // 日期类字段框内显示中文年月日（存储为 ISO/MM-YY，保存时转回）
        _fieldValues = State(initialValue: Self.displayConvertedFields(
            document?.fields ?? [:], typeId: document?.typeId ?? ""))
        // 手动标记初始种子（仅旧数据兼容）：落盘置信度 1.0 或无置信度记录的
        // 非空字段视为曾手动确认/旧数据，进页先标记保护；此后合并只认标记集，
        // 不再拿置信度 >= 1.0 判断手动（识别也可能给出 1.0）。
        let initialConfidence = document?.fieldConfidence ?? [:]
        var initialManualKeys: Set<String> = []
        for (key, value) in document?.fields ?? [:] {
            if !value.trimmingCharacters(in: .whitespaces).isEmpty,
               (initialConfidence[key] ?? 1.0) >= 1.0 {
                initialManualKeys.insert(key)
            }
        }
        _fieldConfidence = State(initialValue: initialConfidence)
        _manualFieldKeys = State(initialValue: initialManualKeys)
        let docTypeKey = document?.typeId ?? ""
        let numberKey = Schemas.numberKey(for: docTypeKey) ?? "number"
        let initialNumberConfidence: Double = (document?.number ?? "").isEmpty
            ? 0 : (initialConfidence[numberKey] ?? 0)
        _numberConfidence = State(initialValue: initialNumberConfidence)
        _manualNumber = State(initialValue:
            !(document?.number ?? "").isEmpty
                && (initialConfidence[numberKey] ?? 1.0) >= 1.0)
        let periodKey = Schemas.periodKey(for: docTypeKey)
        let periodConfidence = periodKey.flatMap { initialConfidence[$0] }
        let initialIssueConfidence: Double = document?.issueDate == nil
            ? 0 : (periodConfidence ?? initialConfidence["issue_date"] ?? 0)
        _issueDateConfidence = State(initialValue: initialIssueConfidence)
        _manualIssueDate = State(initialValue:
            document?.issueDate != nil
                && (periodConfidence ?? initialConfidence["issue_date"] ?? 1.0) >= 1.0)
        let periodText = periodKey.flatMap { document?.fields[$0] } ?? ""
        let initialLongTerm = document?.expiryDate == nil
            && periodText.contains("长期")
        let initialExpiryConfidence: Double =
            document?.expiryDate == nil && !initialLongTerm
                ? 0
                : (periodConfidence ?? initialConfidence["expiry_date"] ?? 0)
        _expiryDateConfidence = State(initialValue: initialExpiryConfidence)
        _manualExpiryDate = State(initialValue:
            (document?.expiryDate != nil || initialLongTerm)
                && (periodConfidence ?? initialConfidence["expiry_date"] ?? 1.0) >= 1.0)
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
                    imageDirty: false,
                    existingPath: photo.path,
                    existingCreatedAt: photo.createdAt
                )
            }
            _photos = State(initialValue: existing)
        } else {
            _photos = State(initialValue: [])
        }
    }

    /// 日期/期限/月年字段转框内显示格式（中文年月日）；解析不出原样保留。
    private static func displayConvertedFields(
        _ fields: [String: String], typeId: String
    ) -> [String: String] {
        var out = fields
        for def in Schemas.fields(for: typeId) {
            guard let value = out[def.key], !value.isEmpty else { continue }
            out[def.key] = displayFieldValue(kind: def.kind, value: value)
        }
        // 类型切换后遗留的已知日期键也转显示（保存时再转回 ISO）
        for key in ["birth_date", "first_issue_date", "issue_date", "date"] {
            if let value = out[key], !value.isEmpty {
                out[key] = displayFieldValue(kind: .date, value: value)
            }
        }
        if let value = out["expiry_date"], !value.isEmpty {
            out["expiry_date"] = displayFieldValue(kind: .monthYear, value: value)
        }
        return out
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
                        .disabled(isSaving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isSaving {
                        ProgressView()
                    } else {
                        Button("保存") { save() }
                            .disabled(isBusy || isCropQueueActive)
                    }
                }
            }
            .overlay(alignment: .bottom) { toastView }
            .overlay { if showBusyOverlay { busyView } }
            .interactiveDismissDisabled(isSaving)
            .onAppear { ensureMember() }
            // sheet 下滑关闭不走「取消」按钮：在此兜底清理暂存 PDF（保存成功除外）
            .onDisappear {
                if !didSaveSuccessfully { cleanupStagedPDFs() }
            }
            .onChange(of: typeId) { _, newValue in
                convertDateFieldsForDisplay()
                if newValue == "bank_card" { applyBankHolderDefaultIfNeeded() }
            }
            .sheet(isPresented: $showCamera) {
                CameraPicker { image in
                    showCamera = false
                    // 相机弹层收起后再进裁剪，避免两个 sheet 抢呈现；
                    // 处理超过 600ms 才出等待框（文案按拍照入口）
                    beginBusy("正在处理照片…")
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                        endBusy()
                        startUploadCropQueue([image])
                    }
                }
            }
            .sheet(isPresented: $showAddPhotoSheet, onDismiss: {
                let action = pendingAddAction
                pendingAddAction = nil
                action?()
            }) { addPhotoSheet }
            .photosPicker(isPresented: $showPhotoPicker,
                          selection: $pickerItems, matching: .images)
            // 点缩略图进全屏查看器：分享/保存/裁剪/改标注/删除只动暂存
            .fullScreenCover(item: previewBinding) { photo in
                StagedPhotoViewer(
                    photos: $photos,
                    startId: photo.id,
                    fixedAspect: ["id_card", "bank_card", "driver_license",
                                  "social_security"].contains(typeId ?? ""),
                    isBusy: $isBusy,
                    showBusyIndicator: $showBusyOverlay,
                    onCrop: { photoId, cropped in
                        applyCrop(photoId: photoId, image: cropped)
                    },
                    onRename: { photoId, label in
                        renamePhoto(id: photoId, label: label)
                    },
                    onDelete: { photoId in
                        if let target = photos.first(where: { $0.id == photoId }) {
                            removePhoto(target)
                        }
                    }
                )
            }
            .sheet(item: cropBinding, onDismiss: { handleCropSheetDismissed() }) { photo in
                if let image = photo.image {
                    CropView(image: image,
                             fixedAspect: ["id_card", "bank_card",
                                           "driver_license",
                                           "social_security"].contains(typeId ?? ""),
                             isUpload: uploadCropCurrentId == photo.id) { cropped in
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
                allowedContentTypes: [.pdf, .data],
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
            .alert(settingsAlertTitle, isPresented: $showSettingsAlert) {
                Button("以后再说", role: .cancel) {}
                Button("去系统设置") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
            } message: {
                Text(settingsAlertMessage)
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
                Text(busyMessage ?? "正在识别证件信息…").font(.subheadline)
            }
            .padding(24)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        }
    }

    /// 开始等待：立即禁用相关按钮，等待框超过 600ms 才显示（本地快操作不闪框）。
    private func beginBusy(_ message: String) {
        // 阶段切换（如 PDF 渲染→识别）时等待框已出则保持显示，不闪退重等
        let wasShowing = isBusy && showBusyOverlay
        isBusy = true
        busyMessage = message
        showBusyOverlay = wasShowing
        busyToken += 1
        let token = busyToken
        Task {
            try? await Task.sleep(nanoseconds: 600_000_000)
            if token == busyToken && isBusy {
                showBusyOverlay = true
            }
        }
    }

    /// 等待中切换阶段文案（如选 PDF「正在打开文件…」→「正在渲染 PDF 页面…」）。
    private func updateBusyMessage(_ message: String) {
        if isBusy { busyMessage = message }
    }

    private func endBusy() {
        isBusy = false
        busyMessage = nil
        showBusyOverlay = false
        busyToken += 1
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
                    columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)],
                    spacing: 10
                ) {
                    ForEach(photos) { photo in
                        photoCell(photo)
                    }
                }
            }
            Text("已添加 \(photos.count) 张")
                .font(.footnote)
                .foregroundStyle(.secondary)

            // 识别原文只存内存：仅本次识别过才有入口，老证件的历史原文不露出
            if !debugText.isEmpty {
                Button("识别原文") { showRawText = true }
                    .font(.subheadline)
            }
        } header: {
            HStack {
                Text("证件上传")
                Spacer()
                Button("添加") { showAddPhotoSheet = true }
                    .font(.subheadline)
                    .disabled(isBusy || isCropQueueActive || isSaving)
            }
        }
    }

    /// 添加照片弹层：拍照 / 从相册选择 / 上传 PDF（保险为「上传 PDF 保单」，
    /// 副标题「每页转为图片识别」）。先收弹层再呈现下一层，避免抢呈现。
    private var addPhotoSheet: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("证件上传")
                .font(.headline)
                .padding(.top, 20)
            Text(Schemas.shootingTip(for: typeKey))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.top, 6)
                .padding(.bottom, 12)

            addPhotoRow(title: "拍照", subtitle: nil, symbol: "camera") {
                presentAfterAddSheetDismiss { requestCamera() }
            }
            Divider()
            addPhotoRow(title: "从相册选择", subtitle: nil,
                        symbol: "photo.on.rectangle") {
                presentAfterAddSheetDismiss { showPhotoPicker = true }
            }
            Divider()
            addPhotoRow(
                title: typeKey == "insurance" ? "上传 PDF 保单" : "上传 PDF",
                subtitle: typeKey == "insurance" ? "每页转为图片识别" : nil,
                symbol: "doc.richtext"
            ) {
                presentAfterAddSheetDismiss { showPDFImporter = true }
            }
            Divider()
            Button("取消") { showAddPhotoSheet = false }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
        .presentationDetents([.medium])
    }

    private func addPhotoRow(title: String, subtitle: String?, symbol: String,
                             action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(.primary)
                    if let subtitle {
                        Text(subtitle)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
            }
            .padding(.vertical, 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func presentAfterAddSheetDismiss(_ action: @escaping () -> Void) {
        pendingAddAction = action
        showAddPhotoSheet = false
    }

    /// 拍照入口前置检查：无相机 / 权限被拒给专门引导，不静默降级相册。
    private func requestCamera() {
        guard UIImagePickerController.isSourceTypeAvailable(.camera) else {
            showError(title: "无法拍照",
                      message: "当前设备没有可用相机，请改用从相册选择或上传 PDF。")
            return
        }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            showCamera = true
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { granted in
                DispatchQueue.main.async {
                    if granted {
                        showCamera = true
                    } else {
                        showPermissionError(
                            message: "没有相机权限。请在系统设置 → 证件夹夹里允许使用相机，然后再试一次。")
                    }
                }
            }
        case .denied, .restricted:
            showPermissionError(
                message: "没有相机权限。请在系统设置 → 证件夹夹里允许使用相机，然后再试一次。")
        @unknown default:
            showCamera = true
        }
    }

    private func showPermissionError(message: String) {
        settingsAlertTitle = "照片添加失败"
        settingsAlertMessage = message
        showSettingsAlert = true
    }

    /// 缩略图：点图进全屏查看器；三小钮左上裁剪 / 右上删除（无确认）/
    /// 左下重新识别（对该张再跑 OCR 合并，手动改过的字段不被覆盖）；
    /// 底部黑条为标注。
    private func photoCell(_ photo: PendingPhoto) -> some View {
        // 格子先定宽高再叠图：scaledToFill 的图按原比例溢出，
        // 不定框会横向撑出格子压住邻图（build107 两张重叠）。
        Color.clear
            .frame(maxWidth: .infinity)
            .frame(height: 96)
            .overlay {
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
            .clipped()
        .contentShape(Rectangle())
        .onTapGesture {
            if !isBusy && !isCropQueueActive {
                previewTargetId = photo.id
            }
        }
        // 底部标注黑条
        .overlay(alignment: .bottom) {
            HStack {
                Text(photo.label.isEmpty ? "照片" : photo.label)
                    .font(.caption)
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .padding(.leading, 30)
                Spacer()
            }
            .frame(height: 22)
            .background(Color.black.opacity(0.55))
        }
        // 左上裁剪
        .overlay(alignment: .topLeading) {
            photoCellButton(symbol: "crop", label: "裁剪") {
                if photo.image != nil {
                    cropTargetId = photo.id
                } else {
                    showError(title: "照片添加失败",
                              message: "照片文件已丢失，无法裁剪，可删除后重新上传")
                }
            }
            .padding(4)
        }
        // 右上删除
        .overlay(alignment: .topTrailing) {
            photoCellButton(symbol: "xmark", label: "删除") {
                removePhoto(photo)
            }
            .padding(4)
        }
        // 左下重新识别
        .overlay(alignment: .bottomLeading) {
            photoCellButton(symbol: "text.viewfinder", label: "重新识别") {
                rerecognize(photo)
            }
            .padding(4)
        }
        .frame(height: 96)
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private func photoCellButton(symbol: String, label: String,
                                 action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.caption2.bold())
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(Color.black.opacity(0.55), in: Circle())
        }
        .buttonStyle(.plain)
        .disabled(isBusy || isCropQueueActive || isSaving)
        .accessibilityLabel(label)
    }

    /// 对单张照片重新 OCR 并合并进表单（手动标记字段不被覆盖）。
    private func rerecognize(_ photo: PendingPhoto) {
        guard let image = photo.image else {
            showError(title: "照片添加失败",
                      message: "照片文件已丢失，无法重新识别，可删除后重新上传")
            return
        }
        Task { await recognize(image: image, photoId: photo.id) }
    }

    private var rawTextSheet: some View {
        NavigationStack {
            ScrollView {
                Text(debugText)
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
                        UIPasteboard.general.string = debugText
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
                set: { newValue in
                    if newValue == "__new_type__" {
                        // 下拉末项「+ 新建类型…」：弹新建框，不改变当前类型
                        newTypeName = ""
                        showNewTypeAlert = true
                    } else {
                        typeId = newValue.isEmpty ? nil : newValue
                    }
                }
            )) {
                Text("请选择证件类型").tag("")
                ForEach(store.types, id: \.id) { type in
                    Text(type.name).tag(type.id)
                }
                Text("+ 新建类型…").tag("__new_type__")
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

    /// 号码绑定：手动修改打手动标记，后续识别不再覆盖（清空同样保护）。
    private var numberBinding: Binding<String> {
        Binding(
            get: { number },
            set: { newValue in
                number = newValue
                manualNumber = true
            }
        )
    }

    /// 起始日期绑定：手动选/清打手动标记，识别不再覆盖。
    private var issueDateBinding: Binding<Date?> {
        Binding(
            get: { issueDate },
            set: { newValue in
                issueDate = newValue
                manualIssueDate = true
            }
        )
    }

    /// 结束日期绑定：手动选/清打手动标记；选了具体日期即不再是「长期」。
    private var expiryDateBinding: Binding<Date?> {
        Binding(
            get: { expiryDate },
            set: { newValue in
                expiryDate = newValue
                manualExpiryDate = true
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
                        // visiblePassword 等价键盘：ASCII 可见输入、不走自动填充
                        .keyboardType(.asciiCapable)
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
                    // 卡类/卡组织等固定选项：未选时有「请选择」，选后不能清空
                    if (fieldValues[def.key] ?? "").isEmpty {
                        Text("请选择").tag("")
                    } else if let current = fieldValues[def.key],
                              !options.contains(current) {
                        Text(current).tag(current)
                    }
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
                        .keyboardType(fieldKeyboardType(def))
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

    private func fieldKeyboardType(_ def: FieldDef) -> UIKeyboardType {
        if def.key == "security_code" { return .numberPad }
        switch def.kind {
        case .number: return .asciiCapable
        case .date, .monthYear, .period: return .numbersAndPunctuation
        case .text: return .default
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

    /// 字段绑定：手动修改打手动标记，后续识别不再覆盖（不动置信度）。
    private func fieldBinding(_ key: String) -> Binding<String> {
        Binding(
            get: { fieldValues[key] ?? "" },
            set: { newValue in
                fieldValues[key] = newValue
                manualFieldKeys.insert(key)
            }
        )
    }

    /// 类型切换后把日期类字段转框内中文显示（值本身不变义，保存转 ISO）。
    private func convertDateFieldsForDisplay() {
        fieldValues = Self.displayConvertedFields(fieldValues, typeId: typeKey)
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

    /// 改标注只改暂存，保存时才写库。
    private func renamePhoto(id: String, label: String) {
        let name = String(label.trimmingCharacters(in: .whitespaces).prefix(10))
        guard !name.isEmpty,
              let idx = photos.firstIndex(where: { $0.id == id }) else { return }
        photos[idx].label = name
    }

    private func applyCrop(photoId: String, image: UIImage,
                           recognizeAfter: Bool = true) {
        guard let idx = photos.firstIndex(where: { $0.id == photoId }) else { return }
        photos[idx].image = normalizedImage(image)
        photos[idx].orientationLocked = true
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
        // 先按文字方向自动调正再进裁剪：横拍/竖拍/倒置在裁剪页里
        // 看到的就是正图，不用用户手动旋转；之后手动裁剪方向锁定，
        // 识别阶段不再自动转（见 recognize 的 orientationLocked）。
        beginBusy("正在识别照片方向…")
        Task {
            var oriented: [UIImage] = []
            for image in images {
                oriented.append(await OCRService.autoOrientedImage(image))
            }
            endBusy()
            let added = appendPhotos(oriented, pdfPageLabels: false)
            uploadCropQueue = added.map { $0.id }
            uploadCropDoneIds = []
            advanceUploadCropQueue()
        }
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
        beginBusy("正在从 iCloud 下载原图…")
        var images: [UIImage] = []
        var firstFailure: (message: String, needsSettings: Bool)?
        for item in items {
            do {
                guard let data = try await item.loadTransferable(type: Data.self) else {
                    if firstFailure == nil {
                        firstFailure = (
                            "没有取到这张照片的文件。这张照片的原图可能还在 iCloud 上，请先在相册里打开它、等原图下载完成后再添加。",
                            false)
                    }
                    continue
                }
                guard let image = UIImage(data: data) else {
                    if firstFailure == nil {
                        firstFailure = ("这张照片无法读取，请换一张照片试试。", false)
                    }
                    continue
                }
                images.append(image)
            } catch {
                if firstFailure == nil {
                    firstFailure = photoLoadFailure(for: error)
                }
            }
        }
        endBusy()
        if images.isEmpty {
            let failure = firstFailure ?? ("照片添加失败，请重试。", false)
            if failure.needsSettings {
                showPermissionError(message: failure.message)
            } else {
                showError(title: "照片添加失败", message: failure.message)
            }
            return
        }
        // 部分成功：失败原因等裁剪/识别流程结束后再弹，不抢呈现
        if let firstFailure { pendingPhotoFailure = firstFailure }
        startUploadCropQueue(images)
    }

    /// 选图失败分类：无权限 / iCloud 原图未下载 / 未知，文案照规格 §4.3。
    private func photoLoadFailure(for error: Error) -> (message: String, needsSettings: Bool) {
        let nsError = error as NSError
        let description = (nsError.domain + " " + nsError.localizedDescription)
            .lowercased()
        let authStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if authStatus == .denied || authStatus == .restricted
            || description.contains("permission")
            || description.contains("denied")
            || description.contains("not authorized") {
            return ("没有相册访问权限。请在系统设置 → 证件夹夹里允许访问相册，然后再试一次。", true)
        }
        if nsError.domain == NSURLErrorDomain
            || description.contains("icloud")
            || description.contains("network")
            || description.contains("download")
            || description.contains("offline")
            || description.contains("internet") {
            return ("这张照片的原图还在 iCloud 上，没有下载成功。请先在相册里打开这张照片、等原图下载完成后再添加；也可以连上网络后重试。", false)
        }
        return ("照片添加失败，请重试。", false)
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
        beginBusy("正在识别证件信息…")
        for id in ids {
            if let image = photos.first(where: { $0.id == id })?.image {
                await recognize(image: image, photoId: id, manageBusy: false)
            }
        }
        endBusy()
        if let failure = pendingPhotoFailure {
            pendingPhotoFailure = nil
            if failure.needsSettings {
                showPermissionError(message: failure.message)
            } else {
                showError(title: "照片添加失败", message: failure.message)
            }
        }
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
        beginBusy("正在打开文件…")
        defer { endBusy() }
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        // iCloud 未下载：先提示去「文件」App 下载，不当损坏处理
        if let values = try? url.resourceValues(forKeys: [
            .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey]),
           values.isUbiquitousItem == true,
           values.ubiquitousItemDownloadingStatus == .notDownloaded {
            showError(title: "PDF 导入失败",
                      message: "这个 PDF 文件还没有下载到本机。请先在“文件”App 里打开这个 PDF，等它下载完成后再导入。")
            return
        }
        // 先把文件读成字节再渲染（避开安全域/临时副本路径问题）
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            if FileManager.default.fileExists(atPath: url.path) {
                showError(title: "PDF 导入失败",
                          message: "无法读取这个 PDF 文件，请重试或换一个 PDF 试试。")
            } else {
                showError(title: "PDF 导入失败",
                          message: "这个 PDF 文件还没有下载到本机。请先在“文件”App 里打开这个 PDF，等它下载完成后再导入。")
            }
            return
        }
        if data.isEmpty {
            showError(title: "PDF 导入失败", message: "这个 PDF 文件是空的，请换一个 PDF 试试。")
            return
        }
        updateBusyMessage("正在渲染 PDF 页面…")
        // 渲染放后台，等待框才能在超过 600ms 时按阶段文案出现
        let renderResult = await Task.detached(priority: .userInitiated) {
            Self.renderPDFPages(data: data)
        }.value
        let pages: [UIImage]
        switch renderResult {
        case .corrupted:
            showError(title: "PDF 导入失败",
                      message: "这个 PDF 文件无法打开，可能已损坏或格式不受支持，请换一个 PDF 试试。")
            return
        case .noPages:
            showError(title: "PDF 导入失败",
                      message: "这个 PDF 没有可识别的页面，请换一个 PDF 试试。")
            return
        case .success(let rendered):
            pages = rendered
        }
        // 原 PDF 字节另存沙盒，记录只存相对文件名；渲染失败不留原 PDF，
        // 被替换的旧文件保存成功后才删，取消/下滑关闭删暂存新文件。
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
        stagedPdfPaths.insert(fileName)
        if let old = sourcePdfPath, old != fileName {
            replacedSourcePdfPath = old
        }
        sourcePdfPath = fileName
        // PDF 不逐页裁剪，全页逐张识别按置信度合并
        await addImages(pages, pdfPageLabels: true, recognizeAll: true)
    }

    private enum PDFRenderResult {
        case success([UIImage])
        case corrupted   // 打不开 / 已加密
        case noPages     // 0 页或一页都渲染不出
    }

    /// 字节渲染：逐页 2 倍点尺寸、白底。损坏/加密与 0 页分开报错。
    private static func renderPDFPages(data: Data) -> PDFRenderResult {
        guard let document = PDFDocument(data: data), !document.isLocked else {
            return .corrupted
        }
        guard document.pageCount > 0 else { return .noPages }
        var images: [UIImage] = []
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index) else { continue }
            let bounds = page.bounds(for: .mediaBox)
            guard bounds.width > 0, bounds.height > 0 else { continue }
            let size = CGSize(width: bounds.width * 2, height: bounds.height * 2)
            let thumbnail = page.thumbnail(of: size, for: .mediaBox)
            let format = UIGraphicsImageRendererFormat.default()
            format.scale = 1
            let renderer = UIGraphicsImageRenderer(size: size, format: format)
            let image = renderer.image { context in
                UIColor.white.setFill()
                context.fill(CGRect(origin: .zero, size: size))
                thumbnail.draw(in: CGRect(origin: .zero, size: size))
            }
            images.append(image)
        }
        return images.isEmpty ? .noPages : .success(images)
    }

    // MARK: - OCR 合并（多图/多路按置信度取优，手动标记字段不覆盖）

    /// 是否用新识别值替换现有值：手动标记过的永不覆盖（含手动清空）；
    /// 现有为空填入；校验通过者优先于校验失败者（含出生/性别交叉校验）；
    /// 同为通过/失败时置信度高者胜，平局保留现有。置信度本身可为 1.0，
    /// 不作手动判断。
    private func shouldReplace(existing: String, existingConfidence: Double,
                               incoming: String, incomingConfidence: Double,
                               key: String, isManual: Bool) -> Bool {
        if isManual { return false }
        let existingTrimmed = existing
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if existingTrimmed.isEmpty {
            return true
        }
        let existingValid = issue(forKey: key, value: existingTrimmed) == nil
        let incomingValid = issue(forKey: key, value: incoming) == nil
        if existingValid != incomingValid { return incomingValid }
        return incomingConfidence > existingConfidence
    }

    /// 结构化字段按置信度合并；同值只抬升置信度记录。日期类先转框内
    /// 中文显示再比较/填入，保存时转回 ISO/MM-YY。
    private func mergeField(key: String, rawValue: String, confidence: Double) {
        let value: String
        if let def = Schemas.fieldDef(for: typeKey, key: key) {
            value = displayFieldValue(kind: def.kind, value: rawValue)
        } else if ["birth_date", "first_issue_date", "issue_date", "date"]
            .contains(key) {
            value = displayFieldValue(kind: .date, value: rawValue)
        } else if key == "expiry_date" {
            value = displayFieldValue(kind: .monthYear, value: rawValue)
        } else {
            value = rawValue
        }
        let existing = fieldValues[key] ?? ""
        let existingConfidence = fieldConfidence[key] ?? 0
        if existing.trimmingCharacters(in: .whitespacesAndNewlines) == value {
            fieldConfidence[key] = max(existingConfidence, confidence)
            return
        }
        guard shouldReplace(existing: existing,
                            existingConfidence: existingConfidence,
                            incoming: value,
                            incomingConfidence: confidence,
                            key: key,
                            isManual: manualFieldKeys.contains(key)) else { return }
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
                                key: key,
                                isManual: manualNumber) {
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

    /// 起始日期按置信度合并（手动选/清打标记保护）。
    private func mergeIssueDate(_ date: Date?, confidence: Double) {
        guard let date, !manualIssueDate else { return }
        if let existing = issueDate {
            if Calendar.current.isDate(existing, inSameDayAs: date) {
                issueDateConfidence = max(issueDateConfidence, confidence)
            } else if confidence > issueDateConfidence {
                issueDate = date
                issueDateConfidence = confidence
            }
        } else {
            issueDate = date
            issueDateConfidence = confidence
        }
    }

    /// 结束日期按置信度合并；现有为「长期」时具体日期须置信度更高才替换。
    private func mergeExpiryDate(_ date: Date?, confidence: Double) {
        guard let date, !manualExpiryDate else { return }
        if let existing = expiryDate {
            if Calendar.current.isDate(existing, inSameDayAs: date) {
                expiryDateConfidence = max(expiryDateConfidence, confidence)
            } else if confidence > expiryDateConfidence {
                expiryDate = date
                expiryDateConfidence = confidence
                expiryIsLongTerm = false
            }
        } else if !expiryIsLongTerm || confidence > expiryDateConfidence {
            expiryDate = date
            expiryDateConfidence = confidence
            expiryIsLongTerm = false
        }
    }

    /// 「长期」按置信度合并：覆盖已有具体到期日须置信度更高。
    private func mergeLongTermExpiry(confidence: Double) {
        guard !manualExpiryDate else { return }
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
    /// 后续真识别（>0.5）可覆盖；手动清空（已标记）不回填。
    private func applyBankHolderDefaultIfNeeded() {
        guard typeKey == "bank_card" else { return }
        let existing = (fieldValues["holder_name"] ?? "")
            .trimmingCharacters(in: .whitespaces)
        guard existing.isEmpty,
              !manualFieldKeys.contains("holder_name") else { return }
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
        if manageBusy { beginBusy("正在识别证件信息…") }
        // 手动裁剪/旋转过的照片方向锁定：识别只读字，不自动转图。
        let locked = photos.first(where: { $0.id == photoId })?
            .orientationLocked ?? false
        let result = await OCRService.recognize(
            image: image, hintTypeId: typeId ?? "", autoOrient: !locked)
        if manageBusy { endBusy() }

        // 转正后的图片替换暂存图，保存时存盘（锁定方向时不替换）
        if !locked, let corrected = result.correctedImage,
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
            mergeField(key: key, rawValue: value, confidence: confidence)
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
        // 卡面文字识别 0.9 与手动选择不动）
        if typeKey == "bank_card", !number.isEmpty,
           let scheme = cardSchemeFromBin(number) {
            let existingScheme = (fieldValues["card_scheme"] ?? "")
                .trimmingCharacters(in: .whitespaces)
            if !manualFieldKeys.contains("card_scheme"),
               existingScheme.isEmpty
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
        cleanupStagedPDFs()
        dismiss()
    }

    /// 取消 / sheet 下滑关闭：删本次暂存的新原 PDF，被替换的旧文件保留。
    private func cleanupStagedPDFs() {
        var staged = stagedPdfPaths
        if let current = sourcePdfPath { staged.insert(current) }
        for path in staged where path != originalSourcePdfPath {
            try? FileManager.default.removeItem(
                at: store.pdfsDir.appendingPathComponent(path))
        }
        stagedPdfPaths = []
    }

    private func save() {
        guard !isSaving else { return }
        isSaving = true
        // 先让保存转圈渲染一帧，再执行同步落盘
        DispatchQueue.main.async { performSave() }
    }

    private func performSave() {
        let count = issueCount
        if count > 0 && !confirmedWithIssues {
            confirmedWithIssues = true
            isSaving = false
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
        // 类型切换后遗留的已知日期键：框内中文显示转回 ISO，月年转 MM/YY，
        // 解析不出原样保留不丢输入
        for key in ["birth_date", "first_issue_date", "issue_date", "date"] {
            if let raw = fieldsOut[key] {
                let parsed = parseDateText(raw)
                if let date = parsed.end ?? parsed.start {
                    fieldsOut[key] = isoDateString(date)
                }
            }
        }
        if typeKey != "bank_card", let raw = fieldsOut["expiry_date"],
           let date = parseMonthYear(raw) {
            fieldsOut["expiry_date"] = monthYearString(date)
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
        // 手动标记落盘兼容：库里没有单独的手动标记列，保存时把手动字段
        // 置信度写 1.0，下次进编辑页据此种子标记集；本页合并只认标记集。
        for key in manualFieldKeys where fieldsOut[key] != nil {
            confidenceOut[key] = 1.0
        }
        if manualNumber {
            if let numberKey = Schemas.numberKey(for: typeKey),
               fieldsOut[numberKey] != nil {
                confidenceOut[numberKey] = 1.0
            }
            if fieldsOut["number"] != nil {
                confidenceOut["number"] = 1.0
            }
        }
        if manualIssueDate || manualExpiryDate,
           let periodKey = Schemas.periodKey(for: typeKey),
           fieldsOut[periodKey] != nil {
            confidenceOut[periodKey] = 1.0
        }
        if manualExpiryDate, fieldsOut["expiry_date"] != nil {
            confidenceOut["expiry_date"] = 1.0
        }
        if manualIssueDate, fieldsOut["issue_date"] != nil {
            confidenceOut["issue_date"] = 1.0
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

        // 照片保序：裁剪过的已有照片就地覆写原文件（同 id/同 created_at，
        // 不跳到最后）；新照片按当前展示顺序给递增时间戳（间隔 10ms，
        // 大于落盘毫秒精度），同批顺序稳定；改标注；删除待删照片。
        let existingLatest = photos.compactMap { $0.existingCreatedAt }.max()
        let newPhotoBase = max(now, existingLatest?.addingTimeInterval(1) ?? now)
        for (offset, photo) in photos.enumerated() {
            if let existingId = photo.existingId {
                if photo.imageDirty, let image = photo.image {
                    if let path = photo.existingPath,
                       let data = normalizedImage(image)
                           .jpegData(compressionQuality: 0.9) {
                        try? data.write(to: store.photoURL(path))
                    } else {
                        // 原文件名未知（异常兜底）：换文件但保留原创建时间保序
                        let fileName = savePhotoImage(image, store: store)
                        store.addPhoto(DocPhoto(
                            id: UUID().uuidString.lowercased(),
                            documentId: documentId,
                            path: fileName,
                            label: photo.label,
                            createdAt: photo.existingCreatedAt
                                ?? newPhotoBase.addingTimeInterval(
                                    Double(offset) * 0.01)
                        ))
                        store.removePhoto(id: existingId)
                        continue
                    }
                }
                if photo.label != photo.originalLabel {
                    store.updatePhotoLabel(id: existingId, label: photo.label)
                }
            } else if let image = photo.image {
                let fileName = savePhotoImage(image, store: store)
                store.addPhoto(DocPhoto(
                    id: UUID().uuidString.lowercased(),
                    documentId: documentId,
                    path: fileName,
                    label: photo.label,
                    createdAt: newPhotoBase.addingTimeInterval(
                        Double(offset) * 0.01)
                ))
            }
        }
        for id in removedExistingIds {
            store.removePhoto(id: id)
        }
        // 被新 PDF 替换的旧原 PDF 与本次暂存但未采用的 PDF，保存成功后删除
        if let replaced = replacedSourcePdfPath, replaced != sourcePdfPath {
            try? FileManager.default.removeItem(
                at: store.pdfsDir.appendingPathComponent(replaced))
        }
        for staged in stagedPdfPaths where staged != sourcePdfPath {
            try? FileManager.default.removeItem(
                at: store.pdfsDir.appendingPathComponent(staged))
        }
        stagedPdfPaths = []

        ReminderService.rescheduleAll(store: store)
        didSaveSuccessfully = true
        isSaving = false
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

// MARK: - 编辑页全屏查看器（暂存版）
//
// 与 PhotoViews.PhotoViewer 的区别：那版按 DocPhoto + Store 直写库
// （改标注/删除/裁剪立即落盘），编辑页的新照片还没有入库文件、已入库
// 照片的改动也要等保存才生效、取消须能回滚，所以这里只读暂存数组，
// 裁剪/改标注/删除全部走回调改暂存；分享/保存到相册用暂存图片本身。
// 行为照规格 §4.1：黑底横滑、双指缩放、下拉过屏高 1/3 关闭；改标注
// 保存后退出查看器；删除确认后退出；裁剪确认后回调换图并重新识别，
// 留在查看器刷新显示。

private struct StagedPhotoViewer: View {
    @Binding var photos: [PendingPhoto]
    let fixedAspect: Bool
    @Binding var isBusy: Bool
    @Binding var showBusyIndicator: Bool
    var onCrop: (String, UIImage) -> Void
    var onRename: (String, String) -> Void
    var onDelete: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var index: Int
    @State private var showShare = false
    @State private var showCrop = false
    @State private var showRename = false
    @State private var renameText = ""
    @State private var showDeleteConfirm = false
    @State private var message: String?
    @State private var dismissOffset: CGFloat = 0

    init(photos: Binding<[PendingPhoto]>, startId: String,
         fixedAspect: Bool, isBusy: Binding<Bool>,
         showBusyIndicator: Binding<Bool>,
         onCrop: @escaping (String, UIImage) -> Void,
         onRename: @escaping (String, String) -> Void,
         onDelete: @escaping (String) -> Void) {
        self._photos = photos
        self.fixedAspect = fixedAspect
        self._isBusy = isBusy
        self._showBusyIndicator = showBusyIndicator
        self.onCrop = onCrop
        self.onRename = onRename
        self.onDelete = onDelete
        let start = photos.wrappedValue.firstIndex(where: { $0.id == startId }) ?? 0
        self._index = State(initialValue: start)
    }

    private var current: PendingPhoto? {
        photos.indices.contains(index) ? photos[index] : nil
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black.ignoresSafeArea()
                    .opacity(1 - min(abs(dismissOffset) / max(geo.size.height, 1), 0.6))
                if photos.isEmpty {
                    Text("没有照片").foregroundStyle(.white)
                } else {
                    TabView(selection: $index) {
                        ForEach(Array(photos.enumerated()), id: \.element.id) { offset, photo in
                            StagedZoomableImage(image: photo.image)
                                .tag(offset)
                        }
                    }
                    .tabViewStyle(.page(indexDisplayMode: .never))
                    .offset(y: dismissOffset)
                }
                VStack {
                    topBar
                    Spacer()
                    if showBusyIndicator {
                        HStack(spacing: 8) {
                            ProgressView().tint(.white)
                            Text("正在识别证件信息…")
                                .font(.subheadline)
                                .foregroundStyle(.white)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Capsule().fill(Color.white.opacity(0.2)))
                        .padding(.bottom, 10)
                    } else if let message {
                        Text(message)
                            .font(.subheadline)
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(Capsule().fill(Color.white.opacity(0.2)))
                            .padding(.bottom, 10)
                    }
                    bottomBar
                }
            }
            .simultaneousGesture(dismissDragGesture(screenHeight: geo.size.height))
            .onChange(of: photos.count) { _, count in
                if count == 0 {
                    dismiss()
                } else if index >= count {
                    index = count - 1
                }
            }
        }
        .sheet(isPresented: $showShare) {
            if let image = current?.image {
                EditPhotoActivitySheet(items: [image])
            }
        }
        .sheet(isPresented: $showCrop) {
            if let photo = current, let image = photo.image {
                CropView(image: image, fixedAspect: fixedAspect) { cropped in
                    // 只换暂存图并重新识别合并，保存时才落盘
                    onCrop(photo.id, cropped)
                }
            }
        }
        .alert("照片标注", isPresented: $showRename) {
            TextField("如：正面、反面", text: $renameText)
            Button("取消", role: .cancel) {}
            Button("保存") {
                let label = String(
                    renameText.trimmingCharacters(in: .whitespaces).prefix(10))
                guard let photo = current, !label.isEmpty else { return }
                onRename(photo.id, label)
                dismiss()
            }
        }
        .alert("删除这张照片？", isPresented: $showDeleteConfirm) {
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) {
                guard let photo = current else { return }
                onDelete(photo.id)
                dismiss()
            }
        } message: {
            Text("照片文件将从本机删除，无法恢复。")
        }
    }

    /// 下拉关闭：竖直位移为主，松手超过屏高 1/3 关闭（横滑仍是分页）。
    private func dismissDragGesture(screenHeight: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 24)
            .onChanged { value in
                let t = value.translation
                if t.height > 0 && t.height > abs(t.width) {
                    dismissOffset = t.height
                } else if dismissOffset != 0 {
                    dismissOffset = 0
                }
            }
            .onEnded { _ in
                if dismissOffset > screenHeight / 3 {
                    dismiss()
                } else {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                        dismissOffset = 0
                    }
                }
            }
    }

    private var topBar: some View {
        HStack {
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title2)
                    .foregroundStyle(.white)
            }
            .accessibilityLabel("关闭")
            Spacer()
            if let photo = current {
                VStack(spacing: 2) {
                    if !photo.label.isEmpty {
                        Text(photo.label)
                            .font(.subheadline.bold())
                            .foregroundStyle(.white)
                    }
                    Text("\(index + 1) / \(photos.count)")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.7))
                }
            }
            Spacer()
            Color.clear.frame(width: 28, height: 28)
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
    }

    private var bottomBar: some View {
        HStack(spacing: 8) {
            bottomButton("分享", "square.and.arrow.up") {
                if current?.image != nil {
                    showShare = true
                } else {
                    showMessage("照片文件已丢失，无法分享，可删除后重新上传")
                }
            }
            bottomButton("保存到相册", "square.and.arrow.down") { saveToAlbum() }
            bottomButton("裁剪", "crop") {
                if current?.image != nil {
                    showCrop = true
                } else {
                    showMessage("照片文件已丢失，无法裁剪，可删除后重新上传")
                }
            }
            bottomButton("改标注", "tag") {
                renameText = current?.label ?? ""
                showRename = true
            }
            bottomButton("删除", "trash") { showDeleteConfirm = true }
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 16)
    }

    private func bottomButton(_ title: String, _ symbol: String,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: symbol).font(.title3)
                Text(title).font(.caption2)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
        }
        .disabled(current == nil || isBusy)
        .accessibilityLabel(title)
    }

    private func saveToAlbum() {
        guard let image = current?.image else {
            showMessage("照片文件已丢失，无法保存，可删除后重新上传")
            return
        }
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            DispatchQueue.main.async {
                guard status == .authorized || status == .limited else {
                    showMessage("没有相册写入权限，请在系统设置里允许后重试")
                    return
                }
                PHPhotoLibrary.shared().performChanges {
                    PHAssetChangeRequest.creationRequestForAsset(from: image)
                } completionHandler: { success, _ in
                    DispatchQueue.main.async {
                        showMessage(success ? "已保存到相册" : "保存失败，请重试")
                    }
                }
            }
        }
    }

    private func showMessage(_ text: String) {
        message = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            if message == text { message = nil }
        }
    }
}

/// 可捏合缩放、拖动平移、双击放大/复位的图片（查看器内私有）。
private struct StagedZoomableImage: View {
    let image: UIImage?
    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero

    var body: some View {
        GeometryReader { geo in
        Group {
            if let image {
                // 初始整图适配屏幕：显式等比定框，不按原图点尺寸显示。
                let fit = Self.fittedSize(imageSize: image.size, in: geo.size)
                Image(uiImage: image)
                    .resizable()
                    .frame(width: fit.width, height: fit.height)
                    .scaleEffect(scale)
                    .offset(offset)
                    .gesture(
                        MagnificationGesture()
                            .onChanged { value in
                                scale = min(max(lastScale * value, 1), 5)
                            }
                            .onEnded { _ in
                                lastScale = scale
                                if scale <= 1 {
                                    offset = .zero
                                    lastOffset = .zero
                                }
                            }
                    )
                    .simultaneousGesture(
                        DragGesture()
                            .onChanged { value in
                                guard scale > 1 else { return }
                                offset = CGSize(
                                    width: lastOffset.width + value.translation.width,
                                    height: lastOffset.height + value.translation.height
                                )
                            }
                            .onEnded { _ in lastOffset = offset }
                    )
                    .onTapGesture(count: 2) {
                        withAnimation {
                            if scale > 1.01 {
                                scale = 1
                                offset = .zero
                                lastOffset = .zero
                            } else {
                                scale = 2
                            }
                        }
                        lastScale = scale
                    }
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "photo").font(.largeTitle)
                    Text("照片文件已丢失").font(.subheadline)
                }
                .foregroundStyle(.white.opacity(0.7))
            }
        }
        .frame(width: geo.size.width, height: geo.size.height)
        }
    }

    /// 等比适配：整图完整落在 bounds 内（aspect fit）。
    private static func fittedSize(imageSize: CGSize,
                                   in bounds: CGSize) -> CGSize {
        guard imageSize.width > 0, imageSize.height > 0,
              bounds.width > 0, bounds.height > 0 else { return bounds }
        let ratio = min(bounds.width / imageSize.width,
                        bounds.height / imageSize.height)
        return CGSize(width: imageSize.width * ratio,
                      height: imageSize.height * ratio)
    }
}

/// 系统分享菜单（编辑页内私有，分享暂存图片本身）。
private struct EditPhotoActivitySheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController,
                                context: Context) {}
}
