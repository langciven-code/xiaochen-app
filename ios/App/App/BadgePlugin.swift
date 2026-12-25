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
        // applicationIconBadgeNumber是直接在本进程内同步生效的老API;setBadgeCount是新API但
        // 要走一趟到usernotificationd的XPC,在App刚切后台/马上被系统挂起这个窗口期里有可能还没
        // 真正落地——跟widget那个Darwin通知"进程太短命来不及发出去"是同一类坑,所以老API放第一位、
        // 优先同步生效,新API顺手也调一下但不指望它(两个都调,不管哪个先生效,角标都能对上)。
        DispatchQueue.main.async {
            UIApplication.shared.applicationIconBadgeNumber = count
            if #available(iOS 16.0, *) {
                UNUserNotificationCenter.current().setBadgeCount(count)
            }
        }
    }

    @objc func set(_ call: CAPPluginCall) {
        let count = call.getInt("count") ?? 0
        applyBadge(count)
        call.resolve()
    }

    @objc func clear(_ call: CAPPluginCall) {
        applyBadge(0)
        call.resolve()
    }
}
