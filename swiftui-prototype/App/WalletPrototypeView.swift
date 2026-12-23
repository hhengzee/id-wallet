import SwiftUI
import UIKit

/// 首页卡堆。卡片手势层为 UIKit UIGestureRecognizer（CardTouchLayer，见文件末尾）：
/// tap/pan/longPress 三识别器由 delegate 协调、互斥不串扰。build103 真机录屏
/// 根因：SwiftUI Button(.plain)+simultaneous DragGesture+LongPress sequenced 互相
/// 取消——慢速左滑时长按先成功进入排序并抑制点按 10 秒、挡住左滑拖动，卡不
/// 跟手；Button 按下变透明又让卡后操作按钮透出。故整层换 UIKit，不再堆手势。
/// 手势状态机（真机反馈 build101：上下左右全滑不动、卡片点不了）：
/// - 遮挡：顶栏/底栏/删除提示/toast 全部用 overlay(alignment:) 只占自身高度，
///   不再有 VStack+Spacer / frame(maxHeight:.infinity) 全屏层盖住卡片；
///   toast allowsHitTesting(false)，背景平时不吃触摸（仅搜索未输入时
///   接空白点按退出搜索），卡片区域触摸直达。
/// - 点按：Button(.plain) 包卡片。抑制点按只在真拖动（方向锁定后）或
///   真进入长按排序时设置；快速点按时失败的长按 onEnded、未达阈值的
///   拖动 onEnded 一律不抑制，绝不吞点按。另以 lockedDragID/draggingID
///   状态守卫兜底「拖动后静止再松手」时 Button 先于拖动 onEnded 触发。
/// - 方向锁定：卡堆态拖动首次越过阈值即锁定横/纵。横=左滑露隐藏/删除，
///   纵=卡堆滚动（stackScrollOffset，橡皮筋+松手惯性回弹到 clamp 区间），
///   锁定后不串扰；滚动/左滑中长按排序不进入（lockedDragID 守卫），
///   长按排序中普通拖动不识别（draggingID 守卫）。
/// - 展开态：禁用滚动/左滑/排序，拖动只做上滑/右滑收起；点展开卡收起，
///   顶栏「返回」按钮收起；点底部露边卡切换展开。
/// - 筛选叠加：成员（左胶囊，默认「证件夹夹」=全部）× 类型（右胶囊，
///   0 张类型不进菜单）× 只看即将到期（点到期横幅切换）× 搜索，互不清除。
/// - 搜索退出：未输入时点卡片/空白或右滑卡片退出搜索且不展开；有词时
///   点卡照常展开、不退出。右滑退出只在卡堆态且操作未打开时生效，
///   展开态右滑仍是收起（不改已修好的手势）。
/// - 排序写全量顺序：预览在 store.documents 全量数组里换位，松手把全部
///   id 写回 sort_order，筛选子集排序不冲全局（见 handleLongPressEnded）。
struct WalletPrototypeView: View {
    @ObservedObject var store: Store
    @ObservedObject var lock: LockManager
    @ObservedObject private var themeStore = CardThemeStore.shared

    @State private var expandedID: String?
    @State private var openSwipeID: String?
    @State private var swipeOffsets: [String: CGFloat] = [:]
    @State private var expandedDragOffset: CGSize = .zero
    @State private var draggingID: String?
    @State private var dragStartIndex: Int = 0
    @State private var reorderTranslation: CGFloat = 0
    /// 按卡抑制点按的截止时间；只在真拖动/真排序时写入（见 suppressTap）。
    @State private var suppressTapUntilByID: [String: Date] = [:]
    /// 卡堆纵向滚动偏移，<= 0 为向上滚；下限见 minScrollOffset。
    @State private var stackScrollOffset: CGFloat = 0
    /// 当前普通拖动锁定的卡与方向；nil 表示没有进行中的拖动。
    @State private var lockedDragID: String?
    @State private var lockedAxis: DragAxis?
    @State private var lastDragTranslation: CGSize = .zero
    @State private var viewportHeight: CGFloat = 0

    private enum DragAxis {
        case horizontal
        case vertical
    }
    @State private var removedDoc: DocumentRecord?
    @State private var showSettings = false
    @State private var showAdd = false
    @State private var editingDoc: DocumentRecord?
    @State private var detailDocID: String?
    @State private var memberFilterID: String?
    @State private var typeFilterID: String?
    /// 点到期横幅切换的「只看即将到期」筛选，与成员/类型/搜索叠加。
    @State private var onlyExpiring = false
    @State private var searchText: String = ""
    @State private var showSearch = false
    @FocusState private var searchFocused: Bool
    @State private var toast: String?
    /// 展开面板号码/安全码各自独立的眼睛，互不联动。
    @State private var showNumber = false
    @State private var showSecurityCode = false
    /// 左滑删除先确认：待确认的证件；隐藏不走这里、直接执行。
    @State private var pendingDeleteDoc: DocumentRecord?
    @State private var showAddMember = false
    @State private var newMemberName = ""
    /// 展开面板照片条带当前页（每页两张）与全屏查看选择。
    @State private var photoPage = 0
    @State private var viewerSelection: ExpandedPhotoSelection?
    /// 展开面板照片缓存（path -> 图）：展开拖动时面板逐帧重绘，
    /// 不缓存会反复解码；换卡/全屏查看返回后清空重读（照片可能被旋转改写）。
    @State private var photoImageCache: [String: UIImage] = [:]

    private let actionWidth: CGFloat = 148
    private let stackTop: CGFloat = 84
    private let bottomReserved: CGFloat = 88

    private var spring: Animation {
        .spring(response: 0.42, dampingFraction: 0.86)
    }

    /// 首页基数：未隐藏、未删除（成员/类型菜单的张数都以此为口径）。
    private var baseDocs: [DocumentRecord] {
        store.documents.filter { !$0.hidden && $0.deletedAt == nil }
    }

    /// 证件归属成员：memberId 为空归主成员（与旧版口径一致）。
    private func effectiveMemberID(_ doc: DocumentRecord) -> String? {
        doc.memberId ?? store.members.first(where: { $0.isPrimary })?.id
    }

    private func memberCount(_ memberID: String) -> Int {
        baseDocs.filter { effectiveMemberID($0) == memberID }.count
    }

