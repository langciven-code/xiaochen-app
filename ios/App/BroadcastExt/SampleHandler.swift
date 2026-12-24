import ReplayKit
import UIKit
import CoreImage
import Network

// 系统投屏扩展:苹果不让 App 自己偷偷录屏,必须走这个独立进程。
// 第一版用 App Group 共享文件夹传画面,结果免费开发者账号签名把这个权限
// 悄悄阉割掉了(装上不报错,但两边进程读写同一个共享目录完全不通)。
// 改用本地回环 socket(127.0.0.1)直连主 App——这条路是普通网络连接,
// 不需要任何实体权限,免费账号也不会被阉割。
private let xcSharePort: UInt16 = 57931

class SampleHandler: RPBroadcastSampleHandler {
    private let ciContext = CIContext()
    private var lastWrite: CFTimeInterval = 0
    // 投屏不需要很高帧率,8fps 省电省流量,够看清对方在干嘛了
    private let minInterval: CFTimeInterval = 1.0 / 8.0
    private var connection: NWConnection?
    private var connectionReady = false

    override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
        let conn = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: xcSharePort)!, using: .tcp)
        conn.stateUpdateHandler = { [weak self] state in
            if case .ready = state { self?.connectionReady = true }
        }
        conn.start(queue: .main)
        connection = conn
    }

    override func broadcastFinished() {
        connection?.cancel()
        connection = nil
        connectionReady = false
    }

    override func processSampleBuffer(_ sampleBuffer: CMSampleBuffer, with sampleBufferType: RPSampleBufferType) {
        guard sampleBufferType == .video else { return }
        guard connectionReady, let connection = connection else { return }
        let now = CACurrentMediaTime()
        guard now - lastWrite >= minInterval else { return }
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }

        let ciImage = CIImage(cvPixelBuffer: pixelBuffer)
        let width = ciImage.extent.width
        guard width > 0 else { return }
        // 缩小到最长边 720,原始分辨率对投屏来说没必要,白白耗流量耗CPU
        let scale = min(1.0, 720.0 / width)
        let scaled = scale < 1.0 ? ciImage.transformed(by: CGAffineTransform(scaleX: scale, y: scale)) : ciImage
        guard let cgImage = ciContext.createCGImage(scaled, from: scaled.extent) else { return }
        let uiImage = UIImage(cgImage: cgImage)
        guard let jpeg = uiImage.jpegData(compressionQuality: 0.5) else { return }

        var lenBE = UInt32(jpeg.count).bigEndian
        var payload = Data(bytes: &lenBE, count: 4)
        payload.append(jpeg)
        connection.send(content: payload, completion: .contentProcessed({ _ in }))
        lastWrite = now
    }
}
