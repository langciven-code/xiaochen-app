import Capacitor
import UIKit

// 触觉反馈:发消息、解锁时光胶囊、切歌这类操作震一下,不用额外npm包,
// 直接用系统自带的UIFeedbackGenerator家族。
@objc(HapticsPlugin)
public class HapticsPlugin: CAPPlugin, CAPBridgedPlugin {
    public let identifier = "HapticsPlugin"
    public let jsName = "XcHaptics"
    public let pluginMethods: [CAPPluginMethod] = [
        CAPPluginMethod(name: "impact", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "notification", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "selection", returnType: CAPPluginReturnPromise),
    ]

    @objc func impact(_ call: CAPPluginCall) {
        let style = call.getString("style") ?? "medium"
        let fbStyle: UIImpactFeedbackGenerator.FeedbackStyle
        switch style {
        case "light": fbStyle = .light
        case "heavy": fbStyle = .heavy
        default: fbStyle = .medium
        }
        DispatchQueue.main.async {
            UIImpactFeedbackGenerator(style: fbStyle).impactOccurred()
        }
        call.resolve()
    }

    @objc func notification(_ call: CAPPluginCall) {
        let type = call.getString("type") ?? "success"
        let fbType: UINotificationFeedbackGenerator.FeedbackType
        switch type {
        case "warning": fbType = .warning
        case "error": fbType = .error
        default: fbType = .success
        }
        DispatchQueue.main.async {
            UINotificationFeedbackGenerator().notificationOccurred(fbType)
        }
        call.resolve()
    }

    @objc func selection(_ call: CAPPluginCall) {
        DispatchQueue.main.async {
            UISelectionFeedbackGenerator().selectionChanged()
        }
        call.resolve()
    }
}
