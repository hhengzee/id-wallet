import SwiftUI
import UIKit

/// SwiftUI 原型主界面。
///
/// 状态机（互斥，避免手势残留）：
/// - 卡堆态：expandedID == nil，可左滑露操作、可长按排序、可点按展开。
/// - 展开态：expandedID != nil，左滑/排序全部禁用；上滑或右滑收起。
/// - 左滑态：openSwipeID != nil 时点任意卡只关闭左滑，不展开。
/// - 排序态：draggingID != nil 时左滑与点按全部抑制，松手后清状态并抑制紧随的 tap。
/// 展开/收起/删除/重置都会清掉左滑与拖动态。
struct WalletPrototypeView: View {
    @State private var cards: [DemoCard] = DemoData.makeCards()
    @State private var expandedID: UUID?
    @State private var openSwipeID: UUID?
    @State private var swipeOffsets: [UUID: CGFloat] = [:]
    @State private var expandedDragOffset: CGSize = .zero

    @State private var draggingID: UUID?
    @State private var dragStartIndex: Int = 0
    @State private var reorderTranslation: CGFloat = 0

    @State private var suppressTapUntil: Date = .distantPast
    @State private var removed: RemovedCard?
    @State private var showSettings = false
    @State private var placeholder: PlaceholderAlert?

    private let actionWidth: CGFloat = 148
    private let stackTop: CGFloat = 84
    private let bottomReserved: CGFloat = 88

    private var spring: Animation {
        .spring(response: 0.42, dampingFraction: 0.86)
    }

