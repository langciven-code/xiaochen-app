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

    @objc func set(_ call: CAPPluginCall) {
        let count = call.getInt("count") ?? 0
        UNUserNotificationCenter.current().requestAuthorization(options: [.badge]) { _, _ in
            DispatchQueue.main.async {
                UIApplication.shared.applicationIconBadgeNumber = count
            }
        }
        call.resolve()
    }

    @objc func clear(_ call: CAPPluginCall) {
        DispatchQueue.main.async {
            UIApplication.shared.applicationIconBadgeNumber = 0
        }
        call.resolve()
    }
}
