import Capacitor
import ReplayKit
import UIKit

// 投屏功能的"主App那一半":负责弹出系统投屏选择器,
// 并通过 Darwin 通知接收 BroadcastExt 扩展(单独进程)写进共享目录的每一帧,
// 转成 base64 扔给网页那边,网页画进 canvas 再接到通话的视频轨道里。
private let xcAppGroupID = "group.com.langchen.xiaochen"
private let xcFramePath = "screenshare_frame.jpg"
private let xcDarwinFrame = "com.langchen.xiaochen.screenshare.frame"
private let xcDarwinStarted = "com.langchen.xiaochen.screenshare.started"
private let xcDarwinStopped = "com.langchen.xiaochen.screenshare.stopped"

@objc(ScreenSharePlugin)
public class ScreenSharePlugin: CAPPlugin, CAPBridgedPlugin {
    public let identifier = "ScreenSharePlugin"
    public let jsName = "ScreenShare"
    public let pluginMethods: [CAPPluginMethod] = [
        CAPPluginMethod(name: "showPicker", returnType: CAPPluginReturnPromise)
    ]

    private var pickerView: RPSystemBroadcastPickerView?
    private var isObserving = false

    override public func load() {
        startObserving()
    }

    @objc func showPicker(_ call: CAPPluginCall) {
        DispatchQueue.main.async {
            let picker = RPSystemBroadcastPickerView(frame: CGRect(x: 0, y: 0, width: 52, height: 52))
            // 投屏扩展的 bundle id 必须是"主App的bundle id + .BroadcastExt"(苹果强制要求子bundle的命名规则),
            // 侧载签名工具常会给主App的bundle id 加后缀(比如团队ID),这里用主App实际跑起来的bundle id
            // 现算,不写死字符串,不然签名后缀一变就会找不到这个扩展
            picker.preferredExtension = (Bundle.main.bundleIdentifier ?? "com.langchen.xiaochen") + ".BroadcastExt"
            picker.showsMicrophoneButton = false
            self.pickerView = picker
            // 苹果没给 RPSystemBroadcastPickerView 开放"直接弹出"的方法,
            // 官方设计就是要有一个真实按钮让用户点——这里程序触发它内部那个按钮,
            // 效果等同用户自己点了一下,这是业界通用的做法
            for subview in picker.subviews {
                if let button = subview as? UIButton {
                    button.sendActions(for: .touchUpInside)
                }
            }
            call.resolve()
        }
    }

    private func startObserving() {
        guard !isObserving else { return }
        isObserving = true
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        let observer = Unmanaged.passUnretained(self).toOpaque()
        let callback: CFNotificationCallback = { _, observerPtr, name, _, _ in
            guard let observerPtr = observerPtr, let name = name else { return }
            let plugin = Unmanaged<ScreenSharePlugin>.fromOpaque(observerPtr).takeUnretainedValue()
            plugin.handleDarwinNotification(name.rawValue as String)
        }
        CFNotificationCenterAddObserver(center, observer, callback, xcDarwinFrame as CFString, nil, .deliverImmediately)
        CFNotificationCenterAddObserver(center, observer, callback, xcDarwinStarted as CFString, nil, .deliverImmediately)
        CFNotificationCenterAddObserver(center, observer, callback, xcDarwinStopped as CFString, nil, .deliverImmediately)
    }

    private func handleDarwinNotification(_ name: String) {
        switch name {
        case xcDarwinFrame:
            guard let containerURL = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: xcAppGroupID) else { return }
            let url = containerURL.appendingPathComponent(xcFramePath)
            guard let data = try? Data(contentsOf: url) else { return }
            self.notifyListeners("frame", data: ["b64": data.base64EncodedString()])
        case xcDarwinStarted:
            self.notifyListeners("started", data: [:])
        case xcDarwinStopped:
            self.notifyListeners("stopped", data: [:])
        default:
            break
        }
    }
}
