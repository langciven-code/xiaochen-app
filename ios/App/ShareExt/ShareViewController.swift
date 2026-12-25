import UIKit
import UniformTypeIdentifiers

// 分享扩展:在相册/别的App里选中一张照片,系统分享菜单里点"分享到小宸",
// 这里直接把图片发给relay(走跟主App一样的 image_msg WebSocket消息),完全不经过主App进程,
// 不需要 App Group(之前投屏功能踩过这个坑:免费证书签名会把 App Group 权限悄悄阉割掉,
// 这里干脆不用,靠这个扩展自己联网发送,绕开那整个坑)。
// 只给小宸app的iOS这一侧用(小玲是安卓),所以 from/room/secret 直接写死,不用读任何本地配置。
class ShareViewController: UIViewController, URLSessionWebSocketDelegate {
    // 这两个占位符在 Codemagic 构建时由环境变量替换(见 codemagic.yaml),
    // 不把房间密钥明文提交进仓库
    private let room = "__ROOM_ID__"
    private let secret = "__ROOM_SECRET__"
    private let myId = "langchen"
    private let peerId = "xiaoling"
    private let wsURL = URL(string: "wss://web-production-97c5f4a1.up.railway.app")!
    private var task: URLSessionWebSocketTask?
    private var session: URLSession?
    private var didFinish = false
    private let label = UILabel()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor.black.withAlphaComponent(0.4)
        label.text = "正在发送到小宸…"
        label.numberOfLines = 0
        label.textColor = .white
        label.textAlignment = .center
        label.font = .systemFont(ofSize: 15, weight: .medium)
        label.frame = CGRect(x: 20, y: view.bounds.midY - 30, width: view.bounds.width - 40, height: 60)
        label.autoresizingMask = [.flexibleWidth, .flexibleTopMargin, .flexibleBottomMargin]
        view.addSubview(label)
        // 给够15秒上限,免得扩展进程被系统直接杀掉却没留下任何线索
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in
            self?.finish(message: "超时了,检查一下网络 / relay是不是醒着")
        }
        handleShare()
    }

    private func setStatus(_ text: String) {
        DispatchQueue.main.async { self.label.text = text }
    }

    private func handleShare() {
        guard let item = extensionContext?.inputItems.first as? NSExtensionItem,
              let attachment = item.attachments?.first else {
            finish(message: "没找到图片"); return
        }
        let imageType = UTType.image.identifier
        guard attachment.hasItemConformingToTypeIdentifier(imageType) else {
            finish(message: "这个分享类型不支持(只支持图片)"); return
        }
        attachment.loadItem(forTypeIdentifier: imageType, options: nil) { [weak self] data, error in
            guard let self = self else { return }
            if let error = error { self.finish(message: "读取图片失败: \(error.localizedDescription)"); return }
            var raw: Data?
            if let url = data as? URL { raw = try? Data(contentsOf: url) }
            else if let img = data as? UIImage { raw = img.jpegData(compressionQuality: 0.8) }
            else if let d = data as? Data { raw = d }
            guard let bytes = raw, let resized = self.resize(bytes) else {
                self.finish(message: "图片解码失败"); return
            }
            self.setStatus("连接小宸…")
            self.sendImage(resized)
        }
    }

    private func resize(_ data: Data) -> Data? {
        guard let image = UIImage(data: data) else { return nil }
        let maxSide: CGFloat = 1280
        let longest = max(image.size.width, image.size.height)
        let scale = longest > maxSide ? maxSide / longest : 1
        let newSize = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let renderer = UIGraphicsImageRenderer(size: newSize)
        let resized = renderer.image { _ in image.draw(in: CGRect(origin: .zero, size: newSize)) }
        return resized.jpegData(compressionQuality: 0.75)
    }

    private func sendImage(_ data: Data) {
        let dataUrl = "data:image/jpeg;base64,\(data.base64EncodedString())"
        let s = URLSession(configuration: .default, delegate: self, delegateQueue: nil)
        session = s
        let t = s.webSocketTask(with: wsURL)
        task = t
        t.resume()
        guard let helloStr = jsonString(["type": "hello", "room": room, "from": myId, "secret": secret]) else {
            finish(message: "内部错误(组包失败)"); return
        }
        t.send(.string(helloStr)) { [weak self] err in
            guard let self = self else { return }
            if let err = err { self.finish(message: "连不上: \(err.localizedDescription)"); return }
            self.setStatus("发送图片…")
            guard let msgStr = self.jsonString([
                "type": "image_msg", "to": self.peerId, "data": dataUrl, "imid": UUID().uuidString,
            ]) else { self.finish(message: "内部错误(组包失败)"); return }
            t.send(.string(msgStr)) { [weak self] err in
                guard let self = self else { return }
                if let err = err { self.finish(message: "发送失败: \(err.localizedDescription)"); return }
                // send() 的回调只代表数据交给了底层网络栈,不代表服务器已经收到处理完;
                // 等一下再断开,免得把还没发完的数据截断
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                    t.cancel(with: .goingAway, reason: nil)
                    self.finish(message: "已发送 ✓")
                }
            }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error = error { self.finish(message: "连接断开: \(error.localizedDescription)") }
    }

    private func jsonString(_ obj: [String: Any]) -> String? {
        guard let data = try? JSONSerialization.data(withJSONObject: obj) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private func finish(message: String) {
        if didFinish { return }
        didFinish = true
        DispatchQueue.main.async {
            self.setStatus(message)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.3) {
                self.extensionContext?.completeRequest(returningItems: nil, completionHandler: nil)
            }
        }
    }
}
