import SwiftUI

@main
struct IdWalletApp: App {
    @StateObject private var store = Store.shared
    @StateObject private var lock = LockManager.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            Group {
                if lock.isUnlocked {
                    WalletPrototypeView(store: store, lock: lock)
                } else {
                    LockView(lock: lock)
                }
            }
            .onAppear {
                store.purgeExpiredTrash()
                ReminderService.requestAuthorization()
                ReminderService.rescheduleAll(store: store)
                if !lock.isUnlocked {
                    Task { await lock.authenticate() }
                }
            }
            .onChange(of: scenePhase) { phase in
                if phase == .background {
                    lock.lock()
                } else if phase == .active, !lock.isUnlocked {
                    Task { await lock.authenticate() }
                }
            }
        }
    }
}
