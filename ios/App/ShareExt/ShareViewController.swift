import UIKit
import UniformTypeIdentifiers

// 分享扩展:在相册/别的App里选中一张照片,系统分享菜单里点"分享到小宸",
// 这里直接把图片发给relay(走跟主App一样的 image_msg WebSocket消息),完全不经过主App进程,
// 不需要 App Group(之前投屏功能踩过这个坑:免费证书签名会把 App Group 权限悄悄阉割掉,
// 这里干脆不用,靠这个扩展自己联网发送,绕开那整个坑)。
// 只给小宸app的iOS这一侧用(小玲是安卓),所以 from/room/secret 直接写死,不用读任何本地配置。
class ShareViewController: UIViewController {
    // 这两个占位符在 Codemagic 构建时由环境变量替换(见 codemagic.yaml),
    // 不把房间密钥明文提交进仓库
    private let room = "__ROOM_ID__"
    private let secret = "__ROOM_SECRET__"
    private let myId = "langchen"
    private let peerId = "xiaoling"
    private let wsURL = URL(string: "wss://web-production-97c5f4a1.up.railway.app")!
    private var task: URLSessionWebSocketTask?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor.black.withAlphaComponent(0.35)
        let label = UILabel()
        label.text = "正在发送到小宸…"
        label.textColor = .white
        label.textAlignment = .center
        label.font = .systemFont(ofSize: 15, weight: .medium)
        label.frame = CGRect(x: 20, y: view.bounds.midY - 20, width: view.bounds.width - 40, height: 40)
        label.autoresizingMask = [.flexibleWidth, .flexibleTopMargin, .flexibleBottomMargin]
        view.addSubview(label)
        handleShare()
    }

    private func handleShare() {
        guard let item = extensionContext?.inputItems.first as? NSExtensionItem,
              let attachment = item.attachments?.first else {
            finish(); return
        }
        let imageType = UTType.image.identifier
        guard attachment.hasItemConformingToTypeIdentifier(imageType) else { finish(); return }
        attachment.loadItem(forTypeIdentifier: imageType, options: nil) { [weak self] data, _ in
            guard let self = self else { return }
            var raw: Data?
            if let url = data as? URL { raw = try? Data(contentsOf: url) }
            else if let img = data as? UIImage { raw = img.jpegData(compressionQuality: 0.8) }
            else if let d = data as? Data { raw = d }
            guard let bytes = raw, let resized = self.resize(bytes) else { self.finish(); return }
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
        let t = URLSession.shared.webSocketTask(with: wsURL)
        task = t
        t.resume()
        guard let helloStr = jsonString(["type": "hello", "room": room, "from": myId, "secret": secret]) else {
            finish(); return
        }
        t.send(.string(helloStr)) { [weak self] err in
            guard let self = self else { return }
            if err != nil { self.finish(); return }
            guard let msgStr = self.jsonString([
                "type": "image_msg", "to": self.peerId, "data": dataUrl, "imid": UUID().uuidString,
            ]) else { self.finish(); return }
            t.send(.string(msgStr)) { _ in
                t.cancel(with: .goingAway, reason: nil)
                self.finish()
            }
        }
    }

    private func jsonString(_ obj: [String: Any]) -> String? {
        guard let data = try? JSONSerialization.data(withJSONObject: obj) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private func finish() {
        DispatchQueue.main.async {
            self.extensionContext?.completeRequest(returningItems: nil, completionHandler: nil)
        }
    }
}
