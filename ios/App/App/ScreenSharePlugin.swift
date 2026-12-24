import Capacitor
import ReplayKit
import Network
import UIKit

// 投屏功能的"主App那一半"。
// 第一版靠 App Group 共享文件夹 + Darwin 通知互传,结果免费开发者账号签名
// 把 App Group 这个权限悄悄阉割了,两边进程完全读不到同一份文件。
// 改成本地回环 socket(127.0.0.1):监听一个端口,投屏扩展那边连过来,
// 直接在两个进程之间长连接传数据,不依赖任何需要额外授权的实体权限。
private let xcSharePort: UInt16 = 57931

@objc(ScreenSharePlugin)
public class ScreenSharePlugin: CAPPlugin, CAPBridgedPlugin {
    public let identifier = "ScreenSharePlugin"
    public let jsName = "ScreenShare"
    public let pluginMethods: [CAPPluginMethod] = [
        CAPPluginMethod(name: "showPicker", returnType: CAPPluginReturnPromise)
    ]

    private var pickerView: RPSystemBroadcastPickerView?
    private var listener: NWListener?
    private var activeConnection: NWConnection?
    private var recvBuffer: [UInt8] = []
    private var expectedLength: Int?

    override public func load() {
        startListening()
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

    private func startListening() {
        guard listener == nil else { return }
        do {
            let l = try NWListener(using: .tcp, on: NWEndpoint.Port(rawValue: xcSharePort)!)
            l.newConnectionHandler = { [weak self] conn in
                self?.acceptConnection(conn)
            }
            l.start(queue: .main)
            listener = l
        } catch {
            NSLog("ScreenSharePlugin: failed to start listener: \(error)")
        }
    }

    private func acceptConnection(_ conn: NWConnection) {
        // 同一时间只服务一路投屏,新连接进来就把旧的换掉
        activeConnection?.cancel()
        recvBuffer = []
        expectedLength = nil
        activeConnection = conn
        conn.stateUpdateHandler = { [weak self] state in
            guard let self = self else { return }
            switch state {
            case .ready:
                self.notifyListeners("started", data: [:])
            case .cancelled, .failed:
                if self.activeConnection === conn {
                    self.activeConnection = nil
                    self.notifyListeners("stopped", data: [:])
                }
            default:
                break
            }
        }
        conn.start(queue: .main)
        receiveMore(conn)
    }

    private func receiveMore(_ conn: NWConnection) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self = self else { return }
            if let data = data, !data.isEmpty {
                self.recvBuffer.append(contentsOf: data)
                self.drainBuffer()
            }
            if isComplete || error != nil {
                conn.cancel()
                return
            }
            self.receiveMore(conn)
        }
    }

    private func drainBuffer() {
        while true {
            if expectedLength == nil {
                guard recvBuffer.count >= 4 else { return }
                let b = recvBuffer
                let len = (UInt32(b[0]) << 24) | (UInt32(b[1]) << 16) | (UInt32(b[2]) << 8) | UInt32(b[3])
                expectedLength = Int(len)
                recvBuffer.removeFirst(4)
            }
            guard let need = expectedLength, recvBuffer.count >= need else { return }
            let frameBytes = Array(recvBuffer.prefix(need))
            recvBuffer.removeFirst(need)
            expectedLength = nil
            let data = Data(frameBytes)
            self.notifyListeners("frame", data: ["b64": data.base64EncodedString()])
        }
    }
}
