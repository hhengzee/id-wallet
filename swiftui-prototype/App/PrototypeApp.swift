import SwiftUI

@main
struct IdWalletApp: App {
    @StateObject private var store = Store.shared
    @StateObject private var lock = LockManager.shared
    @Environment(\.scenePhase) private var scenePhase

    /// 非 active（inactive/background）即隐私遮罩，任务切换器快照拍不到证件。
    private var isPrivacyMasked: Bool { scenePhase != .active }
    /// 锁屏或隐私遮罩期间，首页内容被盖住。
    private var isContentCovered: Bool { !lock.isUnlocked || isPrivacyMasked }

    var body: some Scene {
        WindowGroup {
            // 首页常驻在锁屏之下，永不因上锁/解锁被销毁：
            // 筛选、搜索、展开、滚动等 @State 全部保留，解锁只是移走覆盖层。
            ZStack {
                WalletPrototypeView(store: store, lock: lock)
                    // 强模糊只透卡堆轮廓，文字不可读；改半径不改变视图身份，不重建首页。
                    .blur(radius: isContentCovered ? 22 : 0)
                    .allowsHitTesting(!isContentCovered)
                    .accessibilityHidden(isContentCovered)

                if !lock.isUnlocked {
                    // 半透明锁屏覆盖层，透出下方模糊的卡堆轮廓。
                    LockView(lock: lock)
                }

                if isPrivacyMasked {
                    // 无动画立即盖上，保证 inactive 后拍到的快照已是遮罩。
                    PrivacyMaskView()
                }
            }
            .onAppear {
                store.purgeExpiredTrash()
                ReminderService.requestAuthorization()
                ReminderService.rescheduleAll(store: store)
                updateOverlayWindow(phase: scenePhase)
                if scenePhase == .active, !lock.isUnlocked {
                    Task { await lock.authenticate() }
                }
            }
            .onChange(of: scenePhase) { phase in
                // inactive 先上隐私遮罩（窗口层，连 sheet 一起盖），background 再上锁；
                // 回到 active 撤遮罩，锁屏状态下自动再弹生物识别（PIN 模式由
                // LockManager 内部拦截，不自动弹）。
                updateOverlayWindow(phase: phase)
                if phase == .background {
                    lock.lock()
                } else if phase == .active, !lock.isUnlocked {
                    Task { await lock.authenticate() }
                }
            }
            .onChange(of: lock.isUnlocked) { _ in
                // 解锁后撤掉窗口层锁屏（sheet 场景），上锁时按当前 phase 补遮罩。
                updateOverlayWindow(phase: scenePhase)
            }
        }
    }

    /// 窗口层覆盖调度：根 ZStack 的遮罩/锁屏盖不住 sheet、fullScreenCover，
    /// 那些场景靠 LockOverlayWindow 盖在主窗口之上。
    private func updateOverlayWindow(phase: ScenePhase) {
        if phase != .active {
            LockOverlayWindow.shared.showPrivacy()
        } else if !lock.isUnlocked, LockOverlayWindow.shared.hasPresentedContent {
            // 已回前台但仍锁定、且有 sheet 盖在根锁屏之上：窗口层换成锁屏，
            // 否则撤掉隐私遮罩的瞬间 sheet 里的证件会先于验证露出来。
            LockOverlayWindow.shared.showLock(lock)
        } else {
            LockOverlayWindow.shared.hide()
        }
    }
}
