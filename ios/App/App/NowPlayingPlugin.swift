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
        CAPPluginMethod(name: "status", returnType: CAPPluginReturnPromise),
    ]

    private var didSetupCommands = false
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private var silentBuffer: AVAudioPCMBuffer?
    private var wantPlaying = false // JS最后一次说的"是否在播",中断恢复后要照着这个state自己续上

    override public func load() {
        setupRemoteCommands()
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: [.mixWithOthers])
        setupSilentKeepAlive()
        setupInterruptionRecovery()
    }

    // 关键:WKWebView里的<audio>标签实际播放音频是在WebKit自己的WebContent子进程里,
    // 跟主App进程的AVAudioSession是两码事——我们在主App这边怎么设置session,
    // 都影响不到真正出声音的那个进程,系统该把锁屏播放条判给谁、该不该让App在后台
    // 保活,看的是"主App进程自己有没有一个真正在播放的音频会话"。
    // 解法是老办法:主App进程自己用AVAudioEngine播一段极小声量的音频(听不出来,
    // 但不是数字静音),这样主App自己就是"正在播放音频的App",锁屏播放条、后台保活
    // 就都跟webview里实际放的那首歌没关系了,只要JS这边告诉我们"正在播"就把这个也播起来。
    private func setupSilentKeepAlive() {
        let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1)!
        let frameCount = AVAudioFrameCount(format.sampleRate) // 1秒一循环
        guard let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount) else { return }
        buf.frameLength = frameCount
        // 实测纯数字静音(全0采样)会被iOS判成"假装在播放"而被系统悄悄掐掉,
        // 表现就是"有时候有有时候没有"——时灵时不灵。换成一段振幅极小的正弦波
        // (真的有信号,只是响度低到人耳听不见),iOS就不会再把它当成作弊的静音了。
        if let data = buf.floatChannelData {
            let freq: Float = 1000, amp: Float = 0.00003
            for i in 0..<Int(frameCount) {
                data[0][i] = amp * sinf(2 * .pi * freq * Float(i) / Float(format.sampleRate))
            }
        }
        silentBuffer = buf
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        engine.mainMixerNode.outputVolume = 1.0 // 响度已经在波形振幅里压得很低了,这里不用再额外调小
    }

    // 实测第一次调用时偶尔会失败(session刚setActive那一瞬间,路由还没真正切换好,
    // engine.start()会抛一次性的错误),之前失败了就直接放弃,导致"锁屏播放条有时候
    // 要点两下才出来"——用户手动点一下控制中心、再点一下App里的播放键,相当于帮我们
    // 又重试了一次。现在失败了就自己延迟重试,不用再靠用户手动点两次。
    private func startSilentKeepAlive(retriesLeft: Int = 3) {
        wantPlaying = true
        guard let buf = silentBuffer else { return }
        do {
            try AVAudioSession.sharedInstance().setActive(true, options: [])
            if !engine.isRunning { try engine.start() }
        } catch {
            if retriesLeft > 0 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                    guard let self = self, self.wantPlaying else { return }
                    self.startSilentKeepAlive(retriesLeft: retriesLeft - 1)
                }
            }
            return
        }
        if !player.isPlaying {
            player.scheduleBuffer(buf, at: nil, options: .loops, completionHandler: nil)
            player.play()
        }
    }

    private func stopSilentKeepAlive() {
        wantPlaying = false
        player.stop()
        engine.stop()
    }

    // 打电话、Siri插话、别的App抢音频这类"中断"过去之后,系统不会帮我们自动把
    // engine续上,得自己监听中断结束通知,该继续播的话自己重新启动一次。
    // 这也是之前"有时候有有时候没有"的另一半原因:中断一结束就彻底哑火了,
    // 一直要等到下一次JS主动调update才会被叫醒。
    private func setupInterruptionRecovery() {
        NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let self = self,
                  let info = note.userInfo,
                  let typeValue = info[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: typeValue)
            else { return }
            if type == .ended && self.wantPlaying {
                try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: [.mixWithOthers])
                self.startSilentKeepAlive()
            }
        }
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
        // iOS 13+ 光设nowPlayingInfo字典不够,还得显式告诉系统"现在是播放态还是暂停态",
        // 不设这个的话系统很多情况下压根不渲染控制中心/锁屏那张卡片——之前一直漏了这一步,
        // 这才是"原生调用明明成功、音频也真在响、但卡片死活不出来"的真正原因。
        MPNowPlayingInfoCenter.default().playbackState = playing ? .playing : .paused
        call.resolve()
    }

    // 没有Mac/Xcode看不了设备日志,只能靠这个从JS那边随时问一句"你现在到底是什么状态",
    // 用toast直接显示在手机屏幕上,比反复猜原因再编译试快得多。
    @objc func status(_ call: CAPPluginCall) {
        let session = AVAudioSession.sharedInstance()
        call.resolve([
            "wantPlaying": wantPlaying,
            "engineRunning": engine.isRunning,
            "playerPlaying": player.isPlaying,
            "sessionCategory": session.category.rawValue,
            "sessionActive": session.isOtherAudioPlaying, // 侧面参考,不是直接的"本会话是否激活"
            "nowPlayingInfoIsNil": MPNowPlayingInfoCenter.default().nowPlayingInfo == nil,
        ])
    }

    @objc func clear(_ call: CAPPluginCall) {
        stopSilentKeepAlive()
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        MPNowPlayingInfoCenter.default().playbackState = .stopped
        try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
        call.resolve()
    }
}

private let WIDGET_LIKE_PEER_NAME_PLACEHOLDER = "小宸"
