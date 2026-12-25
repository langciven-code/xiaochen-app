import Capacitor
import UIKit
import UserNotifications

// App图标角标:未读消息数。只用来显示数字,不发真通知,所以只要"角标"这一项授权就够,
// 不需要用户额外同意弹通知横幅/声音。
@objc(BadgePlugin)
public class BadgePlugin: CAPPlugin, CAPBridgedPlugin {
    public let identifier = "BadgePlugin"
    public let jsName = "Badge"
    public let pluginMethods: [CAPPluginMethod] = [
        CAPPluginMethod(name: "set", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "clear", returnType: CAPPluginReturnPromise),
    ]

    private func applyBadge(_ count: Int) {
        DispatchQueue.main.async {
            // iOS 17把 applicationIconBadgeNumber 标记废弃了,新API是 setBadgeCount——
            // 两个都调一遍,不管系统版本、不管哪个真正生效,角标都能对上
            if #available(iOS 16.0, *) {
                UNUserNotificationCenter.current().setBadgeCount(count)
            } else {
                UIApplication.shared.applicationIconBadgeNumber = count
            }
        }
    }

    @objc func set(_ call: CAPPluginCall) {
        let count = call.getInt("count") ?? 0
        // 先查一下当前到底有没有拿到badge授权;只有"从没问过"才再发一次请求弹授权框,
        // 否则(已经准予/已经拒绝/用户去系统设置里关了)都直接按现状去设,不瞎等一个不会来的回调
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            if settings.authorizationStatus == .notDetermined {
                UNUserNotificationCenter.current().requestAuthorization(options: [.badge]) { _, _ in
                    self.applyBadge(count)
                }
            } else {
                self.applyBadge(count)
            }
        }
        call.resolve()
    }

    @objc func clear(_ call: CAPPluginCall) {
        applyBadge(0)
        call.resolve()
    }
}
