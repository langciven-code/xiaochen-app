import Capacitor
import MediaPlayer
import AVFoundation

// "一起听"锁屏/控制中心播放条:用 MPNowPlayingInfoCenter 把当前歌曲信息发布出去,
// 用 MPRemoteCommandCenter 接收锁屏/耳机/控制中心发来的播放/暂停/切歌指令,
// 转成事件回传给JS(pwa.html里再去调真正的 ltTogglePause / ltPlayAdjacent)。
// 这俩API不跨进程、不需要App Group,靠的是App自己declare的"audio"后台模式,
// 跟widget/ShareExtension完全独立,风险很低。
//
// (只读小组件上原本想做切歌/播放暂停按钮,用Darwin通知"敲门"主App——实测不可靠,已放弃,
// widget那边改成纯显示了。)

@objc(NowPlayingPlugin)
public class NowPlayingPlugin: CAPPlugin, CAPBridgedPlugin {
    public let identifier = "NowPlayingPlugin"
    public let jsName = "NowPlaying"
    public let pluginMethods: [CAPPluginMethod] = [
        CAPPluginMethod(name: "update", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "clear", returnType: CAPPluginReturnPromise),
    ]

    private var didSetupCommands = false
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private var silentBuffer: AVAudioPCMBuffer?

    override public func load() {
        setupRemoteCommands()
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: [.mixWithOthers])
        setupSilentKeepAlive()
    }

    // 关键:WKWebView里的<audio>标签实际播放音频是在WebKit自己的WebContent子进程里,
    // 跟主App进程的AVAudioSession是两码事——我们在主App这边怎么设置session,
    // 都影响不到真正出声音的那个进程,系统该把锁屏播放条判给谁、该不该让App在后台
    // 保活,看的是"主App进程自己有没有一个真正在播放的音频会话"。
    // 解法是老办法:主App进程自己用AVAudioEngine播一段静音(不发出声音),
    // 这样主App自己就是"正在播放音频的App",锁屏播放条、后台保活就都跟webview
    // 里实际放的那首歌没关系了,只要JS这边告诉我们"正在播"就把这个静音也播起来。
    // 静音是代码里现生成的一小段PCM静音buffer,不需要打包音频文件进Xcode工程,
    // 也就不会重蹈"插件忘记加进工程"那个坑。
    private func setupSilentKeepAlive() {
        let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1)!
        let frameCount = AVAudioFrameCount(format.sampleRate) // 1秒静音,循环播放
        guard let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount) else { return }
        buf.frameLength = frameCount
        if let data = buf.floatChannelData { memset(data[0], 0, Int(frameCount) * MemoryLayout<Float>.size) }
        silentBuffer = buf
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        engine.mainMixerNode.outputVolume = 0.0001 // 实际静音,但要>0,有些系统版本对音量为0的会话判定不算"真的在播"
    }

    private func startSilentKeepAlive() {
        guard let buf = silentBuffer else { return }
        if !engine.isRunning { try? engine.start() }
        if !player.isPlaying {
            player.scheduleBuffer(buf, at: nil, options: .loops, completionHandler: nil)
            player.play()
        }
    }

    private func stopSilentKeepAlive() {
        player.stop()
        engine.stop()
    }

    private func setupRemoteCommands() {
        guard !didSetupCommands else { return }
        didSetupCommands = true
        let center = MPRemoteCommandCenter.shared()

        center.playCommand.isEnabled = true
        center.playCommand.addTarget { [weak self] _ in
            self?.notifyListeners("command", data: ["action": "play"])
            return .success
        }
        center.pauseCommand.isEnabled = true
        center.pauseCommand.addTarget { [weak self] _ in
            self?.notifyListeners("command", data: ["action": "pause"])
            return .success
        }
        center.togglePlayPauseCommand.isEnabled = true
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            self?.notifyListeners("command", data: ["action": "toggle"])
            return .success
        }
        center.nextTrackCommand.isEnabled = true
        center.nextTrackCommand.addTarget { [weak self] _ in
            self?.notifyListeners("command", data: ["action": "next"])
            return .success
        }
        center.previousTrackCommand.isEnabled = true
        center.previousTrackCommand.addTarget { [weak self] _ in
            self?.notifyListeners("command", data: ["action": "previous"])
            return .success
        }
        center.changePlaybackPositionCommand.isEnabled = true
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            if let e = event as? MPChangePlaybackPositionCommandEvent {
                self?.notifyListeners("command", data: ["action": "seek", "positionMs": Int(e.positionTime * 1000)])
            }
            return .success
        }
    }

    // JS每次切歌/播放/暂停/进度更新都调这个,把当前状态同步进锁屏/控制中心
    @objc func update(_ call: CAPPluginCall) {
        let title = call.getString("title") ?? ""
        let artist = call.getString("artist") ?? WIDGET_LIKE_PEER_NAME_PLACEHOLDER
        let durationSec = call.getDouble("durationSec") ?? 0
        let positionSec = call.getDouble("positionSec") ?? 0
        let playing = call.getBool("playing") ?? false

        // 系统只在"这个App的音频会话真的是激活状态"时才会把Now Playing卡片放进控制中心/锁屏——
        // 之前这里从来没激活过session,只设置了category,所以nowPlayingInfo设了也没用,
        // 播放条根本不会出现。这是播放条没显示的第一个原因。
        //
        // 第二个原因:WKWebView里的<audio>标签播放时,WebKit自己会去动态接管/重设共享的
        // AVAudioSession(有时候会把category改回ambient之类的),我们在load()里只设置了
        // 一次category,之后WebKit一旦插手就被覆盖掉了,静默失效。所以这里每次update都要
        // 重新把category也断言一遍,不能只activate,确保WebKit抢完之后我们能抢回来。
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: [.mixWithOthers])
        try? AVAudioSession.sharedInstance().setActive(true, options: [])
        if playing { startSilentKeepAlive() } else { stopSilentKeepAlive() }

        let info: [String: Any] = [
            MPMediaItemPropertyTitle: title,
            MPMediaItemPropertyArtist: artist,
            MPMediaItemPropertyPlaybackDuration: durationSec,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: positionSec,
            MPNowPlayingInfoPropertyPlaybackRate: playing ? 1.0 : 0.0,
        ]
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        call.resolve()
    }

    @objc func clear(_ call: CAPPluginCall) {
        stopSilentKeepAlive()
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
        call.resolve()
    }
}

private let WIDGET_LIKE_PEER_NAME_PLACEHOLDER = "小宸"