    var body: some View {
        GeometryReader { geo in
            let peek = peekHeight(for: geo.size.height)
            ZStack {
                background

                if cards.isEmpty {
                    emptyState
                } else {
                    ForEach(Array(cards.enumerated()), id: \.element.id) { index, card in
                        cardLayer(card: card, index: index, peek: peek, size: geo.size)
                    }

                    if let expanded = expandedCard {
                        infoPanel(card: expanded, size: geo.size)
                            .zIndex(90)
                    }
                }

                topBar
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .zIndex(200)

                bottomBar
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .zIndex(200)

                if let removed {
                    undoToast(removed)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                        .padding(.bottom, 84)
                        .zIndex(210)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(spring, value: expandedID)
            .animation(spring, value: cards.map(\.id))
        }
        .preferredColorScheme(.light)
        .sheet(isPresented: $showSettings) {
            settingsSheet
        }
        .alert(item: $placeholder) { item in
            Alert(
                title: Text(item.title),
                message: Text(item.message),
                dismissButton: .default(Text("知道了"))
            )
        }
        .task(id: removed?.id) {
            guard removed != nil else { return }
            try? await Task.sleep(nanoseconds: 4_500_000_000)
            withAnimation(spring) { removed = nil }
        }
    }

    // MARK: - Layout

    private var expandedCard: DemoCard? {
        guard let expandedID else { return nil }
        return cards.first { $0.id == expandedID }
    }

    private func peekHeight(for height: CGFloat) -> CGFloat {
        guard cards.count > 1 else { return CardMetrics.peekHeight }
        let available = height - stackTop - bottomReserved - CardMetrics.height
        let fitted = available / CGFloat(cards.count - 1)
        return min(CardMetrics.peekHeight, max(40, fitted))
    }

    private func cardY(card: DemoCard, index: Int, peek: CGFloat, size: CGSize) -> CGFloat {
        if let expandedID {
            if card.id == expandedID {
                return stackTop
            }
            let others = cards.filter { $0.id != expandedID }
            guard let otherIndex = others.firstIndex(where: { $0.id == card.id }),
                  otherIndex < 3 else {
                return size.height + CardMetrics.height
            }
            let bottomStackTop = size.height - bottomReserved
                - CardMetrics.expandedEdgeHeight * 3
            return bottomStackTop + CGFloat(otherIndex) * CardMetrics.expandedEdgeHeight
        }
        return stackTop + CGFloat(index) * peek
    }

    private func cardOpacity(card: DemoCard) -> Double {
        guard let expandedID, card.id != expandedID else { return 1 }
        let others = cards.filter { $0.id != expandedID }
        guard let otherIndex = others.firstIndex(where: { $0.id == card.id }) else { return 0 }
        return otherIndex < 3 ? 1 : 0
    }

    private func cardZIndex(card: DemoCard, index: Int) -> Double {
        if draggingID == card.id { return 150 }
        if expandedID == card.id { return 100 }
        if let expandedID {
            let others = cards.filter { $0.id != expandedID }
            if let otherIndex = others.firstIndex(where: { $0.id == card.id }) {
                return 10 + Double(otherIndex)
            }
            return 0
        }
        // 收起动画一开始 expandedID 已置空，返回卡立刻回到卡堆绘制顺序，
        // 下方邻居会从底边盖住它，形成“插回卡堆”而不是全高盖住后跳变。
        return Double(index)
    }

    private func cardOffset(card: DemoCard, index: Int, peek: CGFloat) -> CGSize {
        if expandedID == card.id {
            return expandedDragOffset
        }
        if draggingID == card.id {
            let slotShift = CGFloat(index - dragStartIndex) * peek
            return CGSize(width: 0, height: reorderTranslation - slotShift)
        }
        return CGSize(width: swipeOffsets[card.id] ?? 0, height: 0)
    }

    // MARK: - Card layer + gestures

    private func cardLayer(card: DemoCard, index: Int, peek: CGFloat, size: CGSize) -> some View {
        let y = cardY(card: card, index: index, peek: peek, size: size)
        return ZStack(alignment: .trailing) {
            swipeActions(card: card)
                .opacity(expandedID == nil ? 1 : 0)
                .allowsHitTesting(openSwipeID == card.id && expandedID == nil)

            DemoCardView(card: card, isDragging: draggingID == card.id)
                .contentShape(RoundedRectangle(cornerRadius: CardMetrics.cornerRadius, style: .continuous))
                .gesture(reorderGesture(card: card, index: index, peek: peek))
                .simultaneousGesture(dragGesture(card: card))
                .onTapGesture { handleTap(card: card) }
                .offset(cardOffset(card: card, index: index, peek: peek))
        }
        .frame(width: size.width - CardMetrics.horizontalInset * 2, height: CardMetrics.height)
        .position(x: size.width / 2, y: y + CardMetrics.height / 2)
        .opacity(cardOpacity(card: card))
        .zIndex(cardZIndex(card: card, index: index))
        .allowsHitTesting(cardOpacity(card: card) > 0)
    }

    private func swipeActions(card: DemoCard) -> some View {
        HStack(spacing: 0) {
            Button {
                remove(card: card, actionName: "隐藏")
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
                remove(card: card, actionName: "删除")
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
        .accessibilityElement(children: .contain)
    }

    private func handleTap(card: DemoCard) {
        guard Date() >= suppressTapUntil, draggingID == nil else { return }
        if openSwipeID != nil {
            closeSwipe()
            return
        }
        if expandedID == card.id {
            collapse()
        } else {
            expand(card: card)
        }
    }

    /// 卡堆态横向左滑 + 展开态上滑/右滑收起，共用一个拖动手势按状态分发。
    private func dragGesture(card: DemoCard) -> some Gesture {
        DragGesture(minimumDistance: 10)
            .onChanged { value in
                guard draggingID == nil else { return }
                if expandedID == card.id {
                    let x = min(130, max(0, value.translation.width) * 0.72)
                    let y = max(-95, min(0, value.translation.height) * 0.55)
                    expandedDragOffset = CGSize(width: x, height: y)
                } else if expandedID == nil {
                    let tx = value.translation.width
                    let ty = value.translation.height
                    // 纵向为主的拖动不抢：留给长按排序/页面意图，避免误露操作。
                    guard abs(tx) > abs(ty) * 0.8 || openSwipeID == card.id else { return }
                    if openSwipeID != nil, openSwipeID != card.id {
                        closeSwipe(animated: false)
                    }
                    let base: CGFloat = openSwipeID == card.id ? -actionWidth : 0
                    swipeOffsets[card.id] = min(0, max(-actionWidth, base + tx))
                }
            }
            .onEnded { value in
                guard draggingID == nil else { return }
                if abs(value.translation.width) > 10 || abs(value.translation.height) > 10 {
                    suppressTapUntil = Date().addingTimeInterval(0.25)
                }
                if expandedID == card.id {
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
                    let current = swipeOffsets[card.id] ?? 0
                    let predicted = current
                        + (value.predictedEndTranslation.width - value.translation.width)
                    withAnimation(spring) {
                        if current < -70 || predicted < -115 {
                            openSwipeID = card.id
                            swipeOffsets[card.id] = -actionWidth
                        } else {
                            if openSwipeID == card.id { openSwipeID = nil }
                            swipeOffsets[card.id] = 0
                        }
                    }
                }
            }
    }

    /// 长按后拖动排序。长按未成功前移动超过 12pt 会失败，不会误触排序；
    /// 长按成功即进入 draggingID，左滑与 tap 随即被抑制。
    private func reorderGesture(card: DemoCard, index: Int, peek: CGFloat) -> some Gesture {
        LongPressGesture(minimumDuration: 0.35, maximumDistance: 12)
            .sequenced(before: DragGesture(minimumDistance: 0))
            .onChanged { value in
                switch value {
                case .first(true):
                    // 长按成功后松手不算点按：展开态长按不能误触收起，
                    // 左滑打开时长按也不能误触关闭。
                    suppressTapUntil = Date().addingTimeInterval(0.6)
                    guard expandedID == nil, openSwipeID == nil, draggingID == nil else { return }
                    draggingID = card.id
                    dragStartIndex = index
                    reorderTranslation = 0
                    haptic(.medium)
                case .second(true, let drag):
                    guard draggingID == card.id, let drag else { return }
                    let minTranslation = -CGFloat(dragStartIndex) * peek
                    let maxTranslation = CGFloat(cards.count - 1 - dragStartIndex) * peek
                    reorderTranslation = min(maxTranslation, max(minTranslation, drag.translation.height))
                    updateReorder(card: card, peek: peek)
                default:
                    break
                }
            }
            .onEnded { _ in
                guard draggingID == card.id else { return }
                withAnimation(spring) {
                    draggingID = nil
                    reorderTranslation = 0
                }
                suppressTapUntil = Date().addingTimeInterval(0.3)
                haptic(.light)
            }
    }

    private func updateReorder(card: DemoCard, peek: CGFloat) {
        guard let current = cards.firstIndex(where: { $0.id == card.id }) else { return }
        let rawTarget = CGFloat(dragStartIndex) + reorderTranslation / peek
        let target = min(cards.count - 1, max(0, Int(rawTarget.rounded())))
        guard target != current else { return }
        withAnimation(spring) {
            let moved = cards.remove(at: current)
            cards.insert(moved, at: target)
        }
        haptic(.light)
    }

    // MARK: - State transitions

    private func expand(card: DemoCard) {
        withAnimation(spring) {
            expandedID = card.id
            openSwipeID = nil
            swipeOffsets = [:]
            expandedDragOffset = .zero
            draggingID = nil
            reorderTranslation = 0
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

    private func remove(card: DemoCard, actionName: String) {
        guard let index = cards.firstIndex(where: { $0.id == card.id }) else { return }
        withAnimation(spring) {
            removed = RemovedCard(card: card, index: index, actionName: actionName)
            cards.remove(at: index)
            if expandedID == card.id { expandedID = nil }
            openSwipeID = nil
            swipeOffsets = [:]
            draggingID = nil
            reorderTranslation = 0
            expandedDragOffset = .zero
        }
        haptic(.medium)
    }

    private func undoRemove() {
        guard let removed else { return }
        withAnimation(spring) {
            cards.insert(removed.card, at: min(removed.index, cards.count))
            self.removed = nil
        }
        haptic(.light)
    }

    private func resetDemo() {
        withAnimation(spring) {
            cards = DemoData.makeCards()
            expandedID = nil
            openSwipeID = nil
            swipeOffsets = [:]
            expandedDragOffset = .zero
            draggingID = nil
            reorderTranslation = 0
            removed = nil
        }
        haptic(.medium)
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
            Text("证件夹夹原型")
                .font(.system(size: 16, weight: .semibold))
                .padding(.horizontal, 16)
                .frame(height: 56)
                .glassCapsule()

            Spacer(minLength: 8)

            Button("全部") {
                if expandedID != nil {
                    collapse()
                } else {
                    closeSwipe()
                }
            }
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(.primary)
            .padding(.horizontal, 16)
            .frame(height: 56)
            .glassCapsule()

            Button("设置") {
                showSettings = true
            }
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(.primary)
            .padding(.horizontal, 16)
            .frame(height: 56)
            .glassCapsule()
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    private var bottomBar: some View {
        HStack {
            Button {
                placeholder = PlaceholderAlert(
                    title: "搜索（原型占位）",
                    message: "原型只对比卡堆手感，搜索功能未实现。正式版的搜索逻辑在 Flutter 版里。"
                )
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
                placeholder = PlaceholderAlert(
                    title: "添加（原型占位）",
                    message: "原型只用虚构示例数据，不添加真实证件。点「设置」可以重置演示。"
                )
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 22, weight: .medium))
                    .frame(width: 56, height: 56)
                    .glassCapsule()
            }
            .foregroundStyle(.primary)
            .accessibilityLabel("添加")
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 16)
    }

    private func infoPanel(card: DemoCard, size: CGSize) -> some View {
        let panelTop = stackTop + CardMetrics.height + 12
        let bottomStackTop = size.height - bottomReserved
            - CardMetrics.expandedEdgeHeight * 3
        let panelHeight = max(120, bottomStackTop - 12 - panelTop)
        // 右滑收起时信息面板以较小幅度跟随，形成视差。
        let parallax = CGSize(
            width: expandedDragOffset.width * 0.35,
            height: expandedDragOffset.height * 0.25
        )
        return VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(card.fields) { field in
                        HStack(alignment: .firstTextBaseline, spacing: 16) {
                            Text(field.label)
                                .font(.system(size: 14))
                                .foregroundStyle(.secondary)
                                .frame(width: 96, alignment: .leading)
                            Text(field.value)
                                .font(.system(size: 15))
                                .foregroundStyle(.primary)
                            Spacer(minLength: 0)
                        }
                        .padding(.vertical, 10)
                        Divider()
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 8)
            }

            Button {
                placeholder = PlaceholderAlert(
                    title: "修改（原型占位）",
                    message: "原型不编辑数据。正式版点「修改」进入编辑页，可手动改字段。"
                )
            } label: {
                Text("修改")
                    .font(.system(size: 16, weight: .semibold))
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

    private var emptyState: some View {
        VStack(spacing: 16) {
            Image(systemName: "tray")
                .font(.system(size: 40))
                .foregroundStyle(.secondary)
            Text("演示卡已全部移除")
                .font(.system(size: 17, weight: .semibold))
            Button("重置演示") { resetDemo() }
                .font(.system(size: 16, weight: .semibold))
                .padding(.horizontal, 22)
                .frame(height: 50)
                .glassCapsule()
                .foregroundStyle(.primary)
        }
    }

    private func undoToast(_ removed: RemovedCard) -> some View {
        HStack(spacing: 14) {
            Text("已\(removed.actionName)「\(removed.card.title)」")
                .font(.system(size: 14))
                .lineLimit(1)
            Button("撤销") { undoRemove() }
                .font(.system(size: 14, weight: .semibold))
            Button("重置演示") { resetDemo() }
                .font(.system(size: 14, weight: .semibold))
        }
        .foregroundStyle(.primary)
        .padding(.horizontal, 18)
        .frame(height: 52)
        .glassCapsule()
        .padding(.horizontal, 16)
    }

    private var settingsSheet: some View {
        NavigationStack {
            List {
                Section("原型说明") {
                    Text("显示名「证件夹夹原型」，Bundle ID 与正式版不同，可共存安装。全部为虚构示例数据，不接真实证件。")
                    Text("对比重点：卡堆展开/收起、左滑隐藏删除、长按排序、右滑返回视差、玻璃栏质感。")
                }
                Section {
                    Button("重置演示") {
                        showSettings = false
                        resetDemo()
                    }
                }
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { showSettings = false }
                }
            }
        }
        .presentationDetents([.medium])
    }

    private func haptic(_ style: UIImpactFeedbackGenerator.FeedbackStyle) {
        UIImpactFeedbackGenerator(style: style).impactOccurred()
    }
}

private struct RemovedCard: Identifiable {
    let id = UUID()
    let card: DemoCard
    let index: Int
    let actionName: String
}

private struct PlaceholderAlert: Identifiable {
    let id = UUID()
    let title: String
    let message: String
}

/// 系统 material + 高光描边模拟液态玻璃，不依赖 iOS 26 专属 API。
private struct GlassCapsule: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(.ultraThinMaterial, in: Capsule())
            .overlay {
                Capsule()
                    .strokeBorder(
                        LinearGradient(
                            colors: [Color.white.opacity(0.85), Color.white.opacity(0.25)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1
                    )
            }
            .overlay(alignment: .top) {
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [Color.white.opacity(0.35), Color.white.opacity(0)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(height: 18)
                    .padding(.horizontal, 10)
                    .allowsHitTesting(false)
            }
    }
}

private extension View {
    func glassCapsule() -> some View {
        modifier(GlassCapsule())
    }
}