    /// 成员筛选后（类型菜单张数的基数再叠加到期筛选，见 typeBasisDocs）。
    private var memberDocs: [DocumentRecord] {
        guard let memberFilterID else { return baseDocs }
        return baseDocs.filter { effectiveMemberID($0) == memberFilterID }
    }

    /// 类型筛选的计数基数：成员 × 只看即将到期（不含类型自身与搜索，
    /// 这样菜单里每项张数就是点下去能看到的张数）。
    private var typeBasisDocs: [DocumentRecord] {
        onlyExpiring ? memberDocs.filter { $0.isExpiringSoon } : memberDocs
    }

    private struct TypeFilterOption: Identifiable {
        let id: String
        let name: String
        let count: Int
    }

    /// 类型菜单项：只列计数基数里 >0 张的类型，按 store.types 顺序；
    /// 类型表里没有的遗留 typeId 追加在后，名字走 Schemas 兜底。
    private var typeFilterOptions: [TypeFilterOption] {
        var counts: [String: Int] = [:]
        for doc in typeBasisDocs { counts[doc.typeId, default: 0] += 1 }
        var options: [TypeFilterOption] = []
        for type in store.types {
            if let count = counts[type.id], count > 0 {
                options.append(TypeFilterOption(id: type.id, name: type.name, count: count))
            }
        }
        let known = Set(store.types.map(\.id))
        for typeId in counts.keys.filter({ !known.contains($0) }).sorted() {
            options.append(TypeFilterOption(
                id: typeId,
                name: Schemas.typeName(typeId, types: store.types),
                count: counts[typeId] ?? 0
            ))
        }
        return options
    }

