import SwiftUI
import UIKit

// MARK: - 详情页

struct DocumentDetailView: View {
    let documentId: String
    @ObservedObject var store: Store

    @Environment(\.dismiss) private var dismiss
    @State private var showNumber = false
    @State private var showSecurityCode = false
    @State private var showEdit = false
    @State private var showDeleteConfirm = false
    @State private var showOCRText = false
    @State private var viewerIndex: Int?
    @State private var toast: String?

    private var doc: DocumentRecord? {
        store.documents.first { $0.id == documentId }
    }

    private func typeName(_ doc: DocumentRecord) -> String {
        store.types.first { $0.id == doc.typeId }?.name ?? "其他"
    }

    private func memberName(_ doc: DocumentRecord) -> String {
        if let memberId = doc.memberId,
           let member = store.members.first(where: { $0.id == memberId }) {
            return member.name
        }
        return store.members.first { $0.isPrimary }?.name ?? store.members.first?.name ?? "我"
    }

    var body: some View {
        Group {
            if let doc {
                content(doc)
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "doc.questionmark").font(.largeTitle)
                    Text("证件不存在").foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle(doc.map { typeName($0) } ?? "证件详情")
        .navigationBarTitleDisplayMode(.inline)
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

    @ViewBuilder
    private func content(_ doc: DocumentRecord) -> some View {
        List {
            Section {
                fieldRows(doc)
            }
            Section {
                HStack(spacing: 12) {
                    Button {
                        copy(copyAllText(doc))
                    } label: {
                        Label("复制全部", systemImage: "doc.on.doc").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    Button {
                        copy(copyKeyInfoText(for: doc))
                    } label: {
                        Label("复制信息", systemImage: "doc.on.clipboard").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }
                .listRowSeparator(.hidden)
            }
            photosSection(doc)
            if let pdfPath = doc.sourcePdfPath, !pdfPath.isEmpty {
                Section("原 PDF") {
                    let url = store.pdfURL(pdfPath)
                    if FileManager.default.fileExists(atPath: url.path) {
                        ShareLink(item: url) {
                            Label("原 PDF 文件", systemImage: "doc.richtext")
                        }
                    } else {
                        Text("原 PDF 文件已不在本机").foregroundStyle(.secondary)
                    }
                }
            }
            Section("归属") {
                infoRow("证件类型", typeName(doc))
                infoRow("所属成员", memberName(doc))
                infoRow("添加日期", formatDateCN(doc.createdAt))
                infoRow("更新日期", formatDateCN(doc.updatedAt))
            }
            Section {
                Button {
                    showEdit = true
                } label: {
                    Label("编辑", systemImage: "pencil")
                }
                if let ocr = doc.ocrText, !ocr.isEmpty {
                    Button {
                        showOCRText = true
                    } label: {
                        Label("识别原文", systemImage: "text.viewfinder")
                    }
                }
                Button {
                    store.setHidden(id: doc.id, hidden: !doc.hidden)
                    showToast(doc.hidden ? "已恢复到首页" : "已隐藏，可在设置－已隐藏中恢复")
                } label: {
                    Label(doc.hidden ? "取消隐藏" : "隐藏",
                          systemImage: doc.hidden ? "eye" : "eye.slash")
                }
                Button(role: .destructive) {
                    showDeleteConfirm = true
                } label: {
                    Label("删除", systemImage: "trash")
                }
            }
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    showEdit = true
                } label: {
                    Image(systemName: "pencil")
                }
            }
        }
        .sheet(isPresented: $showEdit) {
            DocumentEditView(document: doc, store: store)
        }
        .sheet(isPresented: $showOCRText) {
            NavigationStack {
                ScrollView {
                    Text(doc.ocrText ?? "")
                        .font(.body)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
                }
                .navigationTitle("识别原文")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("关闭") { showOCRText = false }
                    }
                    ToolbarItem(placement: .primaryAction) {
                        Button("复制") {
                            UIPasteboard.general.string = doc.ocrText ?? ""
                            showToast("已复制识别原文")
                        }
                    }
                }
            }
        }
        .fullScreenCover(item: Binding(
            get: { viewerIndex.map { DetailViewerIndex(value: $0) } },
            set: { viewerIndex = $0?.value }
        )) { item in
            PhotoViewer(photos: store.photos(for: doc.id), index: item.value, store: store) {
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
    }

    // MARK: 字段陈列

    @ViewBuilder
    private func fieldRows(_ doc: DocumentRecord) -> some View {
        let defs = Schemas.fields(for: doc.typeId)
        let primaryKey = Schemas.primaryNameKey(for: doc.typeId)
        let covered = Schemas.coreCoveredKeys(for: doc.typeId)

        // 1. 主姓名
        if let primaryKey,
           let def = defs.first(where: { $0.key == primaryKey }),
           let value = doc.fields[primaryKey], !value.isEmpty {
            plainRow(doc: doc, def: def, value: value)
        }

        // 2. 证件号码（打码 + 眼睛）
        numberRow(doc)

        // 3. 期限
        periodRow(doc)

        // 4. 其余结构化字段（去重核心覆盖键与主姓名）
        ForEach(defs.filter { $0.key != primaryKey && !covered.contains($0.key) }, id: \.key) { def in
            if let value = doc.fields[def.key], !value.isEmpty,
               !(def.key == "number" && value == doc.number) {
                if def.key == "security_code" {
                    securityCodeRow(doc: doc, def: def, value: value)
                } else {
                    plainRow(doc: doc, def: def, value: value)
                }
            }
        }

        // schema 外遗留字段以 key 为标签追加
        let knownKeys = Set(defs.map { $0.key })
        ForEach(doc.fields.keys.filter { !knownKeys.contains($0) }.sorted(), id: \.self) { key in
            if let value = doc.fields[key], !value.isEmpty {
                plainRow(doc: doc, def: FieldDef(key: key, label: key), value: value)
            }
        }

        // 5. 备注
        if !doc.notes.isEmpty {
            HStack(alignment: .top, spacing: 12) {
                Text("备注").foregroundStyle(.secondary).frame(width: 84, alignment: .leading)
                Text(doc.notes).frame(maxWidth: .infinity, alignment: .leading)
                copyButton(doc.notes)
            }
        }
    }

    private func displayValue(_ def: FieldDef, _ value: String) -> String {
        displayFieldValue(kind: def.kind, value: value)
    }

    @ViewBuilder
    private func plainRow(doc: DocumentRecord, def: FieldDef, value: String) -> some View {
        let issue = Validators.issue(typeId: doc.typeId, key: def.key, value: value)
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
            copyButton(displayValue(def, value))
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
                Text(doc.number.isEmpty ? "未填写" : (showNumber ? doc.number : maskNumber(doc.number)))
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
                copyButton(doc.number)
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
            copyButton(value)
        }
    }

    @ViewBuilder
    private func periodRow(_ doc: DocumentRecord) -> some View {
        let label = doc.typeId == "insurance" ? "保险期" : "有效期限"
        let text = periodRangeText(doc)
        let soon = isExpiringSoon(doc)
        HStack(alignment: .top, spacing: 12) {
            Text(label).foregroundStyle(.secondary).frame(width: 84, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(text).foregroundStyle(soon ? Color.red : Color.primary)
                if soon, doc.expiryDate != nil {
                    Text(expiryText(for: doc)).font(.caption).foregroundStyle(.red)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if doc.issueDate != nil || doc.expiryDate != nil {
                copyButton(text)
            }
        }
    }

    private func periodRangeText(_ doc: DocumentRecord) -> String {
        formatPeriodRange(start: doc.issueDate, end: doc.expiryDate)
    }

    private func isExpiringSoon(_ doc: DocumentRecord) -> Bool {
        guard let expiry = doc.expiryDate else { return false }
        let calendar = Calendar.current
        let days = calendar.dateComponents(
            [.day],
            from: calendar.startOfDay(for: Date()),
            to: calendar.startOfDay(for: expiry)
        ).day ?? Int.max
        return days <= 30
    }

    private func infoRow(_ label: String, _ value: String) -> some View {
        HStack(spacing: 12) {
            Text(label).foregroundStyle(.secondary).frame(width: 84, alignment: .leading)
            Text(value).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func copyButton(_ text: String) -> some View {
        Button {
            copy(text)
        } label: {
            Image(systemName: "doc.on.doc")
        }
        .buttonStyle(.borderless)
    }

    // MARK: 照片网格

    @ViewBuilder
    private func photosSection(_ doc: DocumentRecord) -> some View {
        let photos = store.photos(for: doc.id)
        Section {
            if photos.isEmpty {
                Text("还没有照片。建议拍摄证件正反面，照片只保存在本机。")
                    .foregroundStyle(.secondary)
            } else {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    ForEach(Array(photos.enumerated()), id: \.element.id) { offset, photo in
                        Button {
                            viewerIndex = offset
                        } label: {
                            ZStack(alignment: .bottom) {
                                if let image = UIImage(contentsOfFile: store.photoURL(photo.path).path) {
                                    Image(uiImage: image)
                                        .resizable()
                                        .scaledToFill()
                                        .frame(height: 84)
                                        .clipped()
                                } else {
                                    Rectangle()
                                        .fill(Color.secondary.opacity(0.15))
                                        .frame(height: 84)
                                        .overlay(Image(systemName: "photo").foregroundStyle(.secondary))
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
                .listRowSeparator(.hidden)
            }
        } header: {
            HStack {
                Text("证件上传")
                Spacer()
                Text("已添加 \(photos.count) 张").foregroundStyle(.secondary)
            }
        }
    }

    // MARK: 复制全部（规格 6.2）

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
        if doc.issueDate != nil || doc.expiryDate != nil {
            let label = doc.typeId == "insurance" ? "保险期" : "有效期限"
            lines.append("\(label)：\(periodRangeText(doc))")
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

/// fullScreenCover(item:) 用的下标包装（文件内私有）。
private struct DetailViewerIndex: Identifiable {
    let value: Int
    var id: Int { value }
}
