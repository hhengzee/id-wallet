import Foundation
import UserNotifications

extension Notification.Name {
    /// 点到期通知打开对应证件。userInfo["documentId"] 为证件 id。
    /// Wallet 侧接入点：首页 .onReceive(NotificationCenter.default.publisher(
    /// for: .openDocument)) { note in 打开 note.userInfo?["documentId"] 对应详情 }，
    /// 并在首页 onAppear 时消费 ReminderService.consumePendingDocumentId()
    /// （冷启动/锁屏期间点通知时事件可能先于首页监听到达，靠 pending 兜底）。
    static let openDocument = Notification.Name("IdWalletOpenDocument")
}

/// 到期提醒：到期前 30 / 7 / 1 天上午 9 点本地通知。
/// 开关存 UserDefaults key "reminders_enabled"（与 Flutter 版
/// SharedPreferences 键一致），默认开。旧原型键
/// "expiry_reminder_enabled" 首次读取时迁移到新键并删除旧键。
enum ReminderService {
    static let enabledKey = "reminders_enabled"
    private static let legacyEnabledKey = "expiry_reminder_enabled"

    /// 冷启动/未解锁时点通知暂存的证件 id，首页出现后消费。
    private(set) static var pendingDocumentId: String?

    static var isEnabled: Bool {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: enabledKey) == nil,
           defaults.object(forKey: legacyEnabledKey) != nil {
            // 迁移旧键值到新键，迁移后删旧键，避免两键不一致。
            defaults.set(defaults.bool(forKey: legacyEnabledKey),
                         forKey: enabledKey)
            defaults.removeObject(forKey: legacyEnabledKey)
        }
        if defaults.object(forKey: enabledKey) == nil { return true }
        return defaults.bool(forKey: enabledKey)
    }

    /// 写开关：只写新键，并清掉可能残留的旧键。
    static func setEnabled(_ enabled: Bool) {
        let defaults = UserDefaults.standard
        defaults.set(enabled, forKey: enabledKey)
        defaults.removeObject(forKey: legacyEnabledKey)
    }

    /// 安装通知点击代理。requestAuthorization/rescheduleAll 都会调，
    /// 现有启动路径（onAppear）即可覆盖；若要冷启动点通知更稳，
    /// 可在 PrototypeApp init 里再调一次（本次未改该文件）。
    static func installDelegate() {
        UNUserNotificationCenter.current().delegate = NotificationDelegate.shared
    }

    static func requestAuthorization() {
        installDelegate()
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound]) { _, _ in }
    }

    /// 全量重排：先取消全部已排通知，开关开时再为未隐藏、未删除的证件排期。
    static func rescheduleAll(store: Store) {
        installDelegate()
        let center = UNUserNotificationCenter.current()
        center.removeAllPendingNotificationRequests()
        guard isEnabled else { return }
        for doc in store.documents where !doc.hidden && doc.deletedAt == nil {
            schedule(doc)
        }
    }

    /// 取消某张证件的三档提醒（软删除 / 彻底删除时调用）。
    static func cancel(documentId: String) {
        let ids = [30, 7, 1].map { "\(documentId)-\($0)" }
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ids)
    }

    /// 取消全部已排提醒（删除全部数据时调用）。
    static func cancelAll() {
        UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
    }

    /// 取出并清空暂存的待打开证件 id（首页 onAppear 时调用）。
    static func consumePendingDocumentId() -> String? {
        defer { pendingDocumentId = nil }
        return pendingDocumentId
    }

    /// 通知被点开：暂存 + 发事件，首页任一路径都能定位到证件。
    static func handleNotificationTap(documentId: String) {
        pendingDocumentId = documentId
        NotificationCenter.default.post(
            name: .openDocument, object: nil,
            userInfo: ["documentId": documentId])
    }

    private static func schedule(_ doc: DocumentRecord) {
        guard let expiry = doc.expiryDate else { return }
        let calendar = Calendar.current
        let now = Date()
        for days in [30, 7, 1] {
            guard let day = calendar.date(byAdding: .day, value: -days, to: expiry) else { continue }
            var comps = calendar.dateComponents([.year, .month, .day], from: day)
            comps.hour = 9
            comps.minute = 0
            comps.second = 0
            guard let fireDate = calendar.date(from: comps), fireDate > now else { continue }

            let content = UNMutableNotificationContent()
            content.title = "证件即将到期"
            if days == 1 {
                content.body = "\(doc.label)明天就到期了，请及时办理。"
            } else {
                content.body = "\(doc.label)还有 \(days) 天到期，请及时办理。"
            }
            content.sound = .default
            // payload 带证件 id，点击深链打开对应证件。
            content.userInfo = ["documentId": doc.id, "docId": doc.id]

            let trigger = UNCalendarNotificationTrigger(
                dateMatching: calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fireDate),
                repeats: false
            )
            let request = UNNotificationRequest(identifier: "\(doc.id)-\(days)", content: content, trigger: trigger)
            UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
        }
    }
}

/// 通知点击代理：解析 payload 里的证件 id 并转交 ReminderService。
final class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationDelegate()

    private override init() { super.init() }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let userInfo = response.notification.request.content.userInfo
        let documentId = (userInfo["documentId"] as? String)
            ?? (userInfo["docId"] as? String)
            ?? (userInfo["id"] as? String)
        if let documentId, !documentId.isEmpty {
            DispatchQueue.main.async {
                ReminderService.handleNotificationTap(documentId: documentId)
            }
        }
        completionHandler()
    }

    /// App 在前台时也显示横幅+声音。
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound, .badge])
    }
}
