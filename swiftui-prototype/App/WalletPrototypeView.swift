import SwiftUI
import UIKit

/// 首页卡堆。手势修复要点（真机反馈：只能点一张、展开没法返回）：
/// - 点按、横滑、长按排序全部用 simultaneousGesture 并行识别，
///   不再让长按 sequenced 手势以 .gesture 优先级吞掉点按。
/// - 展开态禁用长按排序（GestureMask.none），点已展开卡可靠收起。
/// - 拖动/长按进行中持续抑制紧随的 tap，避免误触展开/收起。
/// - 展开态顶部栏显示明确「返回」按钮。
struct WalletPrototypeView: View {
    @ObservedObject var store: Store
    @ObservedObject var lock: LockManager

    @State private var expandedID: String?
    @State private var openSwipeID: String?
    @State private var swipeOffsets: [String: CGFloat] = [:]
    @State private var expandedDragOffset: CGSize = .zero
    @State private var draggingID: String?
    @State private var dragStartIndex: Int = 0
    @State private var reorderTranslation: CGFloat = 0
    @State private var suppressTapUntil: Date = .distantPast
    @State private var removedDoc: DocumentRecord?
    @State private var showSettings = false
    @State private var showAdd = false
    @State private var editingDoc: DocumentRecord?
    @State private var detailDocID: String?
    @State private var memberFilterID: String?
    @State private var searchText: String = ""
    @State private var showSearch = false
    @State private var toast: String?
    @State private var showNumber = false

    private let actionWidth: CGFloat = 148
    private let stackTop: CGFloat = 84
    private let bottomReserved: CGFloat = 88

    private var spring: Animation {
        .spring(response: 0.42, dampingFraction: 0.86)
    }

    private var visibleDocs: [DocumentRecord] {
        var docs = store.documents.filter { !$0.hidden && $0.deletedAt == nil }
        if let memberFilterID {
            let primaryID = store.members.first(where: { $0.isPrimary })?.id
            docs = docs.filter { ($0.memberId ?? primaryID) == memberFilterID }
        }
        let q = searchText.trimmingCharacters(in: .whitespaces)
        if !q.isEmpty {
            docs = docs.filter { $0.label.contains(q) || $0.number.contains(q) }
        }
        return docs
    }

    private var expandedDoc: DocumentRecord? {
        guard let expandedID else { return nil }
        return visibleDocs.first { $0.id == expandedID }
    }

    private var expiringDocs: [DocumentRecord] {
        store.documents.filter { !$0.hidden && $0.deletedAt == nil && $0.isExpiringSoon }
    }

