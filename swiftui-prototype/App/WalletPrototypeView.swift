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
///   纵=Wallet 轮播（stackScrollOffset，参数对齐 Flutter wallet_stack.dart：
///   peek 56 刚性间距、1:1 跟手、边界橡皮筋常数 0.55/维度 1 张、松手按
///   0.99 衰减动量投射就近吸附到整张卡、吸附弹簧 response 0.35/阻尼 0.8
///   并继承限幅 ±2.7 张/秒的松手速度，见 WalletCarousel），
///   锁定后不串扰；滚动/左滑中长按排序不进入（lockedDragID 守卫），
///   长按排序中普通拖动不识别（draggingID 守卫）。
/// - 侧边右滑降下关闭：详情/编辑/添加/设置 sheet 外包 EdgeSwipeDownPage（文件末尾，
///   左边缘右滑页面只向下移动不横移，松手下移过 120pt 整页降下关闭；
///   首页保持静止，只叠黑色遮罩 0.2×(1-进度) 变暗，不位移）。sheet 下滑
///   关闭保留作兜底；横向滚动区/文本框/开关等内层横向手势优先，不抢。
/// - 展开态：禁用滚动/左滑/排序，拖动只做上滑/右滑收起；点展开卡收起，
///   点面板右上「收起」收起；点底部露边卡切换展开。
/// - 筛选语义（对齐 Flutter）：成员（左胶囊，默认「证件夹夹」=全部）与
///   搜索叠加；类型（右胶囊，0 张类型不进菜单）与「只看即将到期」互斥——
///   选类型/「全部」取消只看，进只看清类型筛选；只看列表按到期日升序，
///   横幅张数是全库即将到期数（不按成员筛选）。
/// - 搜索退出：未输入时点卡片/空白或右滑卡片退出搜索且不展开；有词时
///   点卡照常展开、不退出。右滑退出只在卡堆态且操作未打开时生效，
///   展开态右滑仍是收起（不改已修好的手势）。
/// - 排序写全量顺序：拖动中不改顺序，其他卡按目标槽位平滑让位留空位，
///   松手一次性在 store.documents 全量数组里落位并把全部 id 写回
///   sort_order，筛选子集排序不冲全局（见 handleLongPressEnded）。
struct WalletPrototypeView: View {
    @ObservedObject var store: Store
    @ObservedObject var lock: LockManager
    @ObservedObject private var themeStore = CardThemeStore.shared

    @State private var expandedID: String?
    @State private var openSwipeID: String?
    @State private var swipeOffsets: [String: CGFloat] = [:]
    @State private var expandedDragOffset: CGSize = .zero
    /// 展开态本次拖动是否已锁定为左滑露操作（与上滑/右滑收起互斥）。
    @State private var expandedSwipeActive = false
    @State private var draggingID: String?
    @State private var dragStartIndex: Int = 0
    @State private var reorderTranslation: CGFloat = 0
    /// 拖动中被拖卡当前指向的目标槽位（可见下标）。其他卡按此实时让位
    /// 留出空位（见 cardOffset），拖动中不改 store.documents 顺序，
    /// 松手才一次性落位，避免叠在上面松手再闪进去。
    @State private var dragTargetIndex: Int = 0
    /// 松手落位后的残余偏移：落位瞬间用它抵消槽位跳变，视觉位置与
    /// 松手帧完全一致，再弹簧归零滑入空位，无跳闪。
    @State private var reorderSettleID: String?
    @State private var reorderSettleOffset: CGFloat = 0
    /// 按卡抑制点按的截止时间；只在真拖动/真排序时写入（见 suppressTap）。
    @State private var suppressTapUntilByID: [String: Date] = [:]
    /// 卡堆纵向滚动偏移，<= 0 为向上滚；静止时恒为 -index×peek（吸附点），
    /// 下限见 minScrollOffset（末卡顶到堆顶，与 Flutter 轮播偏移 s∈[0,count-1] 同义）。
    @State private var stackScrollOffset: CGFloat = 0
    /// 本次纵向拖动开始时的轮播偏移（单位：张，未橡皮筋）；松手算越界量用。
    @State private var carouselDragStartPosition: CGFloat?
    /// 方向锁定瞬间的累计纵向位移：跟手换算以此为基线，避免锁定前
    /// 已走的 12~28pt 在锁定帧整段跳入、卡堆瞬间窜动重影。
    @State private var carouselDragStartTranslationY: CGFloat = 0
    /// 侧边右滑降下关闭进度（0=页面完全盖住首页，1=已滑出）；只驱动首页遮罩变暗，首页不位移。
    @State private var pageSwipeProgress: CGFloat = 0
    /// 当前普通拖动锁定的卡与方向；nil 表示没有进行中的拖动。
    @State private var lockedDragID: String?
    @State private var lockedAxis: DragAxis?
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

    /// 左滑只露两个 62pt 玻璃圆按钮：72 = 圆直径 + 两侧各 5pt 呼吸，
    /// 卡片不滑出大半张。
    private let actionWidth: CGFloat = 72
    /// 左滑时下方卡堆下移让位的距离：被滑卡高 200，下一张卡顶边
    /// 原在 peek 56 处，下移 156 后顶边到 212，被滑卡完整露出
    /// 不被下方卡叠住，底边与下方卡留 12pt 间隙；按钮列底边
    /// 169pt 亦全露。
    private let swipeStackShift: CGFloat = 156
    private let stackTop: CGFloat = 84
    private let bottomReserved: CGFloat = 88

    /// 全局弹簧：感知型 spring（iOS 17+），展开/收起/左滑吸附共用，
    /// 轻微回弹不生硬；跟手拖动不走动画、只在松手吸附时用。
    private var spring: Animation {
        .spring(duration: 0.48, bounce: 0.12)
    }

    /// 左滑吸附专用：无回弹，避免冲过 -72 封顶把卡甩出屏幕。
    private var swipeSpring: Animation {
        .spring(duration: 0.38, bounce: 0)
    }

    /// 首页基数：未隐藏、未删除（到期横幅全库张数以此为口径）。
    private var baseDocs: [DocumentRecord] {
        store.documents.filter { !$0.hidden && $0.deletedAt == nil }
    }

    /// 证件归属成员：memberId 为空归主成员（与旧版口径一致）。
    private func effectiveMemberID(_ doc: DocumentRecord) -> String? {
        doc.memberId ?? store.members.first(where: { $0.isPrimary })?.id
    }

    /// 成员筛选后；类型菜单张数以此为基数（选类型会取消只看，
    /// 故不叠加到期筛选，菜单张数即点下去能看到的张数）。
    private var memberDocs: [DocumentRecord] {
        guard let memberFilterID else { return baseDocs }
        return baseDocs.filter { effectiveMemberID($0) == memberFilterID }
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
        for doc in memberDocs { counts[doc.typeId, default: 0] += 1 }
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
        var docs = memberDocs
        if onlyExpiring {
            // 只看即将到期：按到期日升序（已过期在最前）。
            docs = docs.filter { $0.isExpiringSoon }
                .sorted { ($0.expiryDate ?? .distantFuture) < ($1.expiryDate ?? .distantFuture) }
        }
        if let typeFilterID {
            docs = docs.filter { $0.typeId == typeFilterID }
        }
        let q = searchText.trimmingCharacters(in: .whitespaces)
        if !q.isEmpty {
            // 只搜 label + number 子串，ASCII 大小写不敏感（对齐 SQL LIKE）。
            let needle = Self.asciiLowercased(q)
            docs = docs.filter {
                Self.asciiLowercased($0.label).contains(needle)
                    || Self.asciiLowercased($0.number).contains(needle)
            }
        }
        return docs
    }

