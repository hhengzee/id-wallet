import SwiftUI
import UIKit
import PhotosUI

// MARK: - 详情页（spec-features §3、§6.2、§11）
//
// 结构：顶部悬浮玻璃条（返回 + 类型名 + 分享/编辑/删除）→ 同款卡面
// （DocumentCardView，号码打码与「证件号码」行眼睛联动）→ 信息列表
// →「复制全部 / 修改」并排按钮 → 证件上传网格 → 原 PDF 行。
// Flutter 详情页没有的行不留：无「复制信息」（首页展开面板才有）、
// 无「隐藏」（首页左滑）、无「识别原文」（编辑页才有）、无照片区
// 「分享全部照片」行（顶部玻璃条分享即分享全部）、无底部编辑/删除区。

struct DocumentDetailView: View {
    let documentId: String
    @ObservedObject var store: Store
    /// 卡面明文覆盖层要跟随主题（左偏移 / 下部前景色），与 CardView 同源。

    @Environment(\.dismiss) private var dismiss
    @State private var showNumber = false
    @State private var showSecurityCode = false
    @State private var showEdit = false
    @State private var showDeleteConfirm = false
    @State private var viewerIndex: Int?
    @State private var toast: String?
    @State private var showAddPhotoOptions = false
    @State private var showCamera = false
    @State private var showPhotoPicker = false
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var sharePayload: DetailSharePayload?
    @State private var isRecognizing = false
    @State private var alertTitle = ""
    @State private var alertMessage = ""
    @State private var showAlert = false

    private var doc: DocumentRecord? {
        store.documents.first { $0.id == documentId }
    }

    private func typeName(_ doc: DocumentRecord) -> String {
        store.types.first { $0.id == doc.typeId }?.name ?? "其他"
    }

    var body: some View {
        Group {
            if let doc {
                content(doc)
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "doc.questionmark").font(.largeTitle)
                    Text("证件不存在").foregroundStyle(.secondary)
                    Button("返回") { dismiss() }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        // 顶部是自绘悬浮玻璃条，系统导航栏隐藏（返回走玻璃条左钮，
        // 侧边右滑降下关闭由外层 EdgeSwipeDownPage / 导航栈手势兜底）。
        .navigationTitle(doc.map { typeName($0) } ?? "证件详情")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .navigationBar)
        .overlay(alignment: .bottom) {
            if let toast {
                Text(toast)
                    .font(.subheadline)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(Capsule().fill(Color.black.opacity(0.75)))
                    .foregroundStyle(.white)
                    .padding(.bottom, 24)
                    .allowsHitTesting(false)
            }
        }
    }

    // MARK: 顶部悬浮玻璃条

