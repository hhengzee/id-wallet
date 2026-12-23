import Foundation
import UserNotifications

/// 到期提醒：到期前 30 / 7 / 1 天上午 9 点本地通知。
/// 开关存 UserDefaults key "expiry_reminder_enabled"，默认开。
enum ReminderService {
    static let enabledKey = "expiry_reminder_enabled"

    static var isEnabled: Bool {
        if UserDefaults.standard.object(forKey: enabledKey) == nil { return true }
        return UserDefaults.standard.bool(forKey: enabledKey)
    }

    static func requestAuthorization() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound]) { _, _ in }
    }

    /// 全量重排：先取消全部已排通知，开关开时再为未隐藏、未删除的证件排期。
    static func rescheduleAll(store: Store) {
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
            content.userInfo = ["documentId": doc.id]

            let trigger = UNCalendarNotificationTrigger(
                dateMatching: calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fireDate),
                repeats: false
            )
            let request = UNNotificationRequest(identifier: "\(doc.id)-\(days)", content: content, trigger: trigger)
            UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
        }
    }
}