    private var visibleDocs: [DocumentRecord] {
        var docs = typeBasisDocs
        if let typeFilterID {
            docs = docs.filter { $0.typeId == typeFilterID }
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
        baseDocs.filter { $0.isExpiringSoon }
    }

    /// 横幅是否占位：有即将到期、或「只看即将到期」已开启（哪怕变成 0 张，
    /// 也要留着横幅让用户点回去恢复）。
    private var bannerVisible: Bool {
        expandedID == nil && (!expiringDocs.isEmpty || onlyExpiring)
    }

    private var hasActiveFilter: Bool {
        memberFilterID != nil || typeFilterID != nil || onlyExpiring
            || !searchText.trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// 搜索已打开且未输入：点卡片/空白、右滑卡片都退出搜索且不展开。
    private var searchExitArmed: Bool {
        showSearch && searchText.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var body: some View {
        GeometryReader { geo in
            let peek = peekHeight(for: geo.size.height)
            ZStack {
                // 背景平时不吃触摸；仅「搜索未输入」时接收空白处点按退出搜索，
                // 卡片在它之上、点卡走 handleTap，互不遮挡。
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
            }
            // 顶/底栏与提示全部用 overlay 定位：只占自身高度，绝不铺满全屏挡卡片触摸。
            .overlay(alignment: .top) {
                VStack(spacing: 8) {
                    topBar
                    if showSearch {
                        searchBar
                    } else if bannerVisible {
                        expiryBanner
                    }
                }
            }
            .overlay(alignment: .bottom) {
                bottomBar
            }
            .overlay(alignment: .bottom) {
                if let removedDoc {
                    deletedToast(removedDoc)
                        .padding(.bottom, 84)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .overlay(alignment: .bottom) {
                if let toast {
                    Text(toast)
                        .font(.system(size: 14, weight: .medium))
                        .padding(.horizontal, 18)
                        .frame(height: 44)
                        .glassCapsule()
                        .padding(.bottom, 140)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
            }
            .animation(spring, value: expandedID)
            .animation(spring, value: visibleDocs.map(\.id))
            .onAppear { viewportHeight = geo.size.height }
            .onChange(of: geo.size.height) { newHeight in
                viewportHeight = newHeight
                clampStackScroll()
            }
        }
        .preferredColorScheme(.light)
        .onReceive(NotificationCenter.default.publisher(for: .openDocument)) { note in
            if let id = note.userInfo?["documentId"] as? String,
               store.documents.contains(where: { $0.id == id && $0.deletedAt == nil }) {
                detailDocID = id
            }
        }
        .onAppear {
            if let id = ReminderService.consumePendingDocumentId(),
               store.documents.contains(where: { $0.id == id && $0.deletedAt == nil }) {
                detailDocID = id
            }
        }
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
        .fullScreenCover(item: $viewerSelection) { selection in
            PhotoViewer(
                photos: store.photos(for: selection.docID),
                index: selection.index,
                store: store
            ) {
                store.reload()
            }
        }
        .alert("删除这张证件？", isPresented: Binding(
            get: { pendingDeleteDoc != nil },
            set: { if !$0 { pendingDeleteDoc = nil } }
        ), presenting: pendingDeleteDoc) { doc in
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) {
                confirmDelete(doc)
            }
        } message: { doc in
            Text("「\(displayName(for: doc))」删除后不会立即销毁，可在 30 天内在设置-最近删除中恢复。")
        }
        .alert("添加成员", isPresented: $showAddMember) {
            TextField("如：宝宝、妈妈", text: $newMemberName)
            Button("取消", role: .cancel) {}
            Button("添加") { addMemberFromMenu() }
        } message: {
            Text("成员名字")
        }
        .task(id: removedDoc?.id) {
            guard removedDoc != nil else { return }
            // 删除提示条只停 2 秒（无撤销，点提示也可立即消失）。
            try? await Task.sleep(nanoseconds: 2_000_000_000)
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
            // 删除/隐藏后卡堆变矮，把滚动偏移夹回合法区间，避免留空白。
            clampStackScroll()
        }
        .onChange(of: searchText) { _ in
            stackScrollOffset = 0
            closeSwipe(animated: false)
        }
        .onChange(of: expandedID) { _ in
            // 换展开卡/收起都重置面板内部状态：照片回第一页、双眼合上。
            photoPage = 0
            showNumber = false
            showSecurityCode = false
            photoImageCache = [:]
        }
        .onChange(of: viewerSelection?.id) { newValue in
            // 全屏查看里可能旋转/裁剪过照片，回来清缓存按文件重读。
            if newValue == nil { photoImageCache = [:] }
        }
    }

    // MARK: - Layout

    /// peek 固定 56，不再压缩到 34 硬塞一屏；卡多时靠纵向滚动看全。
    private func peekHeight(for height: CGFloat) -> CGFloat {
        CardMetrics.peekHeight
    }

    /// 卡堆顶部位置：搜索栏/到期横幅出现时下移，避免盖住第一张卡。
    private var stackTopInset: CGFloat {
        if showSearch { return stackTop + 56 }
        if bannerVisible { return stackTop + 48 }
        return stackTop
    }

    /// 滚动偏移下限（<= 0）：最后一张卡底边恰好停在底栏上方。
    private func minScrollOffset(height: CGFloat) -> CGFloat {
        let count = visibleDocs.count
        guard count > 0, height > 0 else { return 0 }
        let contentBottom = stackTopInset
            + CGFloat(count - 1) * CardMetrics.peekHeight
            + CardMetrics.height
        return min(0, (height - bottomReserved) - contentBottom)
    }

    private func clampStackScroll() {
        guard expandedID == nil, viewportHeight > 0 else { return }
        stackScrollOffset = min(0, max(minScrollOffset(height: viewportHeight), stackScrollOffset))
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
        return stackTopInset + CGFloat(index) * peek + stackScrollOffset
    }

    private func cardOpacity(doc: DocumentRecord) -> Double {
        guard let expandedID, doc.id != expandedID else { return 1 }
        let others = visibleDocs.filter { $0.id != expandedID }
        guard let otherIndex = others.firstIndex(where: { $0.id == doc.id }) else { return 0 }
        return otherIndex < 3 ? 1 : 0
    }

    private func cardZIndex(doc: DocumentRecord, index: Int) -> Double {
        if draggingID == doc.id { return 150 }
        // 左滑中/已展开操作按钮的卡抬到邻卡之上，否则隐藏/删除按钮下半截被下一张卡盖住点不到。
        if openSwipeID == doc.id || (swipeOffsets[doc.id] ?? 0) < -1 { return 140 }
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
        // 长按排序只在卡堆态、操作未打开、非搜索时启用；展开态只留点按+收起拖动。
        let longPressEnabled = expandedID == nil && openSwipeID == nil && searchText.isEmpty
        // 展开态只有展开卡可拖（上滑/右滑收起），底部露边卡只点按切换。
        let panEnabled = expandedID == nil || expandedID == doc.id
        return ZStack(alignment: .trailing) {
            // 操作按钮恒在卡片后方（zIndex 0），卡片左移才露出；未左移时被不透明卡面完全盖住。
            swipeActions(doc: doc)
                .zIndex(0)
                .opacity(expandedID == nil ? 1 : 0)
                .allowsHitTesting(openSwipeID == doc.id && expandedID == nil)

            // 卡面 + UIKit 触摸层为一体（zIndex 1），offset 一起移动：
            // 左滑打开后触摸层随卡左移，露出的操作按钮区域不被触摸层覆盖、可点。
            ZStack {
                DocumentCardView(
                    document: doc,
                    typeName: Schemas.typeName(doc.typeId, types: store.types),
                    isDragging: draggingID == doc.id
                )
                CardTouchLayer(
                    panEnabled: panEnabled,
                    longPressEnabled: longPressEnabled,
                    onTap: { handleTap(doc: doc) },
                    onPanChanged: { translation, velocity in
                        handlePanChanged(doc: doc, translation: translation,
                                         velocity: velocity, size: size)
                    },
                    onPanEnded: { translation, velocity in
                        handlePanEnded(doc: doc, translation: translation,
                                       velocity: velocity, size: size)
                    },
                    onLongPressBegan: { handleLongPressBegan(doc: doc, index: index) },
                    onLongPressChanged: { translation in
                        handleLongPressChanged(doc: doc, translation: translation, peek: peek)
                    },
                    onLongPressEnded: { handleLongPressEnded(doc: doc) }
                )
            }
            .zIndex(1)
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
                // 删除先确认框，确认后才软删除（见 confirmDelete）；隐藏直接执行。
                pendingDeleteDoc = doc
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

    /// 只在真拖动（方向已锁定）/真排序时调用；失败的长按与未达阈值的拖动绝不调用。
    private func suppressTap(for doc: DocumentRecord, seconds: TimeInterval) {
        suppressTapUntilByID[doc.id] = Date().addingTimeInterval(seconds)
    }

    private func handleTap(doc: DocumentRecord) {
        // 排序/拖动刚结束的松手不算点按：draggingID 守卫 + 短抑制兜底。
        // UIKit tap 识别器在 pan/longPress 已识别时不会触发，这里只是双保险。
        guard draggingID == nil else { return }
        guard Date() >= (suppressTapUntilByID[doc.id] ?? .distantPast) else { return }
        if openSwipeID != nil {
            closeSwipe()
            return
        }
        // 搜索未输入点卡：只退出搜索，不展开/不收起；有词时不拦、照常展开。
        if searchExitArmed {
            exitSearch()
            return
        }
        if expandedID == doc.id {
            collapse()
        } else {
            expand(doc: doc)
        }
    }

    /// UIKit pan 回调：首次越过方向阈值即锁定横/纵，之后只走一条路。
    /// - 展开卡：上滑/右滑收起（双轴合成位移，不滚动不左滑）。
    /// - 卡堆横向：左滑跟手露隐藏/删除，已打开时右滑关回。
    /// - 卡堆纵向：整堆滚动 stackScrollOffset，橡皮筋越界，松手惯性+回弹。
    /// translation 为相对触摸起点的累计位移（窗口坐标，不受卡片自身 offset 污染）。
    private func handlePanChanged(doc: DocumentRecord, translation: CGSize,
                                  velocity: CGSize, size: CGSize) {
        // 长按排序进行中：pan 识别器已被 delegate 挡下，这里再兜底。
        guard draggingID == nil else { return }
        guard expandedID == nil || expandedID == doc.id else { return }

        if lockedDragID == nil {
            if expandedID == doc.id {
                lockedAxis = .horizontal
            } else {
                lockedAxis = abs(translation.width) > abs(translation.height)
                    ? .horizontal : .vertical
            }
            lockedDragID = doc.id
            lastDragTranslation = .zero
            if lockedAxis == .vertical, openSwipeID != nil {
                closeSwipe(animated: false)
            }
        }
        guard lockedDragID == doc.id, let axis = lockedAxis else { return }
        suppressTap(for: doc, seconds: 0.4)

        if expandedID == doc.id {
            let x = min(130, max(0, translation.width) * 0.72)
            let y = max(-95, min(0, translation.height) * 0.55)
            expandedDragOffset = CGSize(width: x, height: y)
        } else if axis == .horizontal {
            if openSwipeID != nil, openSwipeID != doc.id {
                closeSwipe(animated: false)
            }
            if searchExitArmed, openSwipeID == nil, translation.width > 0 {
                // 搜索未输入右滑退出：卡片只橡皮筋跟手一小段作反馈，
                // 松手越过阈值才真正退出；左滑仍露操作。
                swipeOffsets[doc.id] = min(32, translation.width * 0.4)
            } else {
                let base: CGFloat = openSwipeID == doc.id ? -actionWidth : 0
                swipeOffsets[doc.id] = min(0, max(-actionWidth, base + translation.width))
            }
        } else {
            let delta = translation.height - lastDragTranslation.height
            applyScroll(delta: delta, height: size.height)
        }
        lastDragTranslation = translation
    }

    private func handlePanEnded(doc: DocumentRecord, translation: CGSize,
                                velocity: CGSize, size: CGSize) {
        guard lockedDragID == doc.id, let axis = lockedAxis else { return }
        lockedDragID = nil
        lockedAxis = nil
        lastDragTranslation = .zero
        suppressTap(for: doc, seconds: 0.3)
        // 预测终点：当前位置 + 速度×0.22s，代替 SwiftUI predictedEndTranslation。
        let predicted = CGSize(
            width: translation.width + velocity.width * 0.22,
            height: translation.height + velocity.height * 0.22
        )

        if expandedID == doc.id {
            let shouldCollapse =
                translation.height < -55
                || predicted.height < -95
                || translation.width > 72
                || predicted.width > 125
            if shouldCollapse {
                collapse()
            } else {
                withAnimation(spring) { expandedDragOffset = .zero }
            }
        } else if expandedID == nil, axis == .horizontal {
            // 搜索未输入右滑越过阈值：退出搜索，卡片回位，不露操作。
            if searchExitArmed, openSwipeID == nil,
               (translation.width > 72 || predicted.width > 125) {
                withAnimation(spring) { swipeOffsets[doc.id] = 0 }
                exitSearch()
                return
            }
            let current = swipeOffsets[doc.id] ?? 0
            let predictedOffset = current + (predicted.width - translation.width)
            withAnimation(spring) {
                if current < -70 || predictedOffset < -115 {
                    openSwipeID = doc.id
                    swipeOffsets[doc.id] = -actionWidth
                } else {
                    if openSwipeID == doc.id { openSwipeID = nil }
                    swipeOffsets[doc.id] = 0
                }
            }
        } else if expandedID == nil, axis == .vertical {
            // 惯性：预测位移打五折后夹回合法区间，橡皮筋越界一并回弹。
            let inertia = (predicted.height - translation.height) * 0.5
            let target = min(0, max(minScrollOffset(height: size.height),
                                    stackScrollOffset + inertia))
            withAnimation(spring) { stackScrollOffset = target }
        }
    }

    /// 长按排序（UIKit UILongPressGestureRecognizer，0.35s/容差 12pt）：
    /// began 即进入排序并挡下 pan/tap；快速点按/左滑时识别器自行失败，不抑制点按。
    private func handleLongPressBegan(doc: DocumentRecord, index: Int) {
        guard expandedID == nil, openSwipeID == nil,
              draggingID == nil, lockedDragID == nil else { return }
        draggingID = doc.id
        dragStartIndex = index
        reorderTranslation = 0
        suppressTap(for: doc, seconds: 0.4)
        haptic(.medium)
    }

    private func handleLongPressChanged(doc: DocumentRecord, translation: CGSize, peek: CGFloat) {
        guard draggingID == doc.id else { return }
        suppressTap(for: doc, seconds: 0.4)
        let minTranslation = -CGFloat(dragStartIndex) * peek
        let maxTranslation = CGFloat(visibleDocs.count - 1 - dragStartIndex) * peek
        reorderTranslation = min(maxTranslation, max(minTranslation, translation.height))
        updateReorder(doc: doc, peek: peek)
    }

    private func handleLongPressEnded(doc: DocumentRecord) {
        guard draggingID == doc.id else { return }
        withAnimation(spring) {
            draggingID = nil
            reorderTranslation = 0
        }
        // 写全量顺序而非可见子集：updateReorder 已在 store.documents
        // 全量数组里换位，松手把全部 id 依次写 sort_order，筛选下排序不冲全局。
        store.reorder(ids: store.documents.map(\.id))
        suppressTap(for: doc, seconds: 0.3)
        haptic(.light)
    }

    private func applyScroll(delta: CGFloat, height: CGFloat) {
        let minOffset = minScrollOffset(height: height)
        var effective = delta
        // 越界橡皮筋：已在边界外继续拖只跟手 35%。
        if (stackScrollOffset >= 0 && delta > 0)
            || (stackScrollOffset <= minOffset && delta < 0) {
            effective = delta * 0.35
        }
        stackScrollOffset = min(80, max(minOffset - 80, stackScrollOffset + effective))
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
            lockedDragID = nil
            lockedAxis = nil
            showNumber = false
            showSecurityCode = false
            photoPage = 0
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
            lockedDragID = nil
            lockedAxis = nil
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

    /// 提示/确认文案里的证件名：label 为空退到类型名。
    private func displayName(for doc: DocumentRecord) -> String {
        let label = doc.label.trimmingCharacters(in: .whitespacesAndNewlines)
        return label.isEmpty ? Schemas.typeName(doc.typeId, types: store.types) : label
    }

    /// 确认删除：软删除 + 2 秒提示条（无撤销）+ 取消到期提醒。
    private func confirmDelete(_ doc: DocumentRecord) {
        store.softDelete(id: doc.id)
        closeSwipe()
        withAnimation(spring) { removedDoc = doc }
        ReminderService.cancel(documentId: doc.id)
    }

    /// 退出搜索：收键盘、关搜索栏；clear 时连关键词一起清（取消/底栏关闭）。
    /// 点卡/点空白/右滑退出只在未输入时发生，clear=false 也无词可清。
    private func exitSearch(clear: Bool = false) {
        searchFocused = false
        withAnimation(spring) { showSearch = false }
        if clear { searchText = "" }
    }

    private func openSearch() {
        withAnimation(spring) { showSearch = true }
        // 搜索栏刚插入视图层级，下一轮再聚焦才能弹键盘。
        DispatchQueue.main.async { searchFocused = true }
    }

    /// 筛选变化后的统一收尾：回顶部、关左滑操作；展开卡可能被筛掉，
    /// 直接收起（与旧成员菜单行为一致），不留悬空展开态。
    private func resetStackForFilterChange() {
        stackScrollOffset = 0
        closeSwipe(animated: false)
        if expandedID != nil { collapse() }
    }

    private func selectMember(_ memberID: String?) {
        memberFilterID = memberID
        resetStackForFilterChange()
    }

    private func selectType(_ typeID: String?) {
        typeFilterID = typeID
        resetStackForFilterChange()
    }

    /// 菜单里添加成员：建好直接切到该成员，并清掉类型/到期/搜索，
    /// 落到干净的空状态方便接着添加证件（成员筛选本身保留）。
    private func addMemberFromMenu() {
        let name = String(newMemberName.trimmingCharacters(in: .whitespaces).prefix(8))
        guard !name.isEmpty else { return }
        let member = store.addMember(name: name)
        memberFilterID = member.id
        typeFilterID = nil
        onlyExpiring = false
        exitSearch(clear: true)
        resetStackForFilterChange()
        showToast("已添加成员「\(member.name)」")
    }

    private func clearAllFilters() {
        memberFilterID = nil
        typeFilterID = nil
        onlyExpiring = false
        exitSearch(clear: true)
        resetStackForFilterChange()
    }

    // MARK: - Chrome

    private var background: some View {
        LinearGradient(
            colors: [Color(hex: 0xF7F9FC), Color(hex: 0xE9EEF5)],
            startPoint: .top,
            endPoint: .bottom
        )
        .ignoresSafeArea()
        .contentShape(Rectangle())
        .onTapGesture {
            if searchExitArmed { exitSearch() }
        }
        // 平时不吃触摸（卡片手势直达）；只有搜索未输入时接空白点按。
        .allowsHitTesting(searchExitArmed)
    }

    /// 顶栏：左成员胶囊（默认「证件夹夹」=全部成员，点开选成员/添加成员，
    /// 胶囊与菜单都显示张数）；右证件类型筛选（0 张类型不进菜单、显示张数、
    /// 与成员筛选叠加）挨着设置。展开态左胶囊换成「返回」，筛选仍可点
    /// （点选会收起展开，见 resetStackForFilterChange）。
    private var topBar: some View {
        HStack(spacing: 8) {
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
                memberMenu
            }

            Spacer(minLength: 4)

            if !typeFilterOptions.isEmpty || typeFilterID != nil {
                typeMenu
            }

            Button("设置") { showSettings = true }
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.primary)
                .padding(.horizontal, 14)
                .frame(height: 56)
                .glassCapsule()
                .fixedSize()
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    private var memberCapsuleText: String {
        if let memberFilterID,
           let member = store.members.first(where: { $0.id == memberFilterID }) {
            return "\(member.name) · \(memberCount(member.id))张"
        }
        return "证件夹夹 · \(baseDocs.count)张"
    }

    private var memberMenu: some View {
        Menu {
            Button {
                selectMember(nil)
            } label: {
                Text("\(memberFilterID == nil ? "✓ " : "")证件夹夹（全部） · \(baseDocs.count)张")
            }
            ForEach(store.members) { member in
                Button {
                    selectMember(member.id)
                } label: {
                    Text("\(memberFilterID == member.id ? "✓ " : "")\(member.name) · \(memberCount(member.id))张")
                }
            }
            Divider()
            Button {
                newMemberName = ""
                showAddMember = true
            } label: {
                Label("添加成员", systemImage: "plus")
            }
        } label: {
            HStack(spacing: 5) {
                Text(memberCapsuleText)
                    .font(.system(size: 15, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Image(systemName: "chevron.down")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 14)
            .frame(height: 56)
            .frame(maxWidth: 168)
            .glassCapsule()
        }
        .accessibilityLabel("成员筛选，当前\(memberCapsuleText)")
    }

    private var typeCapsuleText: String {
        if let typeFilterID {
            let count = typeBasisDocs.filter { $0.typeId == typeFilterID }.count
            return "\(Schemas.typeName(typeFilterID, types: store.types)) · \(count)张"
        }
        return "全部类型 · \(typeBasisDocs.count)张"
    }

    private var typeMenu: some View {
        Menu {
            Button {
                selectType(nil)
            } label: {
                Text("\(typeFilterID == nil ? "✓ " : "")全部类型 · \(typeBasisDocs.count)张")
            }
            ForEach(typeFilterOptions) { option in
                Button {
                    selectType(option.id)
                } label: {
                    Text("\(typeFilterID == option.id ? "✓ " : "")\(option.name) · \(option.count)张")
                }
            }
        } label: {
            HStack(spacing: 5) {
                Text(typeCapsuleText)
                    .font(.system(size: 14, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Image(systemName: "chevron.down")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 12)
            .frame(height: 56)
            .frame(maxWidth: 132)
            .glassCapsule()
        }
        .accessibilityLabel("证件类型筛选，当前\(typeCapsuleText)")
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("搜索名称或号码", text: $searchText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($searchFocused)
                .submitLabel(.search)
            if !searchText.isEmpty {
                Button {
                    searchText = ""
                    searchFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .accessibilityLabel("清除搜索词")
            }
            Button("取消") {
                exitSearch(clear: true)
            }
            .font(.system(size: 15))
        }
        .padding(.horizontal, 16)
        .frame(height: 48)
        .glassCapsule()
        .padding(.horizontal, 16)
    }

    /// 到期横幅：点按切换「只看即将到期」筛选（与成员/类型叠加），
    /// 再点恢复全部（只关这一项，不动其他筛选）。
    private var expiryBanner: some View {
        let first = expiringDocs.sorted { ($0.daysUntilExpiry ?? 999) < ($1.daysUntilExpiry ?? 999) }.first
        // 开启状态下显示的是当前成员/类型筛选内能看到的即将到期张数。
        let filteredCount = memberDocs.filter {
            $0.isExpiringSoon && (typeFilterID == nil || $0.typeId == typeFilterID)
        }.count
        return Button {
            onlyExpiring.toggle()
            stackScrollOffset = 0
            closeSwipe(animated: false)
            haptic(.light)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: onlyExpiring ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                    .foregroundStyle(.orange)
                Text(onlyExpiring
                     ? "只看即将到期 · \(filteredCount)张，点按恢复全部"
                     : (first.map(expiryBannerText) ?? "有证件即将到期"))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                if !onlyExpiring {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 40)
            .background(onlyExpiring ? Color.orange.opacity(0.16) : Color.clear, in: Capsule())
            .glassCapsule()
        }
        .padding(.horizontal, 16)
        .accessibilityLabel(onlyExpiring ? "只看即将到期已开启，点按恢复全部" : "点按只看即将到期证件")
    }

    private func expiryBannerText(_ doc: DocumentRecord) -> String {
        let days = doc.daysUntilExpiry ?? 0
        let name = displayName(for: doc)
        if days < 0 { return "\(name)已过期 \(-days) 天，请及时办理" }
        if days == 0 { return "\(name)今天到期，请及时办理" }
        return "\(name)还有 \(days) 天到期，请及时办理"
    }

    /// 底栏：左添加、右搜索。
    private var bottomBar: some View {
        HStack {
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

            Spacer()

            Button {
                if showSearch {
                    exitSearch(clear: true)
                } else {
                    openSearch()
                }
            } label: {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 20, weight: .medium))
                    .frame(width: 56, height: 56)
                    .glassCapsule()
            }
            .foregroundStyle(.primary)
            .accessibilityLabel("搜索")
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
        let rows = panelRows(doc: doc)
        let photos = store.photos(for: doc.id)
        return VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if !photos.isEmpty {
                        photoStrip(doc: doc, photos: photos, panelWidth: size.width - 32)
                        Divider()
                    }
                    ForEach(rows) { row in
                        panelRowView(row)
                        Divider()
                    }
                    if rows.isEmpty && photos.isEmpty {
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

    /// 照片横滑条带：每页两张并排、等比缩放不裁切；只有 1 张时居中；
    /// 多于一页显示页码点；点照片全屏查看（复用 PhotoViewer）。
    private func photoStrip(doc: DocumentRecord, photos: [DocPhoto], panelWidth: CGFloat) -> some View {
        let contentWidth = panelWidth - 36
        let cellWidth = (contentWidth - 10) / 2
        let cellHeight = min(132, cellWidth * 0.78)
        let pageCount = (photos.count + 1) / 2
        // 照片被删到当前页不存在时夹回最后一页，避免 TabView 空白。
        let pageBinding = Binding(
            get: { min(photoPage, pageCount - 1) },
            set: { photoPage = $0 }
        )
        return VStack(spacing: 8) {
            HStack {
                Text("证件照片")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(photos.count)张")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
            TabView(selection: pageBinding) {
                ForEach(0..<pageCount, id: \.self) { page in
                    let pagePhotos = Array(photos.dropFirst(page * 2).prefix(2))
                    HStack(spacing: 10) {
                        if pagePhotos.count == 1 {
                            Spacer(minLength: 0)
                        }
                        ForEach(Array(pagePhotos.enumerated()), id: \.element.id) { offset, photo in
                            photoCell(doc: doc, photo: photo,
                                      index: page * 2 + offset,
                                      width: cellWidth, height: cellHeight)
                        }
                        if pagePhotos.count == 1 {
                            Spacer(minLength: 0)
                        }
                    }
                    .frame(width: contentWidth, height: cellHeight)
                    .tag(page)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .frame(width: contentWidth, height: cellHeight)

            if pageCount > 1 {
                HStack(spacing: 6) {
                    ForEach(0..<pageCount, id: \.self) { page in
                        Circle()
                            .fill(page == pageBinding.wrappedValue
                                  ? Color.primary.opacity(0.75)
                                  : Color.primary.opacity(0.22))
                            .frame(width: 7, height: 7)
                    }
                }
                .accessibilityLabel("照片第\(pageBinding.wrappedValue + 1)页，共\(pageCount)页")
            }
        }
        .padding(.top, 6)
        .padding(.bottom, 12)
        .onAppear {
            for photo in photos where photoImageCache[photo.path] == nil {
                if let image = UIImage(contentsOfFile: store.photoURL(photo.path).path) {
                    photoImageCache[photo.path] = image
                }
            }
        }
    }

    private func photoCell(doc: DocumentRecord, photo: DocPhoto, index: Int,
                           width: CGFloat, height: CGFloat) -> some View {
        Button {
            viewerSelection = ExpandedPhotoSelection(docID: doc.id, index: index)
        } label: {
            ZStack(alignment: .bottom) {
                if let image = photoImageCache[photo.path]
                    ?? UIImage(contentsOfFile: store.photoURL(photo.path).path) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(width: width, height: height)
                } else {
                    Image(systemName: "photo")
                        .font(.system(size: 24))
                        .foregroundStyle(.secondary)
                        .frame(width: width, height: height)
                }
                if !photo.label.isEmpty {
                    Text(photo.label)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.black.opacity(0.55), in: Capsule())
                        .padding(.bottom, 6)
                }
            }
            .frame(width: width, height: height)
            .background(Color.secondary.opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(photo.label.isEmpty ? "证件照片，点按全屏查看" : "\(photo.label)，点按全屏查看")
    }

    private enum PanelEye {
        case none
        case number
        case securityCode
    }

    private struct PanelRow: Identifiable {
        let id: String
        let label: String
        let value: String
        /// 单项复制的内容：号码/安全码复制原文（即使打码中），其余复制显示值。
        let copyValue: String
        var eye: PanelEye = .none
        var issue: String? = nil
        var isIssue: Bool { issue != nil }
    }

    private func panelRowView(_ row: PanelRow) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 12) {
                Text(row.label)
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
                    .frame(width: 84, alignment: .leading)
                Text(row.value)
                    .font(.system(size: 15))
                    .foregroundStyle(row.isIssue ? Color.orange : Color.primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if row.eye != .none {
                    Button {
                        // 号码与安全码眼睛独立，只切换自己那一项。
                        if row.eye == .number {
                            showNumber.toggle()
                        } else {
                            showSecurityCode.toggle()
                        }
                    } label: {
                        Image(systemName: eyeIsOpen(row.eye) ? "eye.slash" : "eye")
                            .font(.system(size: 15))
                            .foregroundStyle(.secondary)
                            .frame(width: 34, height: 34)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(eyeIsOpen(row.eye) ? "隐藏\(row.label)" : "显示\(row.label)")
                }
                Button {
                    UIPasteboard.general.string = row.copyValue
                    showToast("已复制\(row.label)")
                } label: {
                    Image(systemName: "doc.on.doc")
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                        .frame(width: 34, height: 34)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("复制\(row.label)")
            }
            .padding(.vertical, 6)
            if let issue = row.issue {
                Text(issue)
                    .font(.system(size: 12))
                    .foregroundStyle(.orange)
                    .padding(.leading, 96)
                    .padding(.bottom, 6)
            }
        }
    }

    private func eyeIsOpen(_ eye: PanelEye) -> Bool {
        switch eye {
        case .number: return showNumber
        case .securityCode: return showSecurityCode
        case .none: return false
        }
    }

    private func panelRows(doc: DocumentRecord) -> [PanelRow] {
        var rows: [PanelRow] = []
        let schema = Schemas.fields(for: doc.typeId)
        let covered = Schemas.coreCoveredKeys(for: doc.typeId)
        if let nameKey = Schemas.primaryNameKey(for: doc.typeId),
           let name = doc.fields[nameKey], !name.isEmpty,
           let def = schema.first(where: { $0.key == nameKey }) {
            rows.append(PanelRow(id: nameKey, label: def.label, value: name, copyValue: name,
                                 issue: Validators.issue(typeId: doc.typeId, key: nameKey, value: name)))
        }
        if !doc.number.isEmpty {
            let numberKey = Schemas.numberKey(for: doc.typeId) ?? "number"
            rows.append(PanelRow(
                id: "core_number",
                label: "证件号码",
                value: showNumber ? doc.number : maskNumber(doc.number),
                copyValue: doc.number,
                eye: .number,
                issue: Validators.issue(typeId: doc.typeId, key: numberKey, value: doc.number)
            ))
        }
        if let periodKey = Schemas.periodKey(for: doc.typeId),
           let period = doc.fields[periodKey], !period.isEmpty,
           let def = schema.first(where: { $0.key == periodKey }) {
            let shown = formatDateText(period)
            rows.append(PanelRow(id: periodKey, label: def.label, value: shown, copyValue: shown,
                                 issue: Validators.issue(typeId: doc.typeId, key: periodKey, value: period)))
        } else if doc.expiryDate != nil {
            let shown = expiryText(for: doc)
            rows.append(PanelRow(id: "core_expiry", label: "有效期至", value: shown, copyValue: shown))
        }
        for def in schema {
            if covered.contains(def.key) { continue }
            if def.key == Schemas.primaryNameKey(for: doc.typeId) { continue }
            guard let value = doc.fields[def.key], !value.isEmpty else { continue }
            let isSecurityCode = def.key == "security_code"
            let shown = isSecurityCode && !showSecurityCode
                ? String(repeating: "•", count: value.count)
                : displayFieldValue(kind: def.kind, value: value)
            rows.append(PanelRow(id: def.key, label: def.label, value: shown,
                                 copyValue: isSecurityCode ? value : shown,
                                 eye: isSecurityCode ? .securityCode : .none,
                                 issue: Validators.issue(typeId: doc.typeId, key: def.key, value: value)))
        }
        if !doc.notes.isEmpty {
            rows.append(PanelRow(id: "notes", label: "备注", value: doc.notes, copyValue: doc.notes))
        }
        return rows
    }

    private var emptyState: some View {
        let searching = !searchText.trimmingCharacters(in: .whitespaces).isEmpty
        return VStack(spacing: 16) {
            Image(systemName: "tray")
                .font(.system(size: 40))
                .foregroundStyle(.secondary)
            Text(searching ? "没有找到匹配的证件"
                 : (hasActiveFilter ? "当前筛选下没有证件" : "还没有证件"))
                .font(.system(size: 17, weight: .semibold))
            Text(searching ? "换个关键词试试，或清除搜索。"
                 : (hasActiveFilter ? "可以清除筛选查看全部，或点左下角 + 添加。"
                    : "点左下角 + 添加，或在设置里导入旧版备份。"))
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            HStack(spacing: 12) {
                if hasActiveFilter {
                    Button("清除筛选") { clearAllFilters() }
                        .font(.system(size: 16, weight: .semibold))
                        .padding(.horizontal, 22)
                        .frame(height: 50)
                        .glassCapsule()
                        .foregroundStyle(.primary)
                }
                Button("添加证件") { showAdd = true }
                    .font(.system(size: 16, weight: .semibold))
                    .padding(.horizontal, 22)
                    .frame(height: 50)
                    .glassCapsule()
                    .foregroundStyle(.primary)
            }
        }
        .padding(.horizontal, 32)
    }

    /// 删除后 2 秒提示条：无撤销按钮，点提示本身立即消失
    /// （恢复入口在设置-最近删除，确认框里已说明）。
    private func deletedToast(_ doc: DocumentRecord) -> some View {
        Button {
            withAnimation(spring) { removedDoc = nil }
        } label: {
            HStack(spacing: 10) {
                Text("已删除「\(displayName(for: doc))」")
                    .font(.system(size: 14))
                    .lineLimit(1)
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 18)
            .frame(height: 52)
            .glassCapsule()
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
        .accessibilityLabel("已删除\(displayName(for: doc))，点按关闭提示")
    }

    private func haptic(_ style: UIImpactFeedbackGenerator.FeedbackStyle) {
        UIImpactFeedbackGenerator(style: style).impactOccurred()
    }
}

struct IdentifiedID: Identifiable {
    let id: String
}

/// 展开面板照片全屏查看的选择（fullScreenCover(item:) 用）。
struct ExpandedPhotoSelection: Identifiable {
    let docID: String
    let index: Int
    var id: String { "\(docID)-\(index)" }
}

/// 卡片 UIKit 触摸层：tap / pan / longPress 三识别器 delegate 协调。
///
/// 为什么不用 SwiftUI 手势：Button(.plain) + simultaneousGesture(DragGesture)
/// + LongPress sequenced 在真机互相取消（build103 录屏：慢速左滑时长按先
/// 成功进排序、抑制点按 10 秒并挡住左滑，卡不跟手、点按无展开）。
/// UIKit 识别器规则明确：
/// - pan 已识别（先移动）→ longPress 不再开始（allowableMovement 超限自败
///   + shouldBegin 守卫），左滑/滚动跟手；
/// - longPress 已开始（先静止 0.35s）→ pan shouldBegin 返回 false，拖动只排序；
/// - tap 只在 pan/longPress 都未识别时触发（delegate 标记 + 状态守卫），
///   快速点按立即展开，不等长按失败、不被抑制。
/// translation 以窗口为参照（recognizer.translation(in: nil)），
/// 卡片自身 offset/滚动位移不污染累计位移。
struct CardTouchLayer: UIViewRepresentable {
    var panEnabled: Bool
    var longPressEnabled: Bool
    var onTap: () -> Void
    var onPanChanged: (CGSize, CGSize) -> Void
    var onPanEnded: (CGSize, CGSize) -> Void
    var onLongPressBegan: () -> Void
    var onLongPressChanged: (CGSize) -> Void
    var onLongPressEnded: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = true
        let coordinator = context.coordinator
        coordinator.attach(to: view)
        coordinator.update(from: self)
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.update(from: self)
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        private var onTap: () -> Void = {}
        private var onPanChanged: (CGSize, CGSize) -> Void = { _, _ in }
        private var onPanEnded: (CGSize, CGSize) -> Void = { _, _ in }
        private var onLongPressBegan: () -> Void = {}
        private var onLongPressChanged: (CGSize) -> Void = { _ in }
        private var onLongPressEnded: () -> Void = {}

        private weak var tapRecognizer: UITapGestureRecognizer?
        private weak var panRecognizer: UIPanGestureRecognizer?
        private weak var longPressRecognizer: UILongPressGestureRecognizer?

        /// 本次触摸是否已被 pan/longPress 接管；接管后 tap 回调直接丢弃。
        private var touchClaimed = false
        private var panActive = false
        private var longPressActive = false
        /// 长按开始时手指在窗口中的位置；UILongPressGestureRecognizer 没有
        /// translation(in:)（那是 UIPanGestureRecognizer 的），排序拖动位移
        /// 用 location(in: nil) 相对此起始点计算，卡片自身 offset 不污染。
        private var longPressStartLocation: CGPoint?

        func attach(to view: UIView) {
            let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap))
            tap.delegate = self
            tap.cancelsTouchesInView = false
            view.addGestureRecognizer(tap)
            tapRecognizer = tap

            let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
            pan.delegate = self
            pan.maximumNumberOfTouches = 1
            view.addGestureRecognizer(pan)
            panRecognizer = pan

            let longPress = UILongPressGestureRecognizer(
                target: self, action: #selector(handleLongPress(_:)))
            longPress.delegate = self
            longPress.minimumPressDuration = 0.35
            longPress.allowableMovement = 12
            view.addGestureRecognizer(longPress)
            longPressRecognizer = longPress
        }

        func update(from layer: CardTouchLayer) {
            onTap = layer.onTap
            onPanChanged = layer.onPanChanged
            onPanEnded = layer.onPanEnded
            onLongPressBegan = layer.onLongPressBegan
            onLongPressChanged = layer.onLongPressChanged
            onLongPressEnded = layer.onLongPressEnded
            panRecognizer?.isEnabled = layer.panEnabled
            longPressRecognizer?.isEnabled = layer.longPressEnabled
        }

        // MARK: UIGestureRecognizerDelegate

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            if recognizer === panRecognizer {
                // 长按已接管（排序中）时 pan 不开始，拖动只走排序。
                return !longPressActive
            }
            if recognizer === longPressRecognizer {
                // pan 已接管（左滑/滚动中）时长按不开始。
                return !panActive
            }
            return true
        }

        func gestureRecognizer(
            _ recognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
        ) -> Bool {
            // 三者互斥：任一识别后其余不并行，避免状态串扰。
            false
        }

        // MARK: Handlers

        @objc private func handleTap() {
            guard !touchClaimed else { return }
            onTap()
        }

        @objc private func handlePan(_ recognizer: UIPanGestureRecognizer) {
            let translation = recognizer.translation(in: nil)
            let velocity = recognizer.velocity(in: nil)
            let size = CGSize(width: translation.x, height: translation.y)
            let vel = CGSize(width: velocity.x, height: velocity.y)
            switch recognizer.state {
            case .began:
                touchClaimed = true
                panActive = true
                onPanChanged(size, vel)
            case .changed:
                onPanChanged(size, vel)
            case .ended:
                panActive = false
                onPanEnded(size, vel)
                touchClaimed = false
            case .cancelled, .failed:
                panActive = false
                onPanEnded(size, .zero)
                touchClaimed = false
            default:
                break
            }
        }

        @objc private func handleLongPress(_ recognizer: UILongPressGestureRecognizer) {
            switch recognizer.state {
            case .began:
                touchClaimed = true
                longPressActive = true
                longPressStartLocation = recognizer.location(in: nil)
                onLongPressBegan()
            case .changed:
                guard let start = longPressStartLocation else { return }
                let location = recognizer.location(in: nil)
                onLongPressChanged(CGSize(
                    width: location.x - start.x,
                    height: location.y - start.y))
            case .ended:
                longPressActive = false
                longPressStartLocation = nil
                onLongPressEnded()
                touchClaimed = false
            case .cancelled, .failed:
                // 未真正进入排序的失败长按：不回调、不抑制点按。
                if longPressActive {
                    longPressActive = false
                    onLongPressEnded()
                }
                longPressStartLocation = nil
                touchClaimed = false
            default:
                break
            }
        }
    }
}