    /// 只折叠 ASCII A–Z，其余字符原样（LIKE 的大小写不敏感只及 ASCII）。
    private static func asciiLowercased(_ text: String) -> String {
        String(text.unicodeScalars.map { scalar in
            if scalar.value >= 65, scalar.value <= 90,
               let lowered = UnicodeScalar(scalar.value + 32) {
                return Character(lowered)
            }
            return Character(scalar)
        })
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

    /// 搜索已打开且未输入：点卡片/空白、右滑卡片都退出搜索且不展开。
    private var searchExitArmed: Bool {
        showSearch && searchText.trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// 是否有全页页面盖在首页上（详情/编辑/添加/设置走 EdgeSwipeDownPage
    /// 右滑返回；照片全屏查看有自己的拖动关闭，只借底层遮罩、不报进度）。
    private var pagePresented: Bool {
        showSettings || showAdd || editingDoc != nil || detailDocID != nil
            || viewerSelection != nil
    }

    /// 首页被盖住的程度：1=完全盖住（遮罩最暗），0=完全露出。
    /// 首页静止不位移，只变暗 maxDim 0.2；covered = 1 - 降下进度，
    /// 与手指严格同步。
    private var underlayCovered: CGFloat {
        guard pagePresented else { return 0 }
        return min(1, max(0, 1 - pageSwipeProgress))
    }

    var body: some View {
        GeometryReader { geo in
            let peek = peekHeight(for: geo.size.height)
            ZStack {
                // 背景平时不吃触摸；仅「搜索未输入」时接收空白处点按退出搜索，
                // 卡片在它之上、点卡走 handleTap，互不遮挡。
                background

                // 空白区域触摸层：纵向拖动带动卡堆轮播/橡皮筋，点按关左滑/退搜索。
                // 在卡片与顶底栏之下，空白处触摸落到这里，按钮与卡片不受影响。
                BlankTouchLayer(
                    onTap: { handleBlankTap() },
                    onPanChanged: { translation, velocity in
                        handleBlankPanChanged(translation: translation, velocity: velocity)
                    },
                    onPanEnded: { translation, velocity in
                        handleBlankPanEnded(translation: translation, velocity: velocity)
                    }
                )

                if let databaseError = store.databaseError {
                    // 库打开失败：明示错误，不呈「钱包还是空的」误导用户。
                    databaseErrorState(databaseError)
                } else if visibleDocs.isEmpty {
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
        // 底层遮罩：页面盖上来时首页保持静止、只变暗 0.2，页面降下时随
        // pageSwipeProgress 同步变亮，绝不横移。遮罩不吃触摸；页面呈现/关闭
        // 的 covered 变化用临界阻尼弹簧（response 0.35）淡入淡出，
        // 拖动中的进度变化由 EdgeSwipeDownPage 的事务驱动、不在此动画。
        .overlay {
            Color.black
                .opacity(0.2 * underlayCovered)
                .ignoresSafeArea()
                .allowsHitTesting(false)
        }
        .animation(.spring(response: 0.35, dampingFraction: 1.0), value: pagePresented)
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
        // 四个全页页面统一外包 EdgeSwipeDownPage：侧边右滑页面降下关闭，
        // 首页静止只变暗；sheet 下滑关闭仍保留（设置/详情没有关闭按钮，靠它兜底）。
        .sheet(isPresented: $showSettings) {
            EdgeSwipeDownPage(progress: $pageSwipeProgress,
                          onDismiss: { showSettings = false }) {
                SettingsView(store: store, lock: lock)
            }
        }
        .sheet(isPresented: $showAdd) {
            EdgeSwipeDownPage(progress: $pageSwipeProgress,
                          onDismiss: { showAdd = false }) {
                DocumentEditView(document: nil, store: store)
            }
        }
        .sheet(item: $editingDoc) { doc in
            EdgeSwipeDownPage(progress: $pageSwipeProgress,
                          onDismiss: { editingDoc = nil }) {
                DocumentEditView(document: doc, store: store)
            }
        }
        .sheet(item: Binding(
            get: { detailDocID.map { IdentifiedID(id: $0) } },
            set: { detailDocID = $0?.id }
        )) { item in
            EdgeSwipeDownPage(progress: $pageSwipeProgress,
                          onDismiss: { detailDocID = nil }) {
                NavigationStack {
                    DocumentDetailView(documentId: item.id, store: store)
                }
            }
        }
        .fullScreenCover(item: $viewerSelection) { selection in
            PhotoViewer(
                photos: store.photos(for: selection.docID),
                index: selection.index,
                store: store,
                // ID-1 四类裁剪框固定卡片比例（spec §4.2，与详情页同口径）。
                cropFixedAspect: ["id_card", "bank_card", "driver_license",
                                  "social_security"].contains(
                                    store.documents.first { $0.id == selection.docID }?.typeId ?? ""),
                // 首页入口无裁剪（spec §4.1，裁剪仅编辑页入口）。
                allowCrop: false
            ) {
                store.reload()
            }
        }
        .alert("删除「\(pendingDeleteDoc.map { Schemas.typeName($0.typeId, types: store.types) } ?? "")」？", isPresented: Binding(
            get: { pendingDeleteDoc != nil },
            set: { if !$0 { pendingDeleteDoc = nil } }
        ), presenting: pendingDeleteDoc) { doc in
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) {
                confirmDelete(doc)
            }
        } message: { doc in
            Text("删除后不会立即销毁，可在 30 天内在设置－最近删除中恢复。")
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

    /// 滚动偏移下限（<= 0）：末卡顶到堆顶，即轮播偏移 s = count-1。
    /// 对齐 Flutter：s 的合法区间恒为 [0, count-1]（与屏高无关），
    /// 每张卡的顶边都是吸附点；不再按「末卡底边停在底栏上方」自由滚动。
    /// height 参数保留给旧调用点，轮播模型下不再参与计算。
    private func minScrollOffset(height: CGFloat) -> CGFloat {
        let count = visibleDocs.count
        guard count > 1 else { return 0 }
        return -CGFloat(count - 1) * CardMetrics.peekHeight
    }

    private func clampStackScroll() {
        // 拖动中不夹：橡皮筋越界是合法的跟手状态，松手吸附自己收尾。
        guard expandedID == nil, lockedDragID == nil, viewportHeight > 0 else { return }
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
        var y = stackTopInset + CGFloat(index) * peek + stackScrollOffset
        // 左滑让位：当前卡保持自然层级不抬升，其下方卡堆整体下移，
        // 下移量随左滑进度（跟手/吸附同源于 swipeOffsets，动画同步），
        // 关闭左滑时进度归零、下方卡移回原位。
        if let reveal = swipeReveal, index > reveal.index {
            y += reveal.progress * swipeStackShift
        }
        return y
    }

    /// 正在左滑露按钮的卡（下标 + 0...1 进度）；无左滑时为 nil。
    /// 展开态不左滑（expand 已清 offsets），右滑退出搜索的正偏移不算。
    private var swipeReveal: (index: Int, progress: CGFloat)? {
        guard expandedID == nil else { return nil }
        for (index, doc) in visibleDocs.enumerated() {
            let offset = swipeOffsets[doc.id] ?? 0
            if offset < -0.5 {
                return (index, min(1, -offset / actionWidth))
            }
        }
        return nil
    }

    private func cardOpacity(doc: DocumentRecord) -> Double {
        guard let expandedID, doc.id != expandedID else { return 1 }
        let others = visibleDocs.filter { $0.id != expandedID }
        guard let otherIndex = others.firstIndex(where: { $0.id == doc.id }) else { return 0 }
        return otherIndex < 3 ? 1 : 0
    }

    private func cardZIndex(doc: DocumentRecord, index: Int) -> Double {
        if draggingID == doc.id || reorderSettleID == doc.id { return 150 }
        // 左滑卡抬到下方卡堆之上：让位动画进行中也不被下方卡叠住，
        // 被滑卡完整可见；仍低于展开（100）与排序（150）。
        if let reveal = swipeReveal, index == reveal.index { return 50 }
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

    /// 左滑渲染封顶：只露两个玻璃圆按钮（72pt）。跟手写入已 clamp，
    /// 但带回弹的弹簧吸附会冲过 -72 把卡甩出大半张，渲染层再封一次，
    /// 任何动画插值都不能越界；右滑搜索反馈的正偏移上限 32 不受影响。
    private func clampedSwipeOffset(_ doc: DocumentRecord) -> CGFloat {
        min(32, max(-actionWidth, swipeOffsets[doc.id] ?? 0))
    }

    private func cardOffset(doc: DocumentRecord, index: Int, peek: CGFloat) -> CGSize {
        if expandedID == doc.id {
            return CGSize(width: expandedDragOffset.width + clampedSwipeOffset(doc),
                          height: expandedDragOffset.height)
        }
        if draggingID == doc.id {
            // 被拖卡 1:1 跟手；顺序未改，槽位仍是起始槽。
            return CGSize(width: 0, height: reorderTranslation)
        }
        if reorderSettleID == doc.id {
            return CGSize(width: 0, height: reorderSettleOffset)
        }
        // 让位：拖动中位于起始槽与目标槽之间的卡整体移一槽，
        // 在目标槽留出空位；dragTargetIndex 变化由弹簧动画驱动平滑移开。
        var yieldShift: CGFloat = 0
        if draggingID != nil {
            if dragStartIndex < index, index <= dragTargetIndex {
                yieldShift = -peek
            } else if dragTargetIndex <= index, index < dragStartIndex {
                yieldShift = peek
            }
        }
        return CGSize(width: clampedSwipeOffset(doc), height: yieldShift)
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
                .allowsHitTesting(openSwipeID == doc.id)

            // 卡面 + UIKit 触摸层为一体（zIndex 1），offset 一起移动：
            // 左滑打开后触摸层随卡左移，露出的操作按钮区域不被触摸层覆盖、可点。
            ZStack {
                DocumentCardView(
                    document: doc,
                    typeName: Schemas.typeName(doc.typeId, types: store.types),
                    isDragging: draggingID == doc.id || reorderSettleID == doc.id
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
                    onLongPressEnded: { handleLongPressEnded(doc: doc) },
                    onLongPressCancelled: { handleLongPressCancelled(doc: doc) }
                )
            }
            .zIndex(1)
            .offset(cardOffset(doc: doc, index: index, peek: peek))
        }
        .frame(width: size.width - CardMetrics.horizontalInset * 2, height: CardMetrics.height)
        .position(x: size.width / 2, y: y + CardMetrics.height / 2)
        .opacity(cardOpacity(doc: doc))
        .animation(spring, value: expandedID)
        .zIndex(cardZIndex(doc: doc, index: index))
        .allowsHitTesting(cardOpacity(doc: doc) > 0)
    }

    /// 左滑操作：卡片右侧上下两个玻璃圆圈（上删除、下隐藏），
    /// 玻璃效果与顶栏一致（ultraThinMaterial + 白色渐变描边 + 顶部高光）。
    private func swipeActions(doc: DocumentRecord) -> some View {
        VStack(spacing: 14) {
            swipeCircleButton(title: "删除", symbol: "trash",
                              tint: Color(hex: 0xDC2626)) {
                // 删除先确认框，确认后才软删除（见 confirmDelete）。
                pendingDeleteDoc = doc
            }
            swipeCircleButton(title: "隐藏", symbol: "eye.slash",
                              tint: .primary) {
                store.setHidden(id: doc.id, hidden: true)
                closeSwipe()
                showToast("已隐藏，可在设置－已隐藏中恢复")
            }
        }
        .frame(width: actionWidth, height: CardMetrics.height)
    }

    private func swipeCircleButton(title: String, symbol: String,
                                   tint: Color,
                                   action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: symbol)
                    .font(.system(size: 19, weight: .medium))
                Text(title)
                    .font(.system(size: 11, weight: .medium))
            }
            .foregroundStyle(tint)
            .frame(width: 62, height: 62)
            .background(.ultraThinMaterial, in: Circle())
            .overlay {
                Circle()
                    .strokeBorder(
                        LinearGradient(
                            colors: [Color.white.opacity(0.85),
                                     Color.white.opacity(0.25)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing),
                        lineWidth: 1)
            }
            .overlay(alignment: .top) {
                Circle()
                    .fill(LinearGradient(
                        colors: [Color.white.opacity(0.35),
                                 Color.white.opacity(0)],
                        startPoint: .top, endPoint: .bottom))
                    .frame(height: 24)
                    .padding(.horizontal, 12)
                    .allowsHitTesting(false)
            }
            .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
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
            // 方向锁定不能在 pan 刚 began（位移 1~2pt）就定：初始抖动
            // 常带纵向分量，单卡时误锁纵向轮播，左滑全程被吞（build105
            // 真机左滑没效果）。等位移过 12pt 且一轴明显占优（>1.15 倍）
            // 或任一轴过 28pt 再锁定，锁定前不移动卡片。
            let ax = abs(translation.width)
            let ay = abs(translation.height)
            guard max(ax, ay) >= 12 else { return }
            if expandedID == doc.id {
                lockedAxis = .horizontal
            } else {
                guard max(ax, ay) >= 28 || max(ax, ay) > min(ax, ay) * 1.15 else { return }
                lockedAxis = ax > ay ? .horizontal : .vertical
            }
            lockedDragID = doc.id
            if lockedAxis == .vertical {
                // 轮播拖动以锁定瞬间的位置为起点（单位：张），之后按
                // 累计位移 1:1 换算，与 Flutter _dragStartOffset 同义。
                carouselDragStartPosition = -stackScrollOffset / CardMetrics.peekHeight
                carouselDragStartTranslationY = translation.height
                if openSwipeID != nil {
                    closeSwipe(animated: false)
                }
            }
        }
        guard lockedDragID == doc.id, let axis = lockedAxis else { return }
        suppressTap(for: doc, seconds: 0.4)

        if expandedID == doc.id {
            // 展开态左滑露删除/隐藏，与上滑/右滑收起互斥：
            // 横向左移占优即锁定左滑模式，本次拖动不再收起。
            if !expandedSwipeActive, openSwipeID != doc.id,
               translation.width < -12,
               abs(translation.width) > abs(translation.height) {
                expandedSwipeActive = true
                expandedDragOffset = .zero
            }
            if expandedSwipeActive || openSwipeID == doc.id {
                let base: CGFloat = openSwipeID == doc.id ? -actionWidth : 0
                swipeOffsets[doc.id] = min(0, max(-actionWidth, base + translation.width))
            } else {
                let x = min(130, max(0, translation.width) * 0.72)
                let y = max(-95, min(0, translation.height) * 0.55)
                expandedDragOffset = CGSize(width: x, height: y)
            }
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
            applyCarouselDrag(translationY: translation.height)
        }
    }

    private func handlePanEnded(doc: DocumentRecord, translation: CGSize,
                                velocity: CGSize, size: CGSize) {
        guard lockedDragID == doc.id, let axis = lockedAxis else { return }
        lockedDragID = nil
        lockedAxis = nil
        let carouselStart = carouselDragStartPosition
        carouselDragStartPosition = nil
        suppressTap(for: doc, seconds: 0.3)
        // 预测终点：当前位置 + 速度×0.22s，代替 SwiftUI predictedEndTranslation。
        let predicted = CGSize(
            width: translation.width + velocity.width * 0.22,
            height: translation.height + velocity.height * 0.22
        )

        if expandedID == doc.id, expandedSwipeActive || openSwipeID == doc.id {
            // 展开态左滑松手吸附开/关，不收起面板。
            expandedSwipeActive = false
            let current = swipeOffsets[doc.id] ?? 0
            let predictedOffset = current + (predicted.width - translation.width)
            withAnimation(swipeSpring) {
                if current < -actionWidth / 2 || predictedOffset < -(actionWidth - 10) {
                    openSwipeID = doc.id
                    swipeOffsets[doc.id] = -actionWidth
                } else {
                    if openSwipeID == doc.id { openSwipeID = nil }
                    swipeOffsets[doc.id] = 0
                }
            }
        } else if expandedID == doc.id {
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
                withAnimation(swipeSpring) { swipeOffsets[doc.id] = 0 }
                exitSearch()
                return
            }
            let current = swipeOffsets[doc.id] ?? 0
            let predictedOffset = current + (predicted.width - translation.width)
            withAnimation(swipeSpring) {
                if current < -actionWidth / 2 || predictedOffset < -(actionWidth - 10) {
                    openSwipeID = doc.id
                    swipeOffsets[doc.id] = -actionWidth
                } else {
                    if openSwipeID == doc.id { openSwipeID = nil }
                    swipeOffsets[doc.id] = 0
                }
            }
        } else if expandedID == nil, axis == .vertical {
            snapCarousel(translationY: translation.height - carouselDragStartTranslationY,
                         velocityY: velocity.height,
                         dragStartPosition: carouselStart)
        }
    }

    /// 长按排序（UIKit UILongPressGestureRecognizer，0.35s/容差 12pt）：
    /// began 即进入排序并挡下 pan/tap；快速点按/左滑时识别器自行失败，不抑制点按。
    private func handleLongPressBegan(doc: DocumentRecord, index: Int) {
        guard expandedID == nil, openSwipeID == nil,
              draggingID == nil, lockedDragID == nil else { return }
        draggingID = doc.id
        dragStartIndex = index
        dragTargetIndex = index
        reorderTranslation = 0
        reorderSettleID = nil
        reorderSettleOffset = 0
        suppressTap(for: doc, seconds: 0.4)
        haptic(.medium)
    }

    private func handleLongPressChanged(doc: DocumentRecord, translation: CGSize, peek: CGFloat) {
        guard draggingID == doc.id else { return }
        suppressTap(for: doc, seconds: 0.4)
        let minTranslation = -CGFloat(dragStartIndex) * peek
        let maxTranslation = CGFloat(visibleDocs.count - 1 - dragStartIndex) * peek
        // 跟手位移无动画逐帧更新；目标槽变化才单独弹簧驱动其他卡让位，
        // 两者分事务，被拖卡不被让位弹簧拖尾。
        var transaction = Transaction()
        transaction.animation = nil
        withTransaction(transaction) {
            reorderTranslation = min(maxTranslation, max(minTranslation, translation.height))
        }
        let rawTarget = CGFloat(dragStartIndex) + reorderTranslation / peek
        let target = min(visibleDocs.count - 1, max(0, Int(rawTarget.rounded())))
        if target != dragTargetIndex {
            withAnimation(spring) { dragTargetIndex = target }
            haptic(.light)
        }
    }

    private func handleLongPressEnded(doc: DocumentRecord) {
        guard draggingID == doc.id else { return }
        // 落位：其他卡已让位到最终槽，顺序变更后它们的槽位与让位后
        // 视觉位置一致、不动；被拖卡用残余偏移抵消槽位跳变，
        // 落位帧视觉位置与松手帧完全一致，再弹簧滑入空位，无闪入。
        let residual = reorderTranslation
            - CGFloat(dragTargetIndex - dragStartIndex) * CardMetrics.peekHeight
        var transaction = Transaction()
        transaction.animation = nil
        withTransaction(transaction) {
            commitReorder(doc: doc)
            draggingID = nil
            reorderTranslation = 0
            dragTargetIndex = dragStartIndex
            reorderSettleID = doc.id
            reorderSettleOffset = residual
        }
        withAnimation(spring) { reorderSettleOffset = 0 }
        // 写全量顺序而非可见子集：commitReorder 已在 store.documents
        // 全量数组里落位，把全部 id 依次写 sort_order，筛选下排序不冲全局。
        store.reorder(ids: store.documents.map(\.id))
        suppressTap(for: doc, seconds: 0.3)
        haptic(.light)
    }

    /// 长按已被横向 pan 抢占取消（慢速左滑先触发长按、后横移）：
    /// 清排序态，让左滑接管，不写顺序、不抑制点按过久。
    private func handleLongPressCancelled(doc: DocumentRecord) {
        guard draggingID == doc.id else { return }
        // 取消不落位：被拖卡与让位卡一起弹簧回原槽。
        withAnimation(spring) {
            draggingID = nil
            reorderTranslation = 0
            dragTargetIndex = dragStartIndex
        }
    }

    // MARK: - 空白区域手势

    private func handleBlankTap() {
        if openSwipeID != nil {
            closeSwipe()
            return
        }
        if searchExitArmed { exitSearch() }
    }

    private func handleBlankPanChanged(translation: CGSize, velocity: CGSize) {
        guard draggingID == nil else { return }
        if expandedID != nil {
            // 展开态空白上滑收起，下滑/横滑不处理（面板内滚动优先）。
            if translation.height < -70 { collapse() }
            return
        }
        if lockedDragID == nil {
            guard abs(translation.height) >= 12,
                  abs(translation.height) > abs(translation.width) else { return }
            lockedDragID = "__blank__"
            lockedAxis = .vertical
            carouselDragStartPosition = -stackScrollOffset / CardMetrics.peekHeight
            carouselDragStartTranslationY = translation.height
            if openSwipeID != nil { closeSwipe(animated: false) }
        }
        guard lockedDragID == "__blank__" else { return }
        applyCarouselDrag(translationY: translation.height)
    }

    private func handleBlankPanEnded(translation: CGSize, velocity: CGSize) {
        guard lockedDragID == "__blank__" else { return }
        lockedDragID = nil
        lockedAxis = nil
        let start = carouselDragStartPosition
        carouselDragStartPosition = nil
        snapCarousel(translationY: translation.height - carouselDragStartTranslationY,
                     velocityY: velocity.height,
                     dragStartPosition: start)
    }

    /// 轮播跟手（对齐 Flutter _onVerticalDragUpdate）：上滑 dy 为负 →
    /// 下一张顶上来，s 增大，1:1 跟手（间距恒为 peek、卡堆刚性平移）；
    /// 越过 [0, count-1] 的部分走橡皮筋（常数 0.55、维度 1 张，
    /// 视觉越界渐近 1 张=56pt，阻力渐增而非硬停）。
    private func applyCarouselDrag(translationY: CGFloat) {
        let peek = CardMetrics.peekHeight
        let start = carouselDragStartPosition ?? (-stackScrollOffset / peek)
        let preRubberband = start - (translationY - carouselDragStartTranslationY) / peek
        let maxPosition = CGFloat(max(0, visibleDocs.count - 1))
        var position = preRubberband
        if position < 0 {
            position = -WalletCarousel.rubberband(overshoot: -position, dimension: 1)
        } else if position > maxPosition {
            position = maxPosition
                + WalletCarousel.rubberband(overshoot: position - maxPosition, dimension: 1)
        }
        // 跟手更新必须无动画：上一轮吸附弹簧未结束就再次抓堆时，
        // 若沿用弹簧事务，逐帧偏移会被弹簧拖尾，卡面标题重影、
        // 卡堆像被压扁，松手才恢复。禁用动画后整堆刚性平移。
        var transaction = Transaction()
        transaction.animation = nil
        withTransaction(transaction) {
            stackScrollOffset = -position * peek
        }
    }

    /// 松手吸附（对齐 Flutter _onVerticalDragEnd 轮播分支）：按释放速度
    /// 动量投射（衰减率 0.99）就近吸附到整张卡；吸附弹簧 response 0.35 /
    /// 阻尼 0.8，初速度继承手指速度（橡皮筋区按斜率衰减、限幅 ±2.7 张/秒）。
    /// 顶上换了张卡时给一次 selection 触感（换挡感）。
    /// 取消手势时 CardTouchLayer 以速度 0 回调到这里，吸附到最近一张。
    private func snapCarousel(translationY: CGFloat, velocityY: CGFloat,
                              dragStartPosition: CGFloat?) {
        let peek = CardMetrics.peekHeight
        let count = visibleDocs.count
        let position = -stackScrollOffset / peek
        let targetIndex = WalletCarousel.snapIndex(
            position: position,
            velocityPxPerSecond: velocityY,
            peekHeight: peek,
            count: count
        )
        if targetIndex != Int(position.rounded()) {
            UISelectionFeedbackGenerator().selectionChanged()
        }
        let preRubberband = (dragStartPosition ?? position) - translationY / peek
        let velocityUnits = WalletCarousel.clampSpringVelocity(
            WalletCarousel.releaseVelocityUnits(
                velocityPxPerSecond: velocityY,
                peekHeight: peek,
                preRubberband: preRubberband,
                maxIndex: CGFloat(max(0, count - 1))
            )
        )
        // 偏移的视觉速度（pt/秒）：s 增大 = 偏移减小，故取负。
        let offsetVelocity = -velocityUnits * peek
        let target = -CGFloat(targetIndex) * peek
        withAnimation(WalletCarousel.springAnimation(
            velocity: offsetVelocity,
            travel: target - stackScrollOffset
        )) {
            stackScrollOffset = target
        }
    }

    /// 松手落位：在 store.documents 全量数组里把被拖卡移到目标可见槽，
    /// 拖动中不调用（让位只靠 cardOffset 偏移，顺序不动）。
    private func commitReorder(doc: DocumentRecord) {
        let visible = visibleDocs
        let currentVisible = dragStartIndex
        let targetVisible = dragTargetIndex
        guard visible.indices.contains(targetVisible),
              targetVisible != currentVisible else { return }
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
        store.documents = docs
    }

    // MARK: - State transitions

    private func expand(doc: DocumentRecord) {
        withAnimation(spring) {
            expandedID = doc.id
            openSwipeID = nil
            swipeOffsets = [:]
            expandedDragOffset = .zero
            expandedSwipeActive = false
            draggingID = nil
            reorderTranslation = 0
            dragTargetIndex = dragStartIndex
            reorderSettleID = nil
            reorderSettleOffset = 0
            lockedDragID = nil
            lockedAxis = nil
            carouselDragStartPosition = nil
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
            dragTargetIndex = dragStartIndex
            reorderSettleID = nil
            reorderSettleOffset = 0
            lockedDragID = nil
            lockedAxis = nil
            carouselDragStartPosition = nil
        }
        haptic(.light)
    }

    private func closeSwipe(animated: Bool = true) {
        if animated {
            withAnimation(swipeSpring) {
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
        // 选类型或「全部」都取消只看即将到期（与 Flutter 一致）。
        typeFilterID = typeID
        onlyExpiring = false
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
        .allowsHitTesting(false)
    }

    /// 顶栏：左成员胶囊（人物图标 + 成员名，未筛选「证件夹夹」）；
    /// 右类型筛选胶囊（分类图标 + 类型名，未筛选「全部」，0 张类型不进
    /// 菜单、菜单项带张数）挨着设置齿轮。展开态顶栏不变，收起走面板
    /// 右上「收起」；筛选点选会收起展开（见 resetStackForFilterChange）。
    private var topBar: some View {
        HStack(spacing: 8) {
            memberMenu

            Spacer(minLength: 4)

            typeMenu

            Button {
                showSettings = true
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 19, weight: .medium))
                    .frame(width: 56, height: 56)
                    .glassCapsule()
            }
            .foregroundStyle(.primary)
            .accessibilityLabel("设置")
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    private var memberCapsuleText: String {
        if let memberFilterID,
           let member = store.members.first(where: { $0.id == memberFilterID }) {
            return member.name
        }
        return "证件夹夹"
    }

    /// 成员菜单：证件夹夹（副标题「全部成员」）→ 各成员（主成员带
    /// 「主成员」徽标胶囊）→ 添加成员；不显示张数，选中加粗 + 对勾。
    private var memberMenu: some View {
        Menu {
            Button {
                selectMember(nil)
            } label: {
                HStack(spacing: 6) {
                    if memberFilterID == nil {
                        Image(systemName: "checkmark")
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text("证件夹夹")
                            .fontWeight(memberFilterID == nil ? .bold : .regular)
                        Text("全部成员")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            ForEach(store.members) { member in
                Button {
                    selectMember(member.id)
                } label: {
                    HStack(spacing: 6) {
                        if memberFilterID == member.id {
                            Image(systemName: "checkmark")
                        }
                        Text(member.name)
                            .fontWeight(memberFilterID == member.id ? .bold : .regular)
                        if member.isPrimary {
                            Text("主成员")
                                .font(.caption2)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.secondary.opacity(0.18), in: Capsule())
                        }
                    }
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
                Image(systemName: "person.crop.circle")
                    .font(.system(size: 16, weight: .medium))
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
        .accessibilityLabel("选择成员，当前\(memberCapsuleText)")
    }

    private var typeCapsuleText: String {
        if let typeFilterID {
            return Schemas.typeName(typeFilterID, types: store.types)
        }
        return "全部"
    }

    /// 类型菜单：「全部」→ 当前成员筛选下有证件的类型，每项副标题
    /// 「{n} 张」（按成员筛选计数）；选中加粗 + 对勾。选任一项都会
    /// 取消只看即将到期（见 selectType）。
    private var typeMenu: some View {
        Menu {
            Button {
                selectType(nil)
            } label: {
                HStack(spacing: 6) {
                    if typeFilterID == nil {
                        Image(systemName: "checkmark")
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text("全部")
                            .fontWeight(typeFilterID == nil ? .bold : .regular)
                        Text("\(memberDocs.count) 张")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            ForEach(typeFilterOptions) { option in
                Button {
                    selectType(option.id)
                } label: {
                    HStack(spacing: 6) {
                        if typeFilterID == option.id {
                            Image(systemName: "checkmark")
                        }
                        VStack(alignment: .leading, spacing: 1) {
                            Text(option.name)
                                .fontWeight(typeFilterID == option.id ? .bold : .regular)
                            Text("\(option.count) 张")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "square.grid.2x2")
                    .font(.system(size: 14, weight: .medium))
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
        .accessibilityLabel("筛选类型，当前\(typeCapsuleText)")
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("搜索证件或号码", text: $searchText)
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

    /// 到期横幅：文案「{n} 张证件即将到期」，n 为全库即将到期数
    /// （不按成员筛选，与 Flutter 一致）；点按进只看模式并清除类型
    /// 筛选（成员筛选保留），文案变「正在只看…」，再点恢复全部。
    private var expiryBanner: some View {
        Button {
            if onlyExpiring {
                onlyExpiring = false
            } else {
                onlyExpiring = true
                typeFilterID = nil
            }
            stackScrollOffset = 0
            closeSwipe(animated: false)
            haptic(.light)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: onlyExpiring ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                    .foregroundStyle(.orange)
                Text(onlyExpiring
                     ? "正在只看即将到期的证件，点一下恢复全部"
                     : "\(expiringDocs.count) 张证件即将到期")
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
        .accessibilityLabel(onlyExpiring ? "正在只看即将到期的证件，点一下恢复全部" : "\(expiringDocs.count) 张证件即将到期，点按只看")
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
                    // 搜索已打开时点底栏搜索钮只聚焦，不关闭。
                    searchFocused = true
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
        // 只为实际露边的卡预留高度（最多 3 张）：卡少时面板拉高
        // 用满下方空白，不再留大片空区（build107 预览区太小）。
        let edgeCount = min(3, max(0, visibleDocs.count - 1))
        let bottomStackTop = size.height - bottomReserved
            - CardMetrics.expandedEdgeHeight * CGFloat(edgeCount)
        let panelHeight = max(160, bottomStackTop - 12 - panelTop)
        let parallax = CGSize(
            width: expandedDragOffset.width * 0.35,
            height: expandedDragOffset.height * 0.25
        )
        let rows = panelRows(doc: doc)
        let photos = store.photos(for: doc.id)
        return VStack(spacing: 0) {
            // 面板头：类型名标题 + 右上「收起」（对齐 Flutter 展开面板）。
            HStack(spacing: 8) {
                Text(Schemas.typeName(doc.typeId, types: store.types))
                    .font(.system(size: 17, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 8)
                Button("收起") { collapse() }
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(height: 34)
                    .contentShape(Rectangle())
            }
            .padding(.horizontal, 18)
            .padding(.top, 12)
            .padding(.bottom, 4)

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if !photos.isEmpty {
                        photoStrip(doc: doc, photos: photos, panelWidth: size.width - 32)
                    } else {
                        Button {
                            editingDoc = doc
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "photo.badge.plus")
                                Text("暂无照片，点这里添加并识别")
                                    .font(.system(size: 14))
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(.secondary)
                            }
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 14)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    Divider()
                    ForEach(rows) { row in
                        panelRowView(row)
                        Divider()
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 8)
            }

            HStack(spacing: 10) {
                Button("复制信息") {
                    // 全部为空不复制、无提示；成功提示「已复制」。
                    let text = copyKeyInfoText(for: doc)
                    guard !text.isEmpty else { return }
                    UIPasteboard.general.string = text
                    showToast("已复制")
                }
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
                    .background(Color(hex: 0xEEF1F6))
                    .foregroundStyle(.primary)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

                Button("查看详情") { detailDocID = doc.id }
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
        .transition(.opacity.combined(with: .move(edge: .bottom)).combined(with: .scale(scale: 0.97, anchor: .top)))
    }

    /// 照片横滑条带：每页两张并排、等比缩放不裁切；只有 1 张时居中；
    /// 底部圆点 +「1–2 / 4」编号；点照片全屏查看（复用 PhotoViewer）。
    private func photoStrip(doc: DocumentRecord, photos: [DocPhoto], panelWidth: CGFloat) -> some View {
        let contentWidth = panelWidth - 36
        let cellWidth = (contentWidth - 10) / 2
        // 照片等比再缩小一点：显示尺寸 0.88 倍，格子占位不变、居中留白。
        let photoWidth = cellWidth * 0.88
        let cellHeight = min(132, cellWidth * 0.78)
        let photoHeight = cellHeight * 0.88
        let pageCount = (photos.count + 1) / 2
        // 照片被删到当前页不存在时夹回最后一页，避免 TabView 空白。
        let pageBinding = Binding(
            get: { min(photoPage, pageCount - 1) },
            set: { photoPage = $0 }
        )
        let currentPage = pageBinding.wrappedValue
        let rangeStart = currentPage * 2 + 1
        let rangeEnd = min(rangeStart + 1, photos.count)
        let rangeText = rangeStart == rangeEnd
            ? "\(rangeStart) / \(photos.count)"
            : "\(rangeStart)–\(rangeEnd) / \(photos.count)"
        return VStack(spacing: 8) {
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
                                      width: photoWidth, height: photoHeight)
                                .frame(width: cellWidth, height: cellHeight)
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

            // 底部圆点指示 +「1–2 / 4」式编号（单页也显示）。
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    ForEach(0..<pageCount, id: \.self) { page in
                        Circle()
                            .fill(page == currentPage
                                  ? Color.primary.opacity(0.75)
                                  : Color.primary.opacity(0.22))
                            .frame(width: 7, height: 7)
                    }
                }
                Text(rangeText)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            .accessibilityLabel("照片\(rangeText)")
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
                    .accessibilityLabel(eyeAccessibilityLabel(row))
                }
                if !row.copyValue.isEmpty {
                    Button {
                        UIPasteboard.general.string = row.copyValue
                        showToast("已复制")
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

    /// 眼睛 tooltip 文案：号码「显示号码/隐藏号码」，安全码同理。
    private func eyeAccessibilityLabel(_ row: PanelRow) -> String {
        let name = row.eye == .number ? "号码" : row.label
        return eyeIsOpen(row.eye) ? "隐藏\(name)" : "显示\(name)"
    }

    private func eyeIsOpen(_ eye: PanelEye) -> Bool {
        switch eye {
        case .number: return showNumber
        case .securityCode: return showSecurityCode
        case .none: return false
        }
    }

    /// 面板字段橙标：出生/性别先与身份证号（驾驶证证号）内嵌信息
    /// 交叉校验，命中优先于格式校验（与详情页同口径，规则在
    /// Validators.crossIssue；号码本身不通过时不叠加误报）。
    private func panelIssue(doc: DocumentRecord, key: String, value: String) -> String? {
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

    /// 展开面板字段列表，与详情页完全一致（规格 §3.2），区别仅期限行
    /// 不标红、无到期状态小字：主姓名（有值才显示，自定义类型无主
    /// 姓名行、姓名走结构化字段）→ 证件号码（恒显示，空「未填写」且
    /// 无眼睛/复制）→ 期限（恒显示，签发—到期范围，签发取 issueDate、
    /// 老记录从期限文本取起始日兜底，两边都缺「未填写」且无复制）→
    /// 其余结构化字段（去重核心覆盖键与主姓名、通用号码与核心号码
    /// 同值去重，只显示有值的）→ schema 外遗留字段以 key 为标签追加
    /// → 备注。
    private func panelRows(doc: DocumentRecord) -> [PanelRow] {
        var rows: [PanelRow] = []
        let schema = Schemas.fields(for: doc.typeId)
        let covered = Schemas.coreCoveredKeys(for: doc.typeId)
        let primaryKey = Schemas.isBuiltin(doc.typeId)
            ? Schemas.primaryNameKey(for: doc.typeId) : nil
        if let primaryKey,
           let def = schema.first(where: { $0.key == primaryKey }) {
            let name = doc.fields[primaryKey] ?? ""
            rows.append(PanelRow(id: primaryKey, label: def.label,
                                 value: name.isEmpty ? "未填写" : name,
                                 copyValue: name,
                                 issue: panelIssue(doc: doc, key: primaryKey, value: name)))
        }
        // 所属成员不在展开面板展示（用户 2026-12-23），详情页可见。
        if let days = doc.daysUntilExpiry {
            let expiryText = days < 0 ? "已过期 \(-days) 天"
                : (days == 0 ? "今天到期" : "还有 \(days) 天到期")
            rows.append(PanelRow(id: "core_expiry_status", label: "到期状态",
                                 value: expiryText, copyValue: expiryText,
                                 issue: days <= 30 ? expiryText : nil))
        }
        let numberKey = Schemas.numberKey(for: doc.typeId) ?? "number"
        let hasNumber = !doc.number
            .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        rows.append(PanelRow(
            id: "core_number",
            label: "证件号码",
            value: hasNumber
                ? (showNumber ? doc.number : maskNumber(doc.number))
                : "未填写",
            copyValue: hasNumber ? doc.number : "",
            eye: hasNumber ? .number : .none,
            issue: hasNumber
                ? Validators.issue(typeId: doc.typeId, key: numberKey, value: doc.number)
                : nil
        ))
        let periodText = Schemas.periodKey(for: doc.typeId)
            .flatMap { doc.fields[$0] }
        let periodStart = validityStartOf(issueDate: doc.issueDate, periodText: periodText)
        let periodShown: String
        if let periodText, periodText.contains("长期"), doc.expiryDate == nil {
            periodShown = periodStart.map { "\(formatDateCN($0)) — 长期" } ?? "长期"
        } else {
            periodShown = formatPeriodRange(start: periodStart, end: doc.expiryDate)
        }
        rows.append(PanelRow(
            id: "core_period",
            label: doc.typeId == "insurance" ? "保险期" : "有效期限",
            value: periodShown,
            // 两边都缺（显示「未填写」）无复制按钮。
            copyValue: periodShown == "未填写" ? "" : periodShown
        ))
        for def in schema {
            if covered.contains(def.key) { continue }
            if def.key == primaryKey { continue }
            let value = doc.fields[def.key] ?? ""
            if value.isEmpty { continue }
            if def.key == "number", value == doc.number { continue }
            let isSecurityCode = def.key == "security_code"
            let shown = value.isEmpty ? "未填写"
                : (isSecurityCode && !showSecurityCode
                    ? String(repeating: "•", count: value.count)
                    : displayFieldValue(kind: def.kind, value: value))
            rows.append(PanelRow(id: def.key, label: def.label, value: shown,
                                 copyValue: value.isEmpty ? "" : (isSecurityCode ? value : shown),
                                 eye: isSecurityCode && !value.isEmpty ? .securityCode : .none,
                                 issue: panelIssue(doc: doc, key: def.key, value: value)))
        }
        let knownKeys = Set(schema.map(\.key))
        for key in doc.fields.keys.filter({ !knownKeys.contains($0) }).sorted() {
            guard let value = doc.fields[key], !value.isEmpty else { continue }
            rows.append(PanelRow(id: "legacy_\(key)", label: key, value: value,
                                 copyValue: value,
                                 issue: panelIssue(doc: doc, key: key, value: value)))
        }
        if !doc.notes.isEmpty {
            rows.append(PanelRow(id: "notes", label: "备注",
                                 value: doc.notes, copyValue: doc.notes))
        }
        let photoCount = store.photos(for: doc.id).count
        rows.append(PanelRow(id: "core_photos", label: "证件照片",
                             value: photoCount > 0 ? "\(photoCount) 张" : "暂无",
                             copyValue: ""))
        if let pdfPath = doc.sourcePdfPath, !pdfPath.isEmpty {
            rows.append(PanelRow(id: "core_pdf", label: "原 PDF",
                                 value: "已保存，点查看详情打开", copyValue: ""))
        }
        return rows
    }

    /// 空状态两套（对齐 Flutter）：搜索/只看到期无结果用「没有找到
    /// 相关证件」套；其余（含成员/类型筛选无结果）用「钱包还是空的」套。
    /// 数据库打开失败提示（store.databaseError）：数据未被删除，
    /// 引导重启/备份导入恢复，与设置页同文案来源。
    private func databaseErrorState(_ message: String) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 40))
                .foregroundStyle(.orange)
            Text("证件数据打开失败")
                .font(.system(size: 17, weight: .semibold))
            Text(message)
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 32)
    }

    private var emptyState: some View {
        let noResult = !searchText.trimmingCharacters(in: .whitespaces).isEmpty
            || onlyExpiring
        return VStack(spacing: 16) {
            Image(systemName: "tray")
                .font(.system(size: 40))
                .foregroundStyle(.secondary)
            Text(noResult ? "没有找到相关证件" : "钱包还是空的")
                .font(.system(size: 17, weight: .semibold))
            Text(noResult ? "换个条件试试" : "点左下角 + 添加你的第一张证件")
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 32)
    }

    /// 删除后 2 秒提示条：无撤销按钮，点提示本身立即消失
    /// （恢复入口在设置-最近删除，确认框里已说明）。
    private func deletedToast(_ doc: DocumentRecord) -> some View {
        _ = doc
        return Button {
            withAnimation(spring) { removedDoc = nil }
        } label: {
            HStack(spacing: 10) {
                Text("已移入最近删除，30 天内可在设置里恢复")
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
        .accessibilityLabel("已移入最近删除，30 天内可在设置里恢复，点按关闭提示")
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
    var onLongPressCancelled: () -> Void = {}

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
        private var onLongPressCancelled: () -> Void = {}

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
            longPress.allowableMovement = 8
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
            onLongPressCancelled = layer.onLongPressCancelled
            panRecognizer?.isEnabled = layer.panEnabled
            longPressRecognizer?.isEnabled = layer.longPressEnabled
        }

        // MARK: UIGestureRecognizerDelegate

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            if recognizer === panRecognizer {
                if longPressActive {
                    // 慢速左滑：手指先静止触发长按、再横移。横向明显占优时
                    // 取消长按排序、让 pan 接管左滑，否则单卡左滑全程被吞。
                    let t = panRecognizer?.translation(in: nil) ?? .zero
                    if abs(t.x) > 8, abs(t.x) > abs(t.y) {
                        longPressActive = false
                        longPressStartLocation = nil
                        if let lp = longPressRecognizer {
                            lp.isEnabled = false
                            lp.isEnabled = true
                        }
                        onLongPressCancelled()
                        return true
                    }
                    return false
                }
                return true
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


/// 首页空白区域触摸层：只认纵向 pan（带动卡堆轮播）与点按。
/// 铺满全屏但位于卡片/面板/顶底栏之下，空白处触摸才落到这里；
/// 横向拖动不开始（shouldBegin 方向判定），不抢卡片左滑与按钮。
struct BlankTouchLayer: UIViewRepresentable {
    var onTap: () -> Void
    var onPanChanged: (CGSize, CGSize) -> Void
    var onPanEnded: (CGSize, CGSize) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = true
        context.coordinator.attach(to: view)
        context.coordinator.update(from: self)
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.update(from: self)
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        private var onTap: () -> Void = {}
        private var onPanChanged: (CGSize, CGSize) -> Void = { _, _ in }
        private var onPanEnded: (CGSize, CGSize) -> Void = { _, _ in }
        private weak var panRecognizer: UIPanGestureRecognizer?
        private var panActive = false

        func attach(to view: UIView) {
            let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap))
            tap.delegate = self
            tap.cancelsTouchesInView = false
            view.addGestureRecognizer(tap)
            let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
            pan.delegate = self
            pan.maximumNumberOfTouches = 1
            view.addGestureRecognizer(pan)
            panRecognizer = pan
        }

        func update(from layer: BlankTouchLayer) {
            onTap = layer.onTap
            onPanChanged = layer.onPanChanged
            onPanEnded = layer.onPanEnded
        }

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            if recognizer === panRecognizer {
                let v = panRecognizer?.velocity(in: nil) ?? .zero
                let t = panRecognizer?.translation(in: nil) ?? .zero
                // 纵向占优才开始；横向空白拖动不处理。
                return abs(v.y) >= abs(v.x) || abs(t.y) > abs(t.x)
            }
            return !panActive
        }

        @objc private func handleTap() {
            guard !panActive else { return }
            onTap()
        }

        @objc private func handlePan(_ recognizer: UIPanGestureRecognizer) {
            let t = recognizer.translation(in: nil)
            let v = recognizer.velocity(in: nil)
            let size = CGSize(width: t.x, height: t.y)
            let vel = CGSize(width: v.x, height: v.y)
            switch recognizer.state {
            case .began:
                panActive = true
                onPanChanged(size, vel)
            case .changed:
                onPanChanged(size, vel)
            case .ended:
                panActive = false
                onPanEnded(size, vel)
            case .cancelled, .failed:
                panActive = false
                onPanEnded(size, .zero)
            default:
                break
            }
        }
    }
}

// MARK: - Wallet 轮播参数（对齐 Flutter wallet_stack.dart / apple_design.dart）

/// 卡堆轮播的纯函数参数层，与 Flutter 版逐项同名同义，便于对照测试：
/// - peek 56 恒定、卡堆刚性平移（间距不呼吸，v1.0.26 抖动根因）；
/// - 吸附：动量投射衰减率 0.99（0.998 是长列表手感，轮播一次只走一两张）；
/// - 橡皮筋常数 0.55、维度 1 张；
/// - 吸附弹簧 response 0.35 / 阻尼比 0.8，松手速度限幅 ±2.7 张/秒，
///   橡皮筋区按斜率 0.55/(1+0.55×越界量)² 衰减视觉速度。
enum WalletCarousel {
    static let decelerationRate: CGFloat = 0.99
    static let rubberbandConstant: CGFloat = 0.55
    static let maxSpringVelocity: CGFloat = 2.7
    static let springResponse: Double = 0.35
    static let springDampingRatio: Double = 0.8

    /// 动量投射（Apple 指数衰减公式）：velocity 单位 pt/秒，返回投射距离 pt。
    static func projectMomentum(velocity: CGFloat,
                                decelerationRate: CGFloat = decelerationRate) -> CGFloat {
        (velocity / 1000) * decelerationRate / (1 - decelerationRate)
    }

    /// 橡皮筋：越界后阻力渐增。overshoot 与 dimension 同单位（这里用「张」）。
    static func rubberband(overshoot: CGFloat, dimension: CGFloat,
                           constant: CGFloat = rubberbandConstant) -> CGFloat {
        (overshoot * dimension * constant) / (dimension + constant * abs(overshoot))
    }

    /// 松手吸附到哪张卡：当前位置（张）按释放速度投射后就近取整、夹到合法区间。
    /// velocityPxPerSecond 向下为正（与手势速度同号）。
    static func snapIndex(position: CGFloat, velocityPxPerSecond: CGFloat,
                          peekHeight: CGFloat, count: Int) -> Int {
        guard count > 1, peekHeight > 0 else { return 0 }
        let projectedPx = position * peekHeight
            + projectMomentum(velocity: -velocityPxPerSecond)
        let target = Int((projectedPx / peekHeight).rounded())
        return min(count - 1, max(0, target))
    }

    /// 松手回弹初速度（张/秒）：手指速度换算成轮播单位，越界时按橡皮筋
    /// 斜率衰减成视觉速度，否则弹簧会从橡皮筋位一头扎过头再弹回。
    static func releaseVelocityUnits(velocityPxPerSecond: CGFloat,
                                     peekHeight: CGFloat,
                                     preRubberband: CGFloat,
                                     maxIndex: CGFloat) -> CGFloat {
        guard peekHeight > 0 else { return 0 }
        let raw = -velocityPxPerSecond / peekHeight
        var overshoot: CGFloat = 0
        if preRubberband < 0 {
            overshoot = -preRubberband
        } else if preRubberband > maxIndex {
            overshoot = preRubberband - maxIndex
        }
        guard overshoot > 0 else { return raw }
        let slope = rubberbandConstant
            / ((1 + rubberbandConstant * overshoot) * (1 + rubberbandConstant * overshoot))
        return raw * slope
    }

    /// 松手速度限幅：超过弹簧能吸收的部分只会多冲，不会更快落位。
    static func clampSpringVelocity(_ velocity: CGFloat) -> CGFloat {
        min(maxSpringVelocity, max(-maxSpringVelocity, velocity))
    }

    /// response 0.35 / 阻尼 0.8 的弹簧，带松手初速度。
    /// interpolatingSpring 的 initialVelocity 是按剩余行程归一化的
    /// （1.0 = 一秒走完剩余行程），故传 velocity/travel 而非 pt/秒原值；
    /// 行程极小时归一化值会爆炸，夹到 ±40 做数值护栏（方向与大小感保留）。
    static func springAnimation(velocity: CGFloat, travel: CGFloat) -> Animation {
        let omega = 2 * Double.pi / springResponse
        let initialVelocity = abs(travel) < 0.5
            ? 0
            : min(40, max(-40, Double(velocity / travel)))
        return .interpolatingSpring(
            mass: 1,
            stiffness: omega * omega,
            damping: 2 * springDampingRatio * omega,
            initialVelocity: initialVelocity
        )
    }
}

// MARK: - 侧边右滑降下关闭（首页静止，只变暗）

/// 给 sheet 页面（设置/添加/编辑/详情）套侧边右滑关闭：手指从左边缘
/// 向右滑，页面不横移、只向下移动（横向位移按 1.6 倍映射为纵向位移，
/// 给出跟手反馈），松手下移过 120pt 则整页降到屏外后 dismiss，否则
/// 弹簧弹回原位。progress 同步报给首页做底层遮罩（首页静止不位移，
/// 只变暗 0.2×(1-progress)，见 WalletPrototypeView.underlayCovered）。
/// 页面横向纹丝不动，不与 sheet 自身动画叠加重影。sheet 原有下滑
/// 关闭保留作兜底（设置/详情无关闭按钮）。
///
/// 内层横向手势优先：横向滚动区（照片条带翻页）、文本框光标、
/// 开关/滑杆/分段等不抢，见 EdgeSwipeDownPanLayer 的 shouldReceive；
/// 纵向滚动靠 shouldBegin 的方向判定让行；起手不在左边缘 44pt 内
/// 不认。导航栈深度 >1（设置子页）时不认手势，子页走系统边缘返回，
/// 不会误关整个 sheet。
struct EdgeSwipeDownPage<Content: View>: View {
    @Binding var progress: CGFloat
    var onDismiss: () -> Void
    let content: Content

    @State private var offsetY: CGFloat = 0
    @State private var dragStartOffset: CGFloat = 0
    @State private var isSettling = false
    /// 页面实测高度（background 里量，不参与布局）；量到前用屏高兜底。
    @State private var pageHeight: CGFloat = 0

    private var effectiveHeight: CGFloat {
        pageHeight > 0 ? pageHeight : UIScreen.main.bounds.height
    }

    init(progress: Binding<CGFloat>,
         onDismiss: @escaping () -> Void,
         @ViewBuilder content: () -> Content) {
        self._progress = progress
        self.onDismiss = onDismiss
        self.content = content()
    }

    var body: some View {
        // 不用 GeometryReader/ZStack 包内容（会改安全区、导航栏位置）：
        // 底板、量高、手势层全挂 background 修饰符，内容布局原样，
        // offset 只向下带着底板一起降，露出区域透出静止的首页
        // （仅遮罩变暗，presentationBackground 已设为 clear）。
        content
            .background {
                Rectangle()
                    .fill(Color(.systemBackground))
                    .shadow(color: .black.opacity(offsetY > 0 ? 0.18 : 0),
                            radius: 16, x: 0, y: -4)
                    .ignoresSafeArea()
            }
            .background {
                GeometryReader { geo in
                    Color.clear
                        .onAppear { pageHeight = geo.size.height }
                        .onChange(of: geo.size.height) { newHeight in
                            pageHeight = newHeight
                        }
                }
            }
            .background {
                EdgeSwipeDownPanLayer(
                    isEnabled: !isSettling,
                    onBegan: { dragStartOffset = offsetY },
                    onChanged: { translationX in
                        let height = effectiveHeight
                        offsetY = min(height, max(0, dragStartOffset + translationX * 1.6))
                        progress = height > 0 ? offsetY / height : 0
                    },
                    onEnded: { velocityX in
                        settle(height: effectiveHeight, velocityY: velocityX * 1.6, forceReturn: false)
                    },
                    onCancelled: {
                        settle(height: effectiveHeight, velocityY: 0, forceReturn: true)
                    }
                )
                .frame(width: 1, height: 1)
            }
            .offset(y: offsetY)
            .presentationBackground(.clear)
            .onAppear {
                offsetY = 0
                dragStartOffset = 0
                isSettling = false
                progress = 0
            }
            .onDisappear {
                offsetY = 0
                dragStartOffset = 0
                isSettling = false
            }
            .accessibilityAction(.escape) { onDismiss() }
    }

    /// 松手收尾：下移过 120pt 整页降到屏外后 dismiss，否则弹簧弹回。
    /// 弹簧初速度继承手指速度（横向速度已映射为纵向）。
    private func settle(height: CGFloat, velocityY: CGFloat, forceReturn: Bool) {
        guard !isSettling, height > 0 else { return }
        let target: CGFloat = (!forceReturn && offsetY > 120) ? height : 0
        if target == 0, offsetY == 0 {
            progress = 0
            return
        }
        isSettling = true
        withAnimation(
            WalletCarousel.springAnimation(velocity: velocityY, travel: target - offsetY),
            completionCriteria: .logicallyComplete
        ) {
            offsetY = target
            progress = target / height
        } completion: {
            isSettling = false
            if target > 0 {
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    onDismiss()
                    progress = 0
                    offsetY = 0
                }
            }
        }
    }
}

/// 侧边右滑的 UIKit pan 层：识别器挂在 sheet 容器祖先视图上，
/// 这样页面任意位置的触摸都能收到，又不遮挡内容本身的触摸
/// （本层视图不吃触摸）。协调规则见 EdgeSwipeDownPage 注释。
struct EdgeSwipeDownPanLayer: UIViewRepresentable {
    var isEnabled: Bool
    var onBegan: () -> Void
    var onChanged: (CGFloat) -> Void
    var onEnded: (CGFloat) -> Void
    var onCancelled: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
        context.coordinator.update(from: self)
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.update(from: self)
        context.coordinator.attachIfNeeded(from: uiView)
    }

    static func dismantleUIView(_ uiView: UIView, coordinator: Coordinator) {
        coordinator.detach()
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        private var isEnabled = true
        private var onBegan: () -> Void = {}
        private var onChanged: (CGFloat) -> Void = { _ in }
        private var onEnded: (CGFloat) -> Void = { _ in }
        private var onCancelled: () -> Void = {}

        private weak var panRecognizer: UIPanGestureRecognizer?
        private weak var attachedView: UIView?
        /// 本次触摸起手的横坐标（window 坐标）：只认左边缘起手。
        private var touchStartX: CGFloat = .greatestFiniteMagnitude

        func update(from layer: EdgeSwipeDownPanLayer) {
            isEnabled = layer.isEnabled
            onBegan = layer.onBegan
            onChanged = layer.onChanged
            onEnded = layer.onEnded
            onCancelled = layer.onCancelled
            panRecognizer?.isEnabled = layer.isEnabled
        }

        /// 把识别器挂到 sheet 容器（window 之下的最高祖先）上：
        /// 只收到本 sheet 内的触摸，首页触摸不在这条祖先链里。
        func attachIfNeeded(from view: UIView) {
            guard panRecognizer == nil else { return }
            var top = view
            while let superview = top.superview, !(superview is UIWindow) {
                top = superview
            }
            guard top !== view, top.window != nil else {
                // 呈现过渡中可能还没进 window：下一轮再试；
                // 已被移除（无 superview）则停，不空转重试。
                if view.superview != nil {
                    DispatchQueue.main.async { [weak self, weak view] in
                        if let view { self?.attachIfNeeded(from: view) }
                    }
                }
                return
            }
            let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
            pan.delegate = self
            pan.maximumNumberOfTouches = 1
            pan.cancelsTouchesInView = true
            pan.isEnabled = isEnabled
            top.addGestureRecognizer(pan)
            panRecognizer = pan
            attachedView = top
        }

        func detach() {
            if let panRecognizer {
                panRecognizer.view?.removeGestureRecognizer(panRecognizer)
            }
            panRecognizer = nil
            attachedView = nil
        }

        // MARK: UIGestureRecognizerDelegate

        /// 内层横向手势优先：横向滚动区（照片翻页）、文本框、开关/
        /// 滑杆/分段/步进/滚轮上起手的触摸不认，交给它们自己。
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldReceive touch: UITouch) -> Bool {
            guard isEnabled else { return false }
            touchStartX = touch.location(in: nil).x
            var current = touch.view
            while let view = current {
                if view is UITextField || view is UITextView
                    || view is UISlider || view is UISegmentedControl
                    || view is UISwitch || view is UIStepper
                    || view is UIPickerView {
                    return false
                }
                if let scrollView = view as? UIScrollView,
                   scrollView.isScrollEnabled,
                   scrollView.contentSize.width > scrollView.bounds.width + 1 {
                    return false
                }
                if view === attachedView { break }
                current = view.superview
            }
            return true
        }

        /// 只认左边缘起手、向右且横向占优的拖动：纵向滚动、左滑（列表删行等）
        /// 一律让行。导航栈深度 >1（设置子页）不认，避免误关整个
        /// sheet，子页保留系统边缘返回。
        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard isEnabled, let pan = gestureRecognizer as? UIPanGestureRecognizer else {
                return false
            }
            let velocity = pan.velocity(in: nil)
            guard touchStartX <= 44 else { return false }
            guard velocity.x > 0, velocity.x > abs(velocity.y) else { return false }
            if let attachedView, maxNavigationDepth(in: attachedView) > 1 {
                return false
            }
            return true
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
        ) -> Bool {
            false
        }

        /// 子树里最深的导航栈深度（view.next 为 UINavigationController
        /// 的视图即其根视图）。只在右滑占优时查一次，开销可忽略。
        private func maxNavigationDepth(in view: UIView) -> Int {
            var depth = 0
            if let navigation = view.next as? UINavigationController {
                depth = navigation.viewControllers.count
            }
            for subview in view.subviews {
                depth = max(depth, maxNavigationDepth(in: subview))
            }
            return depth
        }

        @objc private func handlePan(_ recognizer: UIPanGestureRecognizer) {
            let translationX = recognizer.translation(in: nil).x
            let velocityX = recognizer.velocity(in: nil).x
            switch recognizer.state {
            case .began:
                onBegan()
                onChanged(translationX)
            case .changed:
                onChanged(translationX)
            case .ended:
                onEnded(velocityX)
            case .cancelled, .failed:
                onCancelled()
            default:
                break
            }
        }
    }
}
