import ReplayKit
import UIKit
import CoreImage

// 系统投屏扩展:苹果不让 App 自己偷偷录屏,必须走这个独立进程。
// 它只负责把每一帧画面写进 App Group 共享目录,再用 Darwin 通知喊主 App 来读——
// 这个进程和主 App 是完全分开跑的,不能直接共享内存/直接调用对方代码。
let xcAppGroupID = "group.com.langchen.xiaochen"
let xcFramePath = "screenshare_frame.jpg"
let xcDarwinFrame = "com.langchen.xiaochen.screenshare.frame"
let xcDarwinStarted = "com.langchen.xiaochen.screenshare.started"
let xcDarwinStopped = "com.langchen.xiaochen.screenshare.stopped"

class SampleHandler: RPBroadcastSampleHandler {
    private let ciContext = CIContext()
    private var lastWrite: CFTimeInterval = 0
    // 投屏不需要很高帧率,8fps 省电省流量,够看清对方在干嘛了
    private let minInterval: CFTimeInterval = 1.0 / 8.0

    override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
        postDarwin(xcDarwinStarted)
    }

    override func broadcastFinished() {
        postDarwin(xcDarwinStopped)
    }

    override func processSampleBuffer(_ sampleBuffer: CMSampleBuffer, with sampleBufferType: RPSampleBufferType) {
        guard sampleBufferType == .video else { return }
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
        guard let containerURL = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: xcAppGroupID) else { return }

        let finalURL = containerURL.appendingPathComponent(xcFramePath)
        let tmpURL = containerURL.appendingPathComponent(xcFramePath + ".tmp")
        do {
            try jpeg.write(to: tmpURL, options: .atomic)
            if FileManager.default.fileExists(atPath: finalURL.path) {
                _ = try FileManager.default.replaceItemAt(finalURL, withItemAt: tmpURL)
            } else {
                try FileManager.default.moveItem(at: tmpURL, to: finalURL)
            }
            lastWrite = now
            postDarwin(xcDarwinFrame)
        } catch {
            // 单帧写失败不致命,等下一帧重试就行,没必要让整个投屏崩掉
        }
    }

    private func postDarwin(_ name: String) {
        CFNotificationCenterPostNotification(
            CFNotificationCenterGetDarwinNotifyCenter(),
            CFNotificationName(name as CFString),
            nil, nil, true
        )
    }
}