    private func glassBar(_ doc: DocumentRecord) -> some View {
        HStack(spacing: 4) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 17, weight: .semibold))
                    .frame(width: 40, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("返回")
            Text(typeName(doc))
                .font(.headline)
                .lineLimit(1)
            Spacer(minLength: 8)
            Button {
                shareAllPhotos(doc)
            } label: {
                Image(systemName: "square.and.arrow.up")
                    .frame(width: 40, height: 44)
                    .contentShape(Rectangle())
            }
            .disabled(store.photos(for: doc.id).isEmpty)
            .accessibilityLabel("分享照片")
            Button {
                showEdit = true
            } label: {
                Image(systemName: "pencil")
                    .frame(width: 40, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("编辑")
            Button(role: .destructive) {
                showDeleteConfirm = true
            } label: {
                Image(systemName: "trash")
                    .frame(width: 40, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("删除")
        }
        .foregroundStyle(.primary)
        .padding(.horizontal, 8)
        .glassCapsule()
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    // MARK: 主体

    @ViewBuilder
    private func content(_ doc: DocumentRecord) -> some View {
        ScrollView {
            VStack(spacing: 16) {
                cardSection(doc)
                infoSection(doc)
                HStack(spacing: 12) {
                    Button {
                        copy(copyAllText(doc))
                    } label: {
                        Label("复制全部", systemImage: "doc.on.doc")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 4)
                    }
                    .buttonStyle(.bordered)
                    Button {
                        showEdit = true
                    } label: {
                        Label("修改", systemImage: "pencil")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 4)
                    }
                    .buttonStyle(.bordered)
                }
                photosSection(doc)
                if let pdfPath = doc.sourcePdfPath, !pdfPath.isEmpty {
                    pdfSection(doc, pdfPath: pdfPath)
                }
            }
            .padding(.horizontal, 16)
            // 玻璃条悬浮在顶部，内容首屏让出其高度，滚动时从其下穿过。
            .padding(.top, 72)
            .padding(.bottom, 32)
        }
        .overlay(alignment: .top) {
            glassBar(doc)
        }
        .overlay {
            if isRecognizing {
                VStack(spacing: 10) {
                    ProgressView()
                    Text("正在识别照片…").font(.subheadline)
                }
                .padding(20)
                .background(RoundedRectangle(cornerRadius: 14)
                    .fill(Color(.systemBackground).opacity(0.92)))
                .shadow(radius: 8)
            }
        }
        .confirmationDialog("添加照片", isPresented: $showAddPhotoOptions,
                            titleVisibility: .hidden) {
            // 延迟一拍再弹，避免与 confirmationDialog 的消失动画抢呈现。
            Button("拍照") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    showCamera = true
                }
            }
            Button("从相册选择") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    showPhotoPicker = true
                }
            }
            Button("取消", role: .cancel) {}
        }
        .sheet(isPresented: $showCamera) {
            CameraPicker { image in
                showCamera = false
                Task { await addPhotos([image], to: doc, loadFailures: 0) }
            }
        }
        .photosPicker(isPresented: $showPhotoPicker,
                      selection: $pickerItems, matching: .images)
        .onChange(of: pickerItems) { _, items in
            guard !items.isEmpty else { return }
            pickerItems = []
            Task {
                // 选图加载与识别共用同一个等待框，多张只弹一次。
                isRecognizing = true
                var images: [UIImage] = []
                var failures = 0
                for item in items {
                    if let data = try? await item.loadTransferable(type: Data.self),
                       let image = UIImage(data: data) {
                        images.append(image)
                    } else {
                        failures += 1
                    }
                }
                if images.isEmpty {
                    isRecognizing = false
                    showPhotoFailure(failed: failures, added: 0)
                } else {
                    await addPhotos(images, to: doc, loadFailures: failures)
                }
            }
        }
        .sheet(item: $sharePayload) { payload in
            DetailActivitySheet(items: payload.urls, subject: payload.subject)
        }
        .sheet(isPresented: $showEdit, onDismiss: { store.reload() }) {
            DocumentEditView(document: doc, store: store)
        }
        .fullScreenCover(item: Binding(
            get: { viewerIndex.map { DetailViewerIndex(value: $0) } },
            set: { viewerIndex = $0?.value }
        )) { item in
            PhotoViewer(
                photos: store.photos(for: doc.id),
                index: item.value,
                store: store,
                // ID-1 四类裁剪框固定卡片比例（spec §4.2）。
                cropFixedAspect: ["id_card", "bank_card", "driver_license",
                                  "social_security"].contains(doc.typeId),
                // 详情页入口无裁剪（spec §4.1，裁剪仅编辑页入口）。
                allowCrop: false
            ) {
                store.reload()
            }
        }
        .alert("删除这张证件？", isPresented: $showDeleteConfirm) {
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) {
                store.softDelete(id: doc.id)
                ReminderService.cancel(documentId: doc.id)
                dismiss()
            }
        } message: {
            Text("删除后不会立即销毁，可在 30 天内在设置－最近删除中恢复。")
        }
        .alert(alertTitle, isPresented: $showAlert) {
            Button("知道了", role: .cancel) {}
        } message: {
            Text(alertMessage)
        }
    }

    // MARK: 卡面（与首页同款，号码与证件号码行眼睛联动）

    /// 卡面号码与证件号码行眼睛联动：showNumber 直传卡面，
    /// 打开显示明文、关闭打码（空号码恒「未填写」）。
    @ViewBuilder
    private func cardSection(_ doc: DocumentRecord) -> some View {
        DocumentCardView(document: doc, typeName: typeName(doc),
                         showNumber: showNumber)
    }

    // MARK: 信息列表

    @ViewBuilder
    private func infoSection(_ doc: DocumentRecord) -> some View {
        let rows = fieldRowViews(doc)
        VStack(spacing: 0) {
            ForEach(rows.indices, id: \.self) { offset in
                if offset > 0 {
                    Divider().padding(.leading, 96)
                }
                rows[offset]
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
            }
        }
        .background(Color(.systemBackground),
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    /// 字段行顺序（spec §3.2）：主姓名 → 证件号码 → 期限 →
    /// 其余结构化字段（去重核心覆盖键与主姓名）→ schema 外遗留字段
    /// → 备注。不显示证件类型与证件名称。
    private func fieldRowViews(_ doc: DocumentRecord) -> [AnyView] {
        let defs = Schemas.fields(for: doc.typeId)
        let primaryKey = Schemas.primaryNameKey(for: doc.typeId)
        let covered = Schemas.coreCoveredKeys(for: doc.typeId)
        var rows: [AnyView] = []

        if let primaryKey,
           let def = defs.first(where: { $0.key == primaryKey }),
           let value = doc.fields[primaryKey], !value.isEmpty {
            rows.append(AnyView(plainRow(doc: doc, def: def, value: value)))
        }

        rows.append(AnyView(numberRow(doc)))
        rows.append(AnyView(periodRow(doc)))

        for def in defs where def.key != primaryKey && !covered.contains(def.key) {
            guard let value = doc.fields[def.key], !value.isEmpty,
                  !(def.key == "number" && value == doc.number) else { continue }
            if def.key == "security_code" {
                rows.append(AnyView(securityCodeRow(doc: doc, def: def, value: value)))
            } else {
                rows.append(AnyView(plainRow(doc: doc, def: def, value: value)))
            }
        }

        let knownKeys = Set(defs.map { $0.key })
        for key in doc.fields.keys.filter({ !knownKeys.contains($0) }).sorted() {
            if let value = doc.fields[key], !value.isEmpty {
                rows.append(AnyView(plainRow(
                    doc: doc, def: FieldDef(key: key, label: key), value: value)))
            }
        }

        if !doc.notes.isEmpty {
            rows.append(AnyView(
                HStack(alignment: .top, spacing: 12) {
                    Text("备注").foregroundStyle(.secondary)
                        .frame(width: 84, alignment: .leading)
                    Text(doc.notes).frame(maxWidth: .infinity, alignment: .leading)
                    copyButton(doc.notes, label: "备注")
                }
            ))
        }
        return rows
    }

    private func displayValue(_ def: FieldDef, _ value: String) -> String {
        displayFieldValue(kind: def.kind, value: value)
    }

    /// 字段橙色提示（与编辑页同口径）：出生/性别先与身份证号
    /// （驾驶证证号）内嵌信息交叉校验，命中优先于格式校验；
    /// 号码取核心号码，为空时回退 fields 里的号码字段。
    private func issue(doc: DocumentRecord, key: String, value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if key == "birth_date" || key == "gender" {
            let idNumber = !doc.number
                .trimmingCharacters(in: .whitespaces).isEmpty
                ? doc.number
                : (Schemas.numberKey(for: doc.typeId)
                    .flatMap { doc.fields[$0] } ?? "")
            if let cross = Validators.crossIssue(
                typeId: doc.typeId, key: key, value: trimmed,
                idNumber: idNumber) {
                return cross
            }
        }
        return Validators.issue(typeId: doc.typeId, key: key, value: trimmed)
    }

    @ViewBuilder
    private func plainRow(doc: DocumentRecord, def: FieldDef, value: String) -> some View {
        let issue = issue(doc: doc, key: def.key, value: value)
        HStack(alignment: .top, spacing: 12) {
            Text(def.label).foregroundStyle(.secondary).frame(width: 84, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(displayValue(def, value))
                    .foregroundStyle(issue == nil ? Color.primary : Color.orange)
                if let issue {
                    Text(issue).font(.caption).foregroundStyle(.orange)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            copyButton(displayValue(def, value), label: def.label)
        }
    }

    @ViewBuilder
    private func numberRow(_ doc: DocumentRecord) -> some View {
        let numberKey = Schemas.numberKey(for: doc.typeId) ?? "number"
        let issue = doc.number.isEmpty ? nil
            : Validators.issue(typeId: doc.typeId, key: numberKey, value: doc.number)
        HStack(alignment: .top, spacing: 12) {
            Text("证件号码").foregroundStyle(.secondary).frame(width: 84, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(doc.number.isEmpty ? "未填写"
                     : (showNumber ? doc.number : maskNumber(doc.number)))
                    .foregroundStyle(issue == nil ? Color.primary : Color.orange)
                if let issue {
                    Text(issue).font(.caption).foregroundStyle(.orange)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if !doc.number.isEmpty {
                Button {
                    showNumber.toggle()
                } label: {
                    Image(systemName: showNumber ? "eye.slash" : "eye")
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(showNumber ? "隐藏号码" : "显示号码")
                copyButton(doc.number, label: "证件号码")
            }
        }
    }

    @ViewBuilder
    private func securityCodeRow(doc: DocumentRecord, def: FieldDef, value: String) -> some View {
        let issue = Validators.issue(typeId: doc.typeId, key: def.key, value: value)
        HStack(alignment: .top, spacing: 12) {
            Text(def.label).foregroundStyle(.secondary).frame(width: 84, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(showSecurityCode ? value : String(repeating: "•", count: value.count))
                    .foregroundStyle(issue == nil ? Color.primary : Color.orange)
                if let issue {
                    Text(issue).font(.caption).foregroundStyle(.orange)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                showSecurityCode.toggle()
            } label: {
                Image(systemName: showSecurityCode ? "eye.slash" : "eye")
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(showSecurityCode ? "隐藏安全码" : "显示安全码")
            copyButton(value, label: def.label)
        }
    }

    // MARK: 期限行（起始日兜底 / 长期 / 校验橙标 / 到期红标）

    private struct PeriodDisplay {
        var text: String
        var hasValue: Bool
        var issue: String?
        var expiry: Date?
    }

    /// 期限展示口径（spec §3.2.3）：
    /// - 起始日取 issueDate，老记录为空时从期限文本取起始日兜底
    ///   （validityStartOf），再兜底户口本签发日期字段；
    /// - 截止日取 expiryDate，老记录为空时从期限文本 / 银行卡月年兜底；
    /// - 期限文本为「长期」且无截止日时显示含「长期」；
    /// - 校验问题（期限文本 / 月年 / 签发日期格式、起止颠倒）橙标。
    private func periodDisplay(_ doc: DocumentRecord) -> PeriodDisplay {
        let periodKey = Schemas.periodKey(for: doc.typeId)
        let periodText = periodKey.flatMap { doc.fields[$0] }
            ?? doc.fields["valid_period"]
            ?? doc.fields["insurance_period"]
        let parsed = periodText.map { parseDateText($0) }
        let isLongTerm = doc.expiryDate == nil
            && (parsed?.isLongTerm == true
                || (periodText?.contains("长期") ?? false))

        var start = validityStartOf(issueDate: doc.issueDate, periodText: periodText)
        if start == nil, let issueText = doc.fields["issue_date"] {
            let issueParsed = parseDateText(issueText)
            start = issueParsed.end ?? issueParsed.start
        }
        var end = doc.expiryDate
        if end == nil && !isLongTerm {
            end = parsed?.end ?? parseMonthYear(doc.fields["expiry_date"] ?? "")
        }

        let text: String
        if isLongTerm {
            text = start.map { "\(formatDateCN($0)) — 长期" } ?? "长期"
        } else {
            text = formatPeriodRange(start: start, end: end)
        }

        var issue: String? = nil
        if let periodText, !periodText.trimmingCharacters(in: .whitespaces).isEmpty {
            issue = Validators.issue(typeId: doc.typeId,
                                     key: periodKey ?? "valid_period",
                                     value: periodText)
        } else if doc.typeId == "bank_card",
                  let expiryText = doc.fields["expiry_date"], !expiryText.isEmpty {
            issue = Validators.issue(typeId: doc.typeId, key: "expiry_date",
                                     value: expiryText)
        } else if doc.typeId == "household",
                  let issueText = doc.fields["issue_date"], !issueText.isEmpty {
            issue = Validators.issue(typeId: doc.typeId, key: "issue_date",
                                     value: issueText)
        }
        if issue == nil, let start, let end, start > end {
            issue = "有效期起止颠倒"
        }

        return PeriodDisplay(
            text: text,
            hasValue: start != nil || end != nil || isLongTerm,
            issue: issue,
            expiry: end)
    }

    @ViewBuilder
    private func periodRow(_ doc: DocumentRecord) -> some View {
        let label = doc.typeId == "insurance" ? "保险期" : "有效期限"
        let display = periodDisplay(doc)
        let soon = display.expiry.map { expiry in
            let calendar = Calendar.current
            let days = calendar.dateComponents(
                [.day],
                from: calendar.startOfDay(for: Date()),
                to: calendar.startOfDay(for: expiry)
            ).day ?? Int.max
            return days <= 30
        } ?? false
        HStack(alignment: .top, spacing: 12) {
            Text(label).foregroundStyle(.secondary).frame(width: 84, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(display.text)
                    .foregroundStyle(display.issue != nil ? Color.orange
                                     : soon ? Color.red : Color.primary)
                if let issue = display.issue {
                    Text(issue).font(.caption).foregroundStyle(.orange)
                }
                if soon, let expiry = display.expiry {
                    Text(expiryCaption(doc, expiry: expiry))
                        .font(.caption).foregroundStyle(.red)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if display.hasValue {
                copyButton(display.text, label: label)
            }
        }
    }

    /// 到期状态小字（截止日可能来自期限文本兜底，借副本算天数）。
    private func expiryCaption(_ doc: DocumentRecord, expiry: Date) -> String {
        var copy = doc
        copy.expiryDate = expiry
        return expiryText(for: copy)
    }

    private func copyButton(_ text: String, label: String) -> some View {
        Button {
            copy(text)
        } label: {
            Image(systemName: "doc.on.doc")
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("复制\(label)")
    }

    // MARK: 照片网格 / 原 PDF

    @ViewBuilder
    private func photosSection(_ doc: DocumentRecord) -> some View {
        let photos = store.photos(for: doc.id)
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("证件上传").font(.headline)
                Spacer()
                Text("已添加 \(photos.count) 张")
                    .font(.subheadline).foregroundStyle(.secondary)
                Button("添加") {
                    showAddPhotoOptions = true
                }
                .disabled(isRecognizing)
            }
            if photos.isEmpty {
                Text("还没有照片。建议拍摄证件正反面，照片只保存在本机。")
                    .foregroundStyle(.secondary)
            } else {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()),
                                    GridItem(.flexible())], spacing: 8) {
                    ForEach(Array(photos.enumerated()), id: \.element.id) { offset, photo in
                        Button {
                            viewerIndex = offset
                        } label: {
                            ZStack(alignment: .bottom) {
                                if let image = UIImage(
                                    contentsOfFile: store.photoURL(photo.path).path) {
                                    Image(uiImage: image)
                                        .resizable()
                                        .scaledToFill()
                                        .frame(height: 84)
                                        .clipped()
                                } else {
                                    Rectangle()
                                        .fill(Color.secondary.opacity(0.15))
                                        .frame(height: 84)
                                        .overlay(Image(systemName: "photo")
                                            .foregroundStyle(.secondary))
                                }
                                if !photo.label.isEmpty {
                                    Text(photo.label)
                                        .font(.caption2)
                                        .foregroundStyle(.white)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 2)
                                        .background(Color.black.opacity(0.55))
                                }
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(16)
        .background(Color(.systemBackground),
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    /// 原 PDF 行（spec §3.1/§7）：「原 PDF 文件」+「分享」，
    /// subject「原 PDF」；文件不在本机时提示，不静默无反应。
    @ViewBuilder
    private func pdfSection(_ doc: DocumentRecord, pdfPath: String) -> some View {
        HStack {
            Label("原 PDF 文件", systemImage: "doc.richtext")
            Spacer()
            Button("分享") {
                let url = store.pdfURL(pdfPath)
                if FileManager.default.fileExists(atPath: url.path) {
                    sharePayload = DetailSharePayload(urls: [url], subject: "原 PDF")
                } else {
                    showToast("原 PDF 文件已不在本机")
                }
            }
        }
        .padding(16)
        .background(Color(.systemBackground),
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    // MARK: 分享（subject：全部照片 = 类型名，原 PDF =「原 PDF」，spec §11）

    private func shareablePhotoURLs(_ doc: DocumentRecord) -> [URL] {
        store.photos(for: doc.id)
            .map { store.photoURL($0.path) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    private func shareAllPhotos(_ doc: DocumentRecord) {
        let urls = shareablePhotoURLs(doc)
        if urls.isEmpty {
            showToast("照片文件已丢失，无法分享，可删除后重新上传")
        } else {
            sharePayload = DetailSharePayload(urls: urls, subject: typeName(doc))
        }
    }

    // MARK: 直接添加照片（立即入库 + OCR 按置信度合并，spec §3.1/§5.2）

    private func nextPhotoLabel(existingCount: Int) -> String {
        if existingCount == 0 { return "正面" }
        if existingCount == 1 { return "反面" }
        return "照片 \(existingCount + 1)"
    }

    /// 失败图不静默丢：弹框说明张数与原因（spec §4.3）。
    private func showPhotoFailure(failed: Int, added: Int) {
        guard failed > 0 else { return }
        alertTitle = "照片添加失败"
        if added > 0 {
            alertMessage = "有 \(failed) 张照片无法读取，已添加其余 \(added) 张。"
                + "请换一张照片试试。"
        } else if failed == 1 {
            alertMessage = "这张照片无法读取，请换一张照片试试。"
        } else {
            alertMessage = "这 \(failed) 张照片无法读取，请换一张照片试试。"
        }
        showAlert = true
    }

    /// 拍照/相册选图后：逐张存盘立即入库，再逐张 OCR 按置信度合并
    /// 回本条记录（手动字段 1.0 保护、类型未定时自动判定，
    /// 口径同编辑页 §5.2）；整批共用一个识别等待框，只弹一次。
    /// loadFailures 为选图阶段已失败张数，合并本批存盘失败一并提示。
    @MainActor
    private func addPhotos(_ images: [UIImage], to doc: DocumentRecord,
                           loadFailures: Int) async {
        guard !images.isEmpty else { return }
        isRecognizing = true
        defer { isRecognizing = false }

        var added: [(photo: DocPhoto, image: UIImage)] = []
        var saveFailures = 0
        var count = store.photos(for: doc.id).count
        for image in images {
            let normalized = normalizedImage(image)
            let fileName = savePhotoImage(normalized, store: store)
            // savePhotoImage 写盘失败不报错，落盘核对后才入库，
            // 失败图计数提示、不留指向不存在文件的记录。
            guard FileManager.default.fileExists(
                atPath: store.photoURL(fileName).path) else {
                saveFailures += 1
                continue
            }
            let photo = DocPhoto(documentId: doc.id, path: fileName,
                                 label: nextPhotoLabel(existingCount: count))
            store.addPhoto(photo)
            added.append((photo, normalized))
            count += 1
        }

        guard let latest = store.documents.first(where: { $0.id == doc.id })
        else {
            showPhotoFailure(failed: loadFailures + saveFailures,
                             added: added.count)
            return
        }
        var merge = DetailMergeState(record: latest)
        for item in added {
            let hint = merge.record.typeId.isEmpty ? nil : merge.record.typeId
            let result = await OCRService.recognize(
                image: item.image, hintTypeId: hint)
            // 转正后的图片覆写回照片文件。
            if let corrected = result.correctedImage,
               let data = normalizedImage(corrected)
                   .jpegData(compressionQuality: 0.9) {
                try? data.write(to: store.photoURL(item.photo.path))
            }
            merge.apply(result, store: store)
            store.save(merge.record)
        }
        store.reload()
        ReminderService.rescheduleAll(store: store)

        let failed = loadFailures + saveFailures
        if failed > 0 {
            showPhotoFailure(failed: failed, added: added.count)
        } else if let detected = merge.detectedTypeName {
            showToast("已识别为\(detected)，已添加 \(added.count) 张照片")
        } else {
            showToast("已添加 \(added.count) 张照片")
        }
    }

    // MARK: 复制全部（spec §6.2）

    private func copyAllText(_ doc: DocumentRecord) -> String {
        let defs = Schemas.fields(for: doc.typeId)
        let primaryKey = Schemas.primaryNameKey(for: doc.typeId)
        let covered = Schemas.coreCoveredKeys(for: doc.typeId)
        var lines: [String] = []

        if let primaryKey,
           let def = defs.first(where: { $0.key == primaryKey }),
           let value = doc.fields[primaryKey], !value.isEmpty {
            lines.append("\(def.label)：\(value)")
        }
        if !doc.number.isEmpty {
            lines.append("证件号码：\(doc.number)")
        }
        let period = periodDisplay(doc)
        if period.hasValue {
            let label = doc.typeId == "insurance" ? "保险期" : "有效期限"
            lines.append("\(label)：\(period.text)")
        }
        for def in defs where def.key != primaryKey && !covered.contains(def.key) {
            guard let value = doc.fields[def.key], !value.isEmpty else { continue }
            if def.key == "number" && value == doc.number { continue }
            lines.append("\(def.label)：\(displayValue(def, value))")
        }
        let knownKeys = Set(defs.map { $0.key })
        for key in doc.fields.keys.filter({ !knownKeys.contains($0) }).sorted() {
            if let value = doc.fields[key], !value.isEmpty {
                lines.append("\(key)：\(value)")
            }
        }
        if !doc.notes.isEmpty {
            lines.append("备注：\(doc.notes)")
        }
        return lines.joined(separator: "\n")
    }

    private func copy(_ text: String) {
        guard !text.isEmpty else { return }
        UIPasteboard.general.string = text
        showToast("已复制")
    }

    private func showToast(_ text: String) {
        toast = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
            if toast == text { toast = nil }
        }
    }
}

// MARK: - OCR 合并状态（口径同编辑页 §5.2，作用于已入库记录）

/// 一批照片的合并状态：置信度跨张携带（逐张落库后不重算，
/// 避免手动清空等 1.0 保护在批内丢失）。已有非空字段无置信度
/// 记录（旧数据/手动填）按 1.0 保护；号码/日期只在置信度更高
/// 或校验由败转胜时替换，手动改过（1.0）永不覆盖。
private struct DetailMergeState {
    var record: DocumentRecord
    var detectedTypeName: String?

    private var fieldConfidence: [String: Double]
    private var numberConfidence: Double
    private var issueDateConfidence: Double
    private var expiryDateConfidence: Double
    private var expiryIsLongTerm: Bool

    init(record: DocumentRecord) {
        var r = record
        // 核心字段老记录兜底：号码/起止日只在 fields 里时先回填，
        // 后续核心同步才不会把它们冲掉（与期限行展示兜底同源）。
        let numberKey = Schemas.numberKey(for: r.typeId) ?? "number"
        if r.number.trimmingCharacters(in: .whitespaces).isEmpty {
            let fallback = r.fields[numberKey] ?? r.fields["number"] ?? ""
            if !fallback.trimmingCharacters(in: .whitespaces).isEmpty {
                r.number = fallback
            }
        }
        let periodKey = Schemas.periodKey(for: r.typeId)
        let periodText = periodKey.flatMap { r.fields[$0] }
            ?? r.fields["valid_period"]
            ?? r.fields["insurance_period"]
        let parsed = periodText.map { parseDateText($0) }
        let longTerm = r.expiryDate == nil
            && (parsed?.isLongTerm == true
                || (periodText?.contains("长期") ?? false))
        if r.issueDate == nil {
            r.issueDate = validityStartOf(issueDate: nil, periodText: periodText)
            if r.issueDate == nil, let issueText = r.fields["issue_date"] {
                let issueParsed = parseDateText(issueText)
                r.issueDate = issueParsed.end ?? issueParsed.start
            }
        }
        if r.expiryDate == nil && !longTerm {
            r.expiryDate = parsed?.end
                ?? parseMonthYear(r.fields["expiry_date"] ?? "")
        }
        self.record = r
        self.expiryIsLongTerm = longTerm

        var confidence = r.fieldConfidence
        for (key, value) in r.fields
        where !value.trimmingCharacters(in: .whitespaces).isEmpty
            && confidence[key] == nil {
            confidence[key] = 1.0
        }
        self.fieldConfidence = confidence
        self.numberConfidence = r.number.isEmpty
            ? 0 : (confidence[numberKey] ?? confidence["number"] ?? 1.0)
        let periodConfidence = periodKey.flatMap { confidence[$0] }
        self.issueDateConfidence = r.issueDate == nil
            ? 0 : (periodConfidence ?? confidence["issue_date"] ?? 1.0)
        self.expiryDateConfidence = r.expiryDate == nil && !longTerm
            ? 0 : (periodConfidence ?? confidence["expiry_date"] ?? 1.0)
    }

    // MARK: 校验（与详情/编辑页同口径，含出生/性别交叉校验）

    private func issue(key: String, value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if key == "birth_date" || key == "gender" {
            let idNumber = !record.number
                .trimmingCharacters(in: .whitespaces).isEmpty
                ? record.number
                : (Schemas.numberKey(for: record.typeId)
                    .flatMap { record.fields[$0] } ?? "")
            if let cross = Validators.crossIssue(
                typeId: record.typeId, key: key, value: trimmed,
                idNumber: idNumber) {
                return cross
            }
        }
        return Validators.issue(typeId: record.typeId, key: key, value: trimmed)
    }

    /// 是否用新识别值替换现有值：现有为空（且非手动清空）填入；
    /// 手动改过（1.0）永不覆盖；校验通过者优先于失败者；
    /// 同为通过/失败时置信度高者胜，平局保留现有。
    private func shouldReplace(existing: String, existingConfidence: Double,
                               incoming: String, incomingConfidence: Double,
                               key: String) -> Bool {
        let existingTrimmed = existing
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if existingTrimmed.isEmpty {
            return existingConfidence < 1.0
        }
        if existingConfidence >= 1.0 { return false }
        let existingValid = issue(key: key, value: existingTrimmed) == nil
        let incomingValid = issue(key: key, value: incoming) == nil
        if existingValid != incomingValid { return incomingValid }
        return incomingConfidence > existingConfidence
    }

    private mutating func mergeField(key: String, value: String,
                                     confidence: Double) {
        let existing = record.fields[key] ?? ""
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
        record.fields[key] = value
        fieldConfidence[key] = confidence
    }

    private func normalizedNumber(_ value: String) -> String {
        value.filter { !$0.isWhitespace }.uppercased()
    }

    private mutating func mergeNumber(value: String, confidence: Double,
                                      key: String) {
        if !record.number.isEmpty,
           normalizedNumber(record.number) == normalizedNumber(value) {
            numberConfidence = max(numberConfidence, confidence)
        } else if shouldReplace(existing: record.number,
                                existingConfidence: numberConfidence,
                                incoming: value,
                                incomingConfidence: confidence,
                                key: key) {
            record.number = value
            numberConfidence = confidence
        }
        let syncKey = Schemas.numberKey(for: record.typeId) ?? "number"
        if record.number.trimmingCharacters(in: .whitespaces).isEmpty {
            record.fields.removeValue(forKey: syncKey)
            fieldConfidence.removeValue(forKey: syncKey)
        } else {
            record.fields[syncKey] = record.number
            fieldConfidence[syncKey] = numberConfidence
        }
    }

    private mutating func mergeIssueDate(_ date: Date?, confidence: Double) {
        guard let date else { return }
        if let existing = record.issueDate {
            if Calendar.current.isDate(existing, inSameDayAs: date) {
                issueDateConfidence = max(issueDateConfidence, confidence)
            } else if issueDateConfidence < 1.0,
                      confidence > issueDateConfidence {
                record.issueDate = date
                issueDateConfidence = confidence
            }
        } else if issueDateConfidence < 1.0 {
            record.issueDate = date
            issueDateConfidence = confidence
        }
    }

    private mutating func mergeExpiryDate(_ date: Date?, confidence: Double) {
        guard let date else { return }
        if let existing = record.expiryDate {
            if Calendar.current.isDate(existing, inSameDayAs: date) {
                expiryDateConfidence = max(expiryDateConfidence, confidence)
            } else if expiryDateConfidence < 1.0,
                      confidence > expiryDateConfidence {
                record.expiryDate = date
                expiryDateConfidence = confidence
                expiryIsLongTerm = false
            }
        } else if expiryDateConfidence < 1.0,
                  !expiryIsLongTerm || confidence > expiryDateConfidence {
            record.expiryDate = date
            expiryDateConfidence = confidence
            expiryIsLongTerm = false
        }
    }

    private mutating func mergeLongTermExpiry(confidence: Double) {
        guard expiryDateConfidence < 1.0 else { return }
        if record.expiryDate != nil {
            guard confidence > expiryDateConfidence else { return }
            record.expiryDate = nil
        }
        expiryIsLongTerm = true
        expiryDateConfidence = max(expiryDateConfidence, confidence)
    }

    private mutating func applyPeriodText(_ text: String, confidence: Double) {
        let parsed = parseDateText(text)
        mergeIssueDate(parsed.start, confidence: confidence)
        if parsed.isLongTerm {
            mergeLongTermExpiry(confidence: confidence)
        } else {
            mergeExpiryDate(parsed.end, confidence: confidence)
        }
    }

    /// 银行卡持卡人为空时默认主成员真实姓名（置信度 0.5，
    /// 真识别可覆盖，手动清空不回填，绝不填「我」）。
    private mutating func applyBankHolderDefaultIfNeeded(store: Store) {
        guard record.typeId == "bank_card" else { return }
        let existing = (record.fields["holder_name"] ?? "")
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
        record.fields["holder_name"] = name
        fieldConfidence["holder_name"] = 0.5
    }

    /// 合并一张照片的识别结果并同步核心字段回 fields（同编辑页保存口径）。
    mutating func apply(_ result: OCRResult, store: Store) {
        // 类型自动判定：仅未定类型时采纳识别类型（已定类型按该类型
        // 解析、不被单张照片改类）；label 为空/「证件」时同步类型名，
        // 保证搜索按类型名命中。
        if record.typeId.isEmpty, let recognized = result.typeId,
           !recognized.isEmpty {
            record.typeId = recognized
            if let name = store.types.first(where: { $0.id == recognized })?.name {
                detectedTypeName = name
                let label = record.label
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if label.isEmpty || label == "证件" {
                    record.label = name
                }
            }
        }

        let numberKey = Schemas.numberKey(for: record.typeId)
        let periodKey = Schemas.periodKey(for: record.typeId)
        let schemaOrder = Schemas.fields(for: record.typeId).map { $0.key }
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

        // 银行卡卡组织按卡号 BIN 推断（空缺补填；BIN 推导值随卡号
        // 更新，卡面文字识别 0.9 与手动选择 1.0 不动）。
        if record.typeId == "bank_card", !record.number.isEmpty,
           let scheme = cardSchemeFromBin(record.number) {
            let existingScheme = (record.fields["card_scheme"] ?? "")
                .trimmingCharacters(in: .whitespaces)
            if (existingScheme.isEmpty
                    && (fieldConfidence["card_scheme"] ?? 0) < 1.0)
                || ((fieldConfidence["card_scheme"] ?? 0) <= 0.85
                    && existingScheme != scheme) {
                record.fields["card_scheme"] = scheme
                fieldConfidence["card_scheme"] = 0.85
            }
        }
        applyBankHolderDefaultIfNeeded(store: store)

        let raw = result.rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !raw.isEmpty {
            if let existing = record.ocrText, !existing.isEmpty {
                record.ocrText = existing + "\n" + raw
            } else {
                record.ocrText = raw
            }
        }
        syncCoreFields()
        record.updatedAt = Date()
    }

    /// 核心字段同步回结构化字段并去重（同编辑页保存口径）：
    /// 号码键、期限键序列化、银行卡月年、户口本签发日期；
    /// 无日期时不冲掉解析不出的遗留期限文本（留给期限行橙标）。
    private mutating func syncCoreFields() {
        var fieldsOut: [String: String] = [:]
        for (key, value) in record.fields {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { fieldsOut[key] = trimmed }
        }

        let trimmedNumber = record.number
            .trimmingCharacters(in: .whitespacesAndNewlines)
        record.number = trimmedNumber
        let numberSyncKey = Schemas.numberKey(for: record.typeId) ?? "number"
        if trimmedNumber.isEmpty {
            fieldsOut.removeValue(forKey: numberSyncKey)
        } else {
            fieldsOut[numberSyncKey] = trimmedNumber
        }

        if let periodKey = Schemas.periodKey(for: record.typeId) {
            let periodText = formatPeriodText(
                record.issueDate, record.expiryDate, longTerm: expiryIsLongTerm)
            if !periodText.isEmpty {
                fieldsOut[periodKey] = periodText
            }
        }
        if record.typeId == "bank_card", let expiry = record.expiryDate {
            fieldsOut["expiry_date"] = monthYearString(expiry)
        }
        if record.typeId == "household", let issue = record.issueDate {
            fieldsOut["issue_date"] = isoDateString(issue)
        }

        // 号码类字段同值去重，优先当前类型号码键。
        let numberClassKeys: Set<String> = [
            "number", "id_number", "passport_number", "license_number",
            "card_number", "social_number", "household_number", "policy_number",
        ]
        var seen: Set<String> = []
        let dedupeOrder = [numberSyncKey]
            + numberClassKeys.filter { $0 != numberSyncKey }.sorted()
        for key in dedupeOrder {
            guard let value = fieldsOut[key] else { continue }
            let normalized = normalizedNumber(value)
            guard !normalized.isEmpty else { continue }
            if seen.contains(normalized) {
                fieldsOut.removeValue(forKey: key)
            } else {
                seen.insert(normalized)
            }
        }

        var confidenceOut = fieldConfidence.filter { fieldsOut[$0.key] != nil }
        if fieldsOut[numberSyncKey] != nil, numberConfidence > 0 {
            confidenceOut[numberSyncKey] = numberConfidence
            fieldConfidence[numberSyncKey] = numberConfidence
        }
        if let periodKey = Schemas.periodKey(for: record.typeId),
           fieldsOut[periodKey] != nil {
            var sides: [Double] = []
            if record.issueDate != nil { sides.append(issueDateConfidence) }
            if record.expiryDate != nil || expiryIsLongTerm {
                sides.append(expiryDateConfidence)
            }
            if let periodConfidence = sides.min(), periodConfidence > 0 {
                confidenceOut[periodKey] = periodConfidence
                fieldConfidence[periodKey] = periodConfidence
            }
        }
        if record.typeId == "bank_card", fieldsOut["expiry_date"] != nil,
           expiryDateConfidence > 0 {
            confidenceOut["expiry_date"] = expiryDateConfidence
            fieldConfidence["expiry_date"] = expiryDateConfidence
        }
        if record.typeId == "household", fieldsOut["issue_date"] != nil,
           issueDateConfidence > 0 {
            confidenceOut["issue_date"] = issueDateConfidence
            fieldConfidence["issue_date"] = issueDateConfidence
        }

        record.fields = fieldsOut
        record.fieldConfidence = confidenceOut
    }

    private func isoDateString(_ date: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    private func monthYearString(_ date: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month], from: date)
        return String(format: "%02d/%02d", c.month ?? 0, (c.year ?? 0) % 100)
    }

    /// 期限字段存储序列化（同编辑页 formatPeriodText）；长期无到期日。
    private func formatPeriodText(_ start: Date?, _ end: Date?,
                                  longTerm: Bool) -> String {
        func text(_ date: Date) -> String {
            let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
            return String(format: "%04d年%02d月%02d日",
                          c.year ?? 0, c.month ?? 0, c.day ?? 0)
        }
        switch (start, end) {
        case let (s?, e?): return "\(text(s)) — \(text(e))"
        case let (s?, nil): return longTerm ? "\(text(s)) — 长期" : "\(text(s)) —"
        case let (nil, e?): return text(e)
        case (nil, nil): return longTerm ? "长期" : ""
        }
    }
}

/// 分享载荷（文件内私有）：全部照片 subject = 类型名，原 PDF =「原 PDF」。
private struct DetailSharePayload: Identifiable {
    let id = UUID()
    let urls: [URL]
    let subject: String
}

/// fullScreenCover(item:) 用的下标包装（文件内私有）。
private struct DetailViewerIndex: Identifiable {
    let value: Int
    var id: Int { value }
}

/// 系统分享菜单（文件内私有）。subject 经 KVC 写入
/// UIActivityViewController（邮件等渠道的主题行，spec §11）。
private struct DetailActivitySheet: UIViewControllerRepresentable {
    let items: [Any]
    let subject: String

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(
            activityItems: items, applicationActivities: nil)
        controller.setValue(subject, forKey: "subject")
        return controller
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController,
                                context: Context) {}
}
