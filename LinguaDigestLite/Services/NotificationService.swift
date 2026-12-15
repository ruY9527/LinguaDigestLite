//
//  NotificationService.swift
//  LinguaDigestLite
//
//  每日复习提醒通知服务
//

import Foundation
import UserNotifications
import UIKit

/// 每日复习提醒通知服务
class NotificationService: NSObject {
    static let shared = NotificationService()
    
    private let notificationCenter = UNUserNotificationCenter.current()
    
    /// 通知标识符
    private let dailyReviewNotificationId = "dailyReviewReminder"
    private let immediateReviewNotificationId = "immediateReviewReminder"
    
    /// 通知权限状态
    private(set) var isAuthorized: Bool = false
    
    override private init() {
        super.init()
        notificationCenter.delegate = self
    }
    
    // MARK: - 权限请求
    
    /// 请求通知权限（仅在用户主动开启提醒时调用，不使用 .provisional 避免静默授权与 .authorized 检查不一致）
    func requestAuthorization(completion: @escaping (Bool, Error?) -> Void) {
        let options: UNAuthorizationOptions = [.alert, .sound, .badge]
        
        notificationCenter.requestAuthorization(options: options) { granted, error in
            DispatchQueue.main.async {
                self.isAuthorized = granted
                completion(granted, error)
            }
        }
    }
    
    /// 检查当前权限状态
    func checkAuthorizationStatus(completion: @escaping (UNAuthorizationStatus) -> Void) {
        notificationCenter.getNotificationSettings { settings in
            DispatchQueue.main.async {
                self.isAuthorized = settings.authorizationStatus == .authorized
                completion(settings.authorizationStatus)
            }
        }
    }
    
    // MARK: - 每日复习提醒
    
    /// 设置每日复习提醒（通用文案，不依赖待复习数量）
    /// - Parameters:
    ///   - hour: 提醒时间（小时，0-23）
    ///   - minute: 提醒时间（分钟，0-59）
    ///   - enabled: 是否启用
    func setDailyReviewReminder(hour: Int, minute: Int, enabled: Bool, completion: @escaping (Bool) -> Void) {
        cancelDailyReviewReminder()
        
        if !enabled {
            completion(true)
            return
        }
        
        let content = UNMutableNotificationContent()
        content.title = L("notification.dailyReviewTitle")
        content.body = L("notification.dailyReviewBodyGeneric")
        content.sound = .default
        content.badge = 1
        
        var dateComponents = DateComponents()
        dateComponents.hour = hour
        dateComponents.minute = minute
        
        let trigger = UNCalendarNotificationTrigger(dateMatching: dateComponents, repeats: true)
        
        let request = UNNotificationRequest(
            identifier: dailyReviewNotificationId,
            content: content,
            trigger: trigger
        )
        
        notificationCenter.add(request) { error in
            DispatchQueue.main.async {
                if let error = error {
                    print("设置每日提醒失败: \(error)")
                    completion(false)
                } else {
                    print("每日复习提醒已设置: \(hour):\(minute)")
                    completion(true)
                }
            }
        }
    }
    
    /// 设置带有待复习数量的每日提醒。
    /// P2-01: enabled == true 且 reviewCount == 0 时仍保留每日重复提醒（使用通用激励文案），
    /// 不再取消后续计划，确保当天无待复习词时后续有词依然会被提醒。
    func setDailyReviewReminderWithCount(hour: Int, minute: Int, enabled: Bool, reviewCount: Int, completion: @escaping (Bool) -> Void) {
        cancelDailyReviewReminder()
        
        guard enabled else {
            completion(true)
            return
        }
        
        let content = UNMutableNotificationContent()
        content.title = L("notification.dailyReviewTitle")
        if reviewCount > 0 {
            content.body = String(format: L("notification.dailyReviewBody"), reviewCount)
            content.badge = NSNumber(value: reviewCount)
        } else {
            // 无待复习词时保留提醒计划，仅使用通用文案与空徽章
            content.body = L("notification.dailyReviewBodyGeneric")
            content.badge = nil
        }
        content.sound = .default
        
        var dateComponents = DateComponents()
        dateComponents.hour = hour
        dateComponents.minute = minute
        
        let trigger = UNCalendarNotificationTrigger(dateMatching: dateComponents, repeats: true)
        
        let request = UNNotificationRequest(
            identifier: dailyReviewNotificationId,
            content: content,
            trigger: trigger
        )
        
        notificationCenter.add(request) { error in
            DispatchQueue.main.async {
                completion(error == nil)
            }
        }
    }
    
    /// 取消每日复习提醒
    func cancelDailyReviewReminder() {
        notificationCenter.removePendingNotificationRequests(withIdentifiers: [dailyReviewNotificationId])
    }
    