    var body: some View {
        GeometryReader { geo in
            let peek = peekHeight(for: geo.size.height)
            ZStack {
                background

                if visibleDocs.isEmpty {
                    emptyState
                } else {
                    ForEach(Array(visibleDocs.enumerated()), id: \.element.id) { index, doc in
                        cardLayer(doc: doc, index: index, peek: peek, size: geo.size)
                    }
                    if let expanded = expandedDoc {
                        infoPanel(doc: expanded, size: geo.size)
                            .zIndex(90)
                    }
                }

                VStack(spacing: 8) {
                    topBar
                    if showSearch {
                        searchBar
                    } else if expandedID == nil, !expiringDocs.isEmpty {
                        expiryBanner
                    }
                    Spacer()
                }
                .zIndex(200)

                bottomBar
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .zIndex(200)

                if let removedDoc {
                    undoToast(removedDoc)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                        .padding(.bottom, 84)
                        .zIndex(210)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                if let toast {
                    Text(toast)
                        .font(.system(size: 14, weight: .medium))
                        .padding(.horizontal, 18)
                        .frame(height: 44)
                        .glassCapsule()
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                        .padding(.bottom, 140)
                        .zIndex(220)
                        .transition(.opacity)
                }
            }
            .animation(spring, value: expandedID)
            .animation(spring, value: visibleDocs.map(\.id))
        }
        .preferredColorScheme(.light)
        .sheet(isPresented: $showSettings) {
            SettingsView(store: store, lock: lock)
        }
        .sheet(isPresented: $showAdd) {
            DocumentEditView(document: nil, store: store)
        }
        .sheet(item: $editingDoc) { doc in
            DocumentEditView(document: doc, store: store)
        }
        .sheet(item: Binding(
            get: { detailDocID.map { IdentifiedID(id: $0) } },
            set: { detailDocID = $0?.id }
        )) { item in
            NavigationStack {
                DocumentDetailView(documentId: item.id, store: store)
            }
        }
        .task(id: removedDoc?.id) {
            guard removedDoc != nil else { return }
            try? await Task.sleep(nanoseconds: 4_500_000_000)
            withAnimation(spring) { removedDoc = nil }
        }
        .task(id: toast) {
            guard toast != nil else { return }
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            withAnimation { toast = nil }
        }
        .onChange(of: store.documents) { _ in
            if let expandedID, !visibleDocs.contains(where: { $0.id == expandedID }) {
                self.expandedID = nil
                expandedDragOffset = .zero
            }
        }
    }

    // MARK: - Layout

    private func peekHeight(for height: CGFloat) -> CGFloat {
        let count = visibleDocs.count
        guard count > 1 else { return CardMetrics.peekHeight }
        let available = height - stackTop - bottomReserved - CardMetrics.height
        let fitted = available / CGFloat(count - 1)
        return min(CardMetrics.peekHeight, max(34, fitted))
    }

    private func cardY(doc: DocumentRecord, index: Int, peek: CGFloat, size: CGSize) -> CGFloat {
        if let expandedID {
            if doc.id == expandedID { return stackTop }
            let others = visibleDocs.filter { $0.id != expandedID }
            guard let otherIndex = others.firstIndex(where: { $0.id == doc.id }),
                  otherIndex < 3 else {
                return size.height + CardMetrics.height
            }
            let bottomStackTop = size.height - bottomReserved
                - CardMetrics.expandedEdgeHeight * 3
            return bottomStackTop + CGFloat(otherIndex) * CardMetrics.expandedEdgeHeight
        }
        return stackTop + CGFloat(index) * peek
    }

    private func cardOpacity(doc: DocumentRecord) -> Double {
        guard let expandedID, doc.id != expandedID else { return 1 }
        let others = visibleDocs.filter { $0.id != expandedID }
        guard let otherIndex = others.firstIndex(where: { $0.id == doc.id }) else { return 0 }
        return otherIndex < 3 ? 1 : 0
    }

    private func cardZIndex(doc: DocumentRecord, index: Int) -> Double {
        if draggingID == doc.id { return 150 }
        if expandedID == doc.id { return 100 }
        if let expandedID {
            let others = visibleDocs.filter { $0.id != expandedID }
            if let otherIndex = others.firstIndex(where: { $0.id == doc.id }) {
                return 10 + Double(otherIndex)
            }
            return 0
        }
        return Double(index)
    }

    private func cardOffset(doc: DocumentRecord, index: Int, peek: CGFloat) -> CGSize {
        if expandedID == doc.id { return expandedDragOffset }
        if draggingID == doc.id {
            let slotShift = CGFloat(index - dragStartIndex) * peek
            return CGSize(width: 0, height: reorderTranslation - slotShift)
        }
        return CGSize(width: swipeOffsets[doc.id] ?? 0, height: 0)
    }

    // MARK: - Card layer + gestures

    private func cardLayer(doc: DocumentRecord, index: Int, peek: CGFloat, size: CGSize) -> some View {
        let y = cardY(doc: doc, index: index, peek: peek, size: size)
        let reorderEnabled = expandedID == nil && openSwipeID == nil && searchText.isEmpty
        return ZStack(alignment: .trailing) {
            swipeActions(doc: doc)
                .opacity(expandedID == nil ? 1 : 0)
                .allowsHitTesting(openSwipeID == doc.id && expandedID == nil)

            DocumentCardView(
                document: doc,
                typeName: Schemas.typeName(doc.typeId, types: store.types),
                memberName: store.members.first(where: { $0.id == doc.memberId })?.name,
                isDragging: draggingID == doc.id
            )
            .contentShape(RoundedRectangle(cornerRadius: CardMetrics.cornerRadius, style: .continuous))
            .simultaneousGesture(
                TapGesture().onEnded { handleTap(doc: doc) }
            )
            .simultaneousGesture(dragGesture(doc: doc))
            .simultaneousGesture(
                reorderGesture(doc: doc, index: index, peek: peek),
                including: reorderEnabled ? .all : .none
            )
            .offset(cardOffset(doc: doc, index: index, peek: peek))
        }
        .frame(width: size.width - CardMetrics.horizontalInset * 2, height: CardMetrics.height)
        .position(x: size.width / 2, y: y + CardMetrics.height / 2)
        .opacity(cardOpacity(doc: doc))
        .zIndex(cardZIndex(doc: doc, index: index))
        .allowsHitTesting(cardOpacity(doc: doc) > 0)
    }

    private func swipeActions(doc: DocumentRecord) -> some View {
        HStack(spacing: 0) {
            Button {
                store.setHidden(id: doc.id, hidden: true)
                closeSwipe()
                showToast("已隐藏，可在设置-已隐藏中恢复")
            } label: {
                VStack(spacing: 6) {
                    Image(systemName: "eye.slash")
                    Text("隐藏").font(.system(size: 13, weight: .medium))
                }
                .foregroundStyle(.white)
                .frame(width: actionWidth / 2, height: CardMetrics.height)
                .background(Color(hex: 0x6B7280))
            }
            Button {
                store.softDelete(id: doc.id)
                closeSwipe()
                withAnimation(spring) { removedDoc = doc }
                ReminderService.cancel(documentId: doc.id)
            } label: {
                VStack(spacing: 6) {
                    Image(systemName: "trash")
                    Text("删除").font(.system(size: 13, weight: .medium))
                }
                .foregroundStyle(.white)
                .frame(width: actionWidth / 2, height: CardMetrics.height)
                .background(Color(hex: 0xDC2626))
            }
        }
        .frame(width: actionWidth, height: CardMetrics.height)
        .clipShape(RoundedRectangle(cornerRadius: CardMetrics.cornerRadius, style: .continuous))
    }

    private func handleTap(doc: DocumentRecord) {
        guard Date() >= suppressTapUntil, draggingID == nil else { return }
        if openSwipeID != nil {
            closeSwipe()
            return
        }
        if expandedID == doc.id {
            collapse()
        } else {
            expand(doc: doc)
        }
    }

    private func dragGesture(doc: DocumentRecord) -> some Gesture {
        DragGesture(minimumDistance: 10)
            .onChanged { value in
                guard draggingID == nil else { return }
                suppressTapUntil = Date().addingTimeInterval(0.4)
                if expandedID == doc.id {
                    let x = min(130, max(0, value.translation.width) * 0.72)
                    let y = max(-95, min(0, value.translation.height) * 0.55)
                    expandedDragOffset = CGSize(width: x, height: y)
                } else if expandedID == nil {
                    let tx = value.translation.width
                    let ty = value.translation.height
                    guard abs(tx) > abs(ty) * 0.8 || openSwipeID == doc.id else { return }
                    if openSwipeID != nil, openSwipeID != doc.id {
                        closeSwipe(animated: false)
                    }
                    let base: CGFloat = openSwipeID == doc.id ? -actionWidth : 0
                    swipeOffsets[doc.id] = min(0, max(-actionWidth, base + tx))
                }
            }
            .onEnded { value in
                guard draggingID == nil else { return }
                suppressTapUntil = Date().addingTimeInterval(0.3)
                if expandedID == doc.id {
                    let shouldCollapse =
                        value.translation.height < -55
                        || value.predictedEndTranslation.height < -95
                        || value.translation.width > 72
                        || value.predictedEndTranslation.width > 125
                    if shouldCollapse {
                        collapse()
                    } else {
                        withAnimation(spring) { expandedDragOffset = .zero }
                    }
                } else if expandedID == nil {
                    let current = swipeOffsets[doc.id] ?? 0
                    let predicted = current
                        + (value.predictedEndTranslation.width - value.translation.width)
                    withAnimation(spring) {
                        if current < -70 || predicted < -115 {
                            openSwipeID = doc.id
                            swipeOffsets[doc.id] = -actionWidth
                        } else {
                            if openSwipeID == doc.id { openSwipeID = nil }
                            swipeOffsets[doc.id] = 0
                        }
                    }
                }
            }
    }

    private func reorderGesture(doc: DocumentRecord, index: Int, peek: CGFloat) -> some Gesture {
        LongPressGesture(minimumDuration: 0.35, maximumDistance: 12)
            .sequenced(before: DragGesture(minimumDistance: 0))
            .onChanged { value in
                switch value {
                case .first(true):
                    suppressTapUntil = Date().addingTimeInterval(10)
                    guard expandedID == nil, openSwipeID == nil, draggingID == nil else { return }
                    draggingID = doc.id
                    dragStartIndex = index
                    reorderTranslation = 0
                    haptic(.medium)
                case .second(true, let drag):
                    guard draggingID == doc.id, let drag else { return }
                    suppressTapUntil = Date().addingTimeInterval(10)
                    let minTranslation = -CGFloat(dragStartIndex) * peek
                    let maxTranslation = CGFloat(visibleDocs.count - 1 - dragStartIndex) * peek
                    reorderTranslation = min(maxTranslation, max(minTranslation, drag.translation.height))
                    updateReorder(doc: doc, peek: peek)
                default:
                    break
                }
            }
            .onEnded { _ in
                let wasDragging = draggingID == doc.id
                if wasDragging {
                    withAnimation(spring) {
                        draggingID = nil
                        reorderTranslation = 0
                    }
                    store.reorder(ids: visibleDocs.map(\.id))
                    haptic(.light)
                }
                suppressTapUntil = Date().addingTimeInterval(0.3)
            }
    }

    private func updateReorder(doc: DocumentRecord, peek: CGFloat) {
        // 排序只调整内存顺序预览，松手时 reorder(ids:) 落库；
        // 这里直接改 store.documents 的相对顺序以便卡片让位。
        let visible = visibleDocs
        guard let currentVisible = visible.firstIndex(where: { $0.id == doc.id }) else { return }
        let rawTarget = CGFloat(dragStartIndex) + reorderTranslation / peek
        let targetVisible = min(visible.count - 1, max(0, Int(rawTarget.rounded())))
        guard targetVisible != currentVisible else { return }
        var docs = store.documents
        guard let from = docs.firstIndex(where: { $0.id == doc.id }) else { return }
        let moved = docs.remove(at: from)
        let anchorID = visible[targetVisible].id
        if targetVisible > currentVisible {
            if let anchor = docs.firstIndex(where: { $0.id == anchorID }) {
                docs.insert(moved, at: anchor + 1)
            } else {
                docs.append(moved)
            }
        } else {
            if let anchor = docs.firstIndex(where: { $0.id == anchorID }) {
                docs.insert(moved, at: anchor)
            } else {
                docs.insert(moved, at: 0)
            }
        }
        withAnimation(spring) { store.documents = docs }
        haptic(.light)
    }

    // MARK: - State transitions

    private func expand(doc: DocumentRecord) {
        withAnimation(spring) {
            expandedID = doc.id
            openSwipeID = nil
            swipeOffsets = [:]
            expandedDragOffset = .zero
            draggingID = nil
            reorderTranslation = 0
            showNumber = false
        }
        haptic(.light)
    }

    private func collapse() {
        withAnimation(spring) {
            expandedID = nil
            expandedDragOffset = .zero
            openSwipeID = nil
            swipeOffsets = [:]
            draggingID = nil
            reorderTranslation = 0
        }
        haptic(.light)
    }

    private func closeSwipe(animated: Bool = true) {
        if animated {
            withAnimation(spring) {
                openSwipeID = nil
                swipeOffsets = [:]
            }
        } else {
            openSwipeID = nil
            swipeOffsets = [:]
        }
    }

    private func showToast(_ text: String) {
        withAnimation { toast = text }
    }

    // MARK: - Chrome

    private var background: some View {
        LinearGradient(
            colors: [Color(hex: 0xF7F9FC), Color(hex: 0xE9EEF5)],
            startPoint: .top,
            endPoint: .bottom
        )
        .ignoresSafeArea()
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            if expandedID != nil {
                Button {
                    collapse()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 14, weight: .semibold))
                        Text("返回")
                            .font(.system(size: 15, weight: .semibold))
                    }
                    .padding(.horizontal, 16)
                    .frame(height: 56)
                    .glassCapsule()
                }
                .foregroundStyle(.primary)
            } else {
                Text("证件夹夹")
                    .font(.system(size: 16, weight: .semibold))
                    .padding(.horizontal, 16)
                    .frame(height: 56)
                    .glassCapsule()
            }

            Spacer(minLength: 8)

            Menu {
                Button("全部") { memberFilterID = nil; collapse() }
                ForEach(store.members) { member in
                    Button(member.name) { memberFilterID = member.id; collapse() }
                }
            } label: {
                Text(memberFilterID.flatMap { id in store.members.first(where: { $0.id == id })?.name } ?? "全部")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 16)
                    .frame(height: 56)
                    .glassCapsule()
            }

            Button("设置") { showSettings = true }
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.primary)
                .padding(.horizontal, 16)
                .frame(height: 56)
                .glassCapsule()
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("搜索名称或号码", text: $searchText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
            }
            Button("取消") {
                searchText = ""
                showSearch = false
            }
            .font(.system(size: 15))
        }
        .padding(.horizontal, 16)
        .frame(height: 48)
        .glassCapsule()
        .padding(.horizontal, 16)
    }

    private var expiryBanner: some View {
        let first = expiringDocs.sorted { ($0.daysUntilExpiry ?? 999) < ($1.daysUntilExpiry ?? 999) }.first
        return Group {
            if let first {
                Button {
                    expand(doc: first)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.circle.fill")
                            .foregroundStyle(.orange)
                        Text(expiryBannerText(first))
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 40)
                    .glassCapsule()
                }
                .padding(.horizontal, 16)
            }
        }
    }

    private func expiryBannerText(_ doc: DocumentRecord) -> String {
        let days = doc.daysUntilExpiry ?? 0
        if days < 0 { return "\(doc.label)已过期 \(-days) 天，请及时办理" }
        if days == 0 { return "\(doc.label)今天到期，请及时办理" }
        return "\(doc.label)还有 \(days) 天到期，请及时办理"
    }

    private var bottomBar: some View {
        HStack {
            Button {
                withAnimation(spring) { showSearch.toggle() }
                if !showSearch { searchText = "" }
            } label: {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 20, weight: .medium))
                    .frame(width: 56, height: 56)
                    .glassCapsule()
            }
            .foregroundStyle(.primary)
            .accessibilityLabel("搜索")

            Spacer()

            Button {
                showAdd = true
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 22, weight: .medium))
                    .frame(width: 56, height: 56)
                    .glassCapsule()
            }
            .foregroundStyle(.primary)
            .accessibilityLabel("添加证件")
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 16)
    }

    // MARK: - Expanded panel

    private func infoPanel(doc: DocumentRecord, size: CGSize) -> some View {
        let panelTop = stackTop + CardMetrics.height + 12
        let bottomStackTop = size.height - bottomReserved
            - CardMetrics.expandedEdgeHeight * 3
        let panelHeight = max(160, bottomStackTop - 12 - panelTop)
        let parallax = CGSize(
            width: expandedDragOffset.width * 0.35,
            height: expandedDragOffset.height * 0.25
        )
        return VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(panelRows(doc: doc), id: \.label) { row in
                        HStack(alignment: .firstTextBaseline, spacing: 16) {
                            Text(row.label)
                                .font(.system(size: 14))
                                .foregroundStyle(.secondary)
                                .frame(width: 96, alignment: .leading)
                            Text(row.value)
                                .font(.system(size: 15))
                                .foregroundStyle(row.isIssue ? Color.orange : Color.primary)
                            Spacer(minLength: 0)
                            if row.isNumber {
                                Button {
                                    showNumber.toggle()
                                } label: {
                                    Image(systemName: showNumber ? "eye.slash" : "eye")
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .padding(.vertical, 10)
                        if let issue = row.issue {
                            Text(issue)
                                .font(.system(size: 12))
                                .foregroundStyle(.orange)
                                .padding(.leading, 112)
                                .padding(.bottom, 6)
                        }
                        Divider()
                    }
                    if panelRows(doc: doc).isEmpty {
                        Text("还没有填写信息，点「修改」补充。")
                            .font(.system(size: 14))
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 16)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 8)
            }

            HStack(spacing: 10) {
                Button("复制信息") {
                    UIPasteboard.general.string = copyKeyInfoText(for: doc)
                    showToast("已复制重要信息")
                }
                .font(.system(size: 15, weight: .semibold))
                .frame(maxWidth: .infinity)
                .frame(height: 50)
                .background(Color(hex: 0xEEF1F6))
                .foregroundStyle(.primary)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

                Button("详情") { detailDocID = doc.id }
                    .font(.system(size: 15, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
                    .background(Color(hex: 0xEEF1F6))
                    .foregroundStyle(.primary)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

                Button("修改") { editingDoc = doc }
                    .font(.system(size: 15, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
                    .background(Color(hex: 0x141419))
                    .foregroundStyle(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .padding(14)
        }
        .frame(width: size.width - 32, height: panelHeight)
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(Color.white.opacity(0.55), lineWidth: 1)
        }
        .position(x: size.width / 2, y: panelTop + panelHeight / 2)
        .offset(parallax)
        .opacity(1 - min(0.35, abs(expandedDragOffset.width) / 320))
        .transition(.opacity.combined(with: .move(edge: .bottom)))
    }

    private struct PanelRow {
        let label: String
        let value: String
        var isNumber: Bool = false
        var issue: String? = nil
        var isIssue: Bool { issue != nil }
    }

    private func panelRows(doc: DocumentRecord) -> [PanelRow] {
        var rows: [PanelRow] = []
        let schema = Schemas.fields(for: doc.typeId)
        let covered = Schemas.coreCoveredKeys(for: doc.typeId)
        if let nameKey = Schemas.primaryNameKey(for: doc.typeId),
           let name = doc.fields[nameKey], !name.isEmpty,
           let def = schema.first(where: { $0.key == nameKey }) {
            rows.append(PanelRow(label: def.label, value: name,
                                 issue: Validators.issue(typeId: doc.typeId, key: nameKey, value: name)))
        }
        if !doc.number.isEmpty {
            let numberKey = Schemas.numberKey(for: doc.typeId) ?? "number"
            rows.append(PanelRow(
                label: "证件号码",
                value: showNumber ? doc.number : maskNumber(doc.number),
                isNumber: true,
                issue: Validators.issue(typeId: doc.typeId, key: numberKey, value: doc.number)
            ))
        }
        if let periodKey = Schemas.periodKey(for: doc.typeId),
           let period = doc.fields[periodKey], !period.isEmpty,
           let def = schema.first(where: { $0.key == periodKey }) {
            rows.append(PanelRow(label: def.label, value: formatDateText(period),
                                 issue: Validators.issue(typeId: doc.typeId, key: periodKey, value: period)))
        } else if doc.expiryDate != nil {
            rows.append(PanelRow(label: "有效期至", value: expiryText(for: doc)))
        }
        for def in schema {
            if covered.contains(def.key) { continue }
            if def.key == Schemas.primaryNameKey(for: doc.typeId) { continue }
            guard let value = doc.fields[def.key], !value.isEmpty else { continue }
            let shown = def.key == "security_code" && !showNumber
                ? maskNumber(value)
                : displayFieldValue(kind: def.kind, value: value)
            rows.append(PanelRow(label: def.label, value: shown,
                                 isNumber: def.key == "security_code",
                                 issue: Validators.issue(typeId: doc.typeId, key: def.key, value: value)))
        }
        if !doc.notes.isEmpty {
            rows.append(PanelRow(label: "备注", value: doc.notes))
        }
        return rows
    }

    private var emptyState: some View {
        VStack(spacing: 16) {
            Image(systemName: "tray")
                .font(.system(size: 40))
                .foregroundStyle(.secondary)
            Text(searchText.isEmpty ? "还没有证件" : "没有找到匹配的证件")
                .font(.system(size: 17, weight: .semibold))
            Text("点右下角 + 添加，或在设置里导入旧版备份。")
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
            Button("添加证件") { showAdd = true }
                .font(.system(size: 16, weight: .semibold))
                .padding(.horizontal, 22)
                .frame(height: 50)
                .glassCapsule()
                .foregroundStyle(.primary)
        }
        .padding(.horizontal, 32)
    }

    private func undoToast(_ doc: DocumentRecord) -> some View {
        HStack(spacing: 14) {
            Text("已删除「\(doc.label)」")
                .font(.system(size: 14))
                .lineLimit(1)
            Button("撤销") {
                store.restore(id: doc.id)
                ReminderService.rescheduleAll(store: store)
                withAnimation(spring) { removedDoc = nil }
            }
            .font(.system(size: 14, weight: .semibold))
        }
        .foregroundStyle(.primary)
        .padding(.horizontal, 18)
        .frame(height: 52)
        .glassCapsule()
        .padding(.horizontal, 16)
    }

    private func haptic(_ style: UIImpactFeedbackGenerator.FeedbackStyle) {
        UIImpactFeedbackGenerator(style: style).impactOccurred()
    }
}

struct IdentifiedID: Identifiable {
    let id: String
}