    /// 更新提醒内容（刷新待复习数量）
    func updateReminderContent(reviewCount: Int) {
        checkAuthorizationStatus { status in
            guard status == .authorized else { return }
            self.notificationCenter.getPendingNotificationRequests { requests in
                for request in requests where request.identifier == self.dailyReviewNotificationId {
                    if let trigger = request.trigger as? UNCalendarNotificationTrigger {
                        let hour = trigger.dateComponents.hour ?? 9
                        let minute = trigger.dateComponents.minute ?? 0
                        self.setDailyReviewReminderWithCount(
                            hour: hour,
                            minute: minute,
                            enabled: true,
                            reviewCount: reviewCount,
                            completion: { _ in }
                        )
                    }
                }
            }
        }
    }
    
    // MARK: - 即时通知（测试用）
    
    /// 发送即时测试通知
    func sendTestNotification(completion: @escaping (Bool) -> Void) {
        let content = UNMutableNotificationContent()
        content.title = L("notification.testTitle")
        content.body = L("notification.testBody")
        content.sound = .default
        
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 5, repeats: false)
        
        let request = UNNotificationRequest(
            identifier: "testNotification",
            content: content,
            trigger: trigger
        )
        
        notificationCenter.add(request) { error in
            DispatchQueue.main.async {
                completion(error == nil)
            }
        }
    }
    
    /// 发送即时复习提醒（待复习数量 > 0 时）
    func sendImmediateReviewReminder(reviewCount: Int, completion: @escaping (Bool) -> Void) {
        if reviewCount == 0 {
            completion(true)
            return
        }
        
        let content = UNMutableNotificationContent()
        content.title = L("notification.immediateTitle")
        content.body = String(format: L("notification.immediateBody"), reviewCount)
        content.sound = .default
        content.badge = NSNumber(value: reviewCount)
        
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)
        
        let request = UNNotificationRequest(
            identifier: immediateReviewNotificationId,
            content: content,
            trigger: trigger
        )
        
        notificationCenter.add(request) { error in
            DispatchQueue.main.async {
                completion(error == nil)
            }
        }
    }
    
    // MARK: - 清除通知
    
    /// 清除所有通知
    func clearAllNotifications() {
        notificationCenter.removeAllDeliveredNotifications()
        notificationCenter.removeAllPendingNotificationRequests()
    }
    
    /// 清除应用图标徽章
    func clearBadge() {
        notificationCenter.removeAllDeliveredNotifications()
        // P2-01: iOS 16+ 用 setBadgeCount(0, withCompletionHandler: nil)，低版本回退到已废弃属性
        if #available(iOS 16.0, *) {
            notificationCenter.setBadgeCount(0, withCompletionHandler: nil)
        } else {
            DispatchQueue.main.async {
                UIApplication.shared.applicationIconBadgeNumber = 0
            }
        }
    }
    
    // MARK: - 获取待发送通知
    
    /// 获取待发送的通知列表
    func getPendingNotifications(completion: @escaping ([UNNotificationRequest]) -> Void) {
        notificationCenter.getPendingNotificationRequests { requests in
            DispatchQueue.main.async {
                completion(requests)
            }
        }
    }
    
    /// 检查每日提醒是否已设置
    func isDailyReminderSet(completion: @escaping (Bool, Int, Int) -> Void) {
        notificationCenter.getPendingNotificationRequests { requests in
            DispatchQueue.main.async {
                for request in requests where request.identifier == self.dailyReviewNotificationId {
                    if let trigger = request.trigger as? UNCalendarNotificationTrigger {
                        let hour = trigger.dateComponents.hour ?? 0
                        let minute = trigger.dateComponents.minute ?? 0
                        completion(true, hour, minute)
                        return
                    }
                }
                completion(false, 0, 0)
            }
        }
    }
}

// MARK: - UNUserNotificationCenterDelegate

extension NotificationService: UNUserNotificationCenterDelegate {
    
    /// 应用在前台时收到通知的处理
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound, .badge])
    }
    
    /// 用户点击通知的处理
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let identifier = response.notification.request.identifier
        
        // P2-01: 每日提醒与即时复习提醒点击后都进入复习闭环
        if identifier == dailyReviewNotificationId || identifier == immediateReviewNotificationId {
            NotificationCenter.default.post(name: .didTapReviewReminder, object: nil)
        }
        
        completionHandler()
    }
}

// MARK: - Notification Names

extension Notification.Name {
    static let didTapReviewReminder = Notification.Name("didTapReviewReminder")
    static let vocabularyDidChange = Notification.Name("vocabularyDidChange")
    static let sentenceDidChange = Notification.Name("sentenceDidChange")
    static let clearTextSelection = Notification.Name("clearTextSelection")
}
