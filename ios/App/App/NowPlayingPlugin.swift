import Capacitor
import MediaPlayer
import AVFoundation
import UIKit

// "一起听"锁屏/控制中心播放条:之前的做法是让WKWebView的<audio>标签出真正的声音,
// 主App进程另外搞一个AVAudioEngine播"听不见的音频"来骗系统"我有在播放"——
// 结果WKWebView自己的WebContent子进程有一份独立的AVAudioSession,系统到底把
// "Now Playing"判给谁,看的是哪个会话最近被激活,不是看谁的nowPlayingInfo字典更全,
// 所以WebKit那边一直在跟我们抢,播放条才会"有时候有有时候没有/算了还得手动点"。
//
// 真正的解法:iOS上干脆别让<audio>标签出声音了,音频文件下载下来之后,整个真实的
// 播放都交给这里的原生AVPlayer来做——这样主App进程自己就是唯一一个真的在出声音的
// AVAudioSession,不存在"抢"的问题。JS那边改成:下载歌曲字节(网盘鉴权还是在JS这边,
// 原生不用管认证),转base64传进来,这边落地成本地临时文件再用AVPlayer播。
@objc(NowPlayingPlugin)
public class NowPlayingPlugin: CAPPlugin, CAPBridgedPlugin {
    public let identifier = "NowPlayingPlugin"
    public let jsName = "NowPlaying"
    public let pluginMethods: [CAPPluginMethod] = [
        CAPPluginMethod(name: "load", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "play", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "pause", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "seekTo", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "stop", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "getStatus", returnType: CAPPluginReturnPromise),
    ]

    private var didSetupCommands = false
    private var player: AVPlayer?
    private var timeObserver: Any?
    private var loadGen = 0 // 切歌很快时,防止上一首歌的时间回调/播完通知跑到新歌头上
    private var currentTempURL: URL?
    private var title = "", artist = ""
    private var wantPlaying = false // JS最后一次说的"该不该播",锁屏/解锁这类系统级中断结束后按这个自己续上
    private var lastInterruptInfo = "" // 诊断用:记一下最近一次中断的详情,不用再瞎猜

    override public func load() {
        setupRemoteCommands()
        setupInterruptionRecovery()
        setupForegroundRecovery()
    }

    // 拿到的诊断数据显示:锁屏期间收到的是type=began、shouldResume=false,从没见过
    // 对应的type=ended——这说明系统根本不打算用"中断结束"这个信号通知我们恢复
    // (这个App本身在AppDelegate里为了通话功能把全局AVAudioSession设成了playAndRecord+
    // videoChat这种更容易被系统收回的模式,锁屏时被系统直接按"隐私/后台录音"那套规则
    // 摁住了,不会乖乖发ended)。靠AVAudioSession自己的中断通知这条路不可靠,
    // 干脆换一个必定会触发的信号:App从锁屏解锁、回到前台这一刻(didBecomeActive),
    // 不管之前是什么原因停的,只要JS说过"该播",这里就直接把session重新抢回来再续播。
    private func setupForegroundRecovery() {
        NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            // 之前这里卡了个"此刻rate==0才续播"的判断——但didBecomeActive跟系统真正
            // 把播放摁暂停往往不是同一时刻的事,摁暂停经常是在didBecomeActive之后才
            // 落地的,导致这个判断总是"来早了",检查的时候还显示在播,实际上马上就要停了,
            // 结果谁都没管。直接去掉这层判断,只要JS说过该播就一定试一次——
            // resumeAfterInterruption自己已经有0.8秒延时,到那时候该停的也早停了,
            // 该续的也能续上,play()打在已经在播的播放器上也无副作用。
            guard let self = self, self.wantPlaying else { return }
            self.resumeAfterInterruption()
        }
    }

    // 锁屏/解锁瞬间、Face ID提示音、来电这类"系统中断"会让AVPlayer被动暂停一下,
    // 中断一结束系统不会帮我们自动续上,得自己监听、该播的话自己重新play()。
    // 上一版重试间隔太短(0.4s连发4次),失败的时候每次重试都会出一下"咔"的一声——
    // 这次改成只试一次、等得更久一点,并且把中断的原始信息记下来,下次还不行就
    // 能直接看数据而不是再靠猜。
    private func setupInterruptionRecovery() {
        NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let self = self,
                  let info = note.userInfo,
                  let typeValue = info[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: typeValue)
            else { return }
            let optionsRaw = (info[AVAudioSessionInterruptionOptionKey] as? UInt) ?? 0
            let shouldResume = AVAudioSession.InterruptionOptions(rawValue: optionsRaw).contains(.shouldResume)
            self.lastInterruptInfo = "type=\(type == .began ? "began" : "ended") shouldResume=\(shouldResume) wantPlaying=\(self.wantPlaying)"
            if type == .ended && self.wantPlaying {
                self.resumeAfterInterruption()
            }
        }
    }

    private func resumeAfterInterruption() {
        guard wantPlaying else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            guard let self = self, self.wantPlaying, let p = self.player else { return }
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: [])
            try? AVAudioSession.sharedInstance().setActive(true, options: [])
            p.play()
            self.updateNowPlayingState()
            self.lastInterruptInfo += " resumedRate=\(p.rate)"
        }
    }

    private func setupRemoteCommands() {
        guard !didSetupCommands else { return }
        didSetupCommands = true
        let center = MPRemoteCommandCenter.shared()

        center.playCommand.isEnabled = true
        center.playCommand.addTarget { [weak self] _ in
            self?.wantPlaying = true
            self?.player?.play()
            self?.updateNowPlayingState()
            self?.notifyListeners("command", data: ["action": "play"])
            return .success
        }
        center.pauseCommand.isEnabled = true
        center.pauseCommand.addTarget { [weak self] _ in
            self?.wantPlaying = false
            self?.player?.pause()
            self?.updateNowPlayingState()
            self?.notifyListeners("command", data: ["action": "pause"])
            return .success
        }
        center.togglePlayPauseCommand.isEnabled = true
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            guard let self = self, let p = self.player else { return .success }
            if p.rate == 0 { self.wantPlaying = true; p.play() } else { self.wantPlaying = false; p.pause() }
            self.updateNowPlayingState()
            self.notifyListeners("command", data: ["action": "toggle"])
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
            guard let self = self, let e = event as? MPChangePlaybackPositionCommandEvent else { return .success }
            self.player?.seek(to: CMTime(seconds: e.positionTime, preferredTimescale: 1000))
            self.updateNowPlayingState()
            self.notifyListeners("command", data: ["action": "seek", "positionMs": Int(e.positionTime * 1000)])
            return .success
        }
    }

    // JS切歌时调这个:base64是已经鉴权下载好的完整音频字节,这边落地成临时文件,
    // 交给AVPlayer播——落地成文件是因为AVPlayer要吃URL,base64/Data没法直接喂给它。
    @objc func load(_ call: CAPPluginCall) {
        guard let base64 = call.getString("base64"), let data = Data(base64Encoded: base64) else {
            call.reject("音频数据解码失败")
            return
        }
        let mime = call.getString("mime") ?? "audio/mpeg"
        title = call.getString("title") ?? ""
        artist = call.getString("artist") ?? "小宸"
        let ext = mime.contains("wav") ? "wav" : (mime.contains("mp4") || mime.contains("m4a") ? "m4a" : (mime.contains("ogg") ? "ogg" : "mp3"))

        loadGen += 1
        let myGen = loadGen
        let tmpURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "." + ext)
        do {
            try data.write(to: tmpURL)
        } catch {
            call.reject("写临时文件失败: \(error.localizedDescription)")
            return
        }
        // 上一首歌的临时文件没用了,清掉,不然一直攒在temp目录里
        if let old = currentTempURL { try? FileManager.default.removeItem(at: old) }
        currentTempURL = tmpURL

        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: [])
        try? AVAudioSession.sharedInstance().setActive(true, options: [])

        if let obs = timeObserver, let oldPlayer = player {
            oldPlayer.removeTimeObserver(obs)
            timeObserver = nil
        }
        let item = AVPlayerItem(url: tmpURL)
        let newPlayer = AVPlayer(playerItem: item)
        player = newPlayer
        timeObserver = newPlayer.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main
        ) { [weak self] _ in
            guard let self = self, myGen == self.loadGen else { return }
            self.pushTimeUpdate()
        }
        NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main
        ) { [weak self] _ in
            guard let self = self, myGen == self.loadGen else { return }
            self.notifyListeners("ended", data: [:])
        }
        updateNowPlayingState()
        call.resolve()
    }

    @objc func play(_ call: CAPPluginCall) {
        wantPlaying = true
        player?.play()
        updateNowPlayingState()
        call.resolve()
    }

    @objc func pause(_ call: CAPPluginCall) {
        wantPlaying = false
        player?.pause()
        updateNowPlayingState()
        call.resolve()
    }

    @objc func seekTo(_ call: CAPPluginCall) {
        let sec = call.getDouble("positionSec") ?? 0
        player?.seek(to: CMTime(seconds: sec, preferredTimescale: 1000))
        pushTimeUpdate()
        call.resolve()
    }

    @objc func stop(_ call: CAPPluginCall) {
        wantPlaying = false
        player?.pause()
        player = nil
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        MPNowPlayingInfoCenter.default().playbackState = .stopped
        try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
        if let old = currentTempURL {
            try? FileManager.default.removeItem(at: old)
            currentTempURL = nil
        }
        call.resolve()
    }

    // 没法接Mac看日志,靠这个从JS随时问一句原生这边AVPlayer的真实状态,方便隔着锁屏核对
    @objc func getStatus(_ call: CAPPluginCall) {
        guard let p = player else {
            call.resolve(["hasPlayer": false, "lastInterrupt": lastInterruptInfo])
            return
        }
        let cur = p.currentTime().seconds
        let dur = p.currentItem?.duration.seconds ?? 0
        call.resolve([
            "hasPlayer": true,
            "currentTime": cur.isFinite ? cur : 0,
            "duration": dur.isFinite ? dur : 0,
            "playing": p.rate != 0,
            "sessionCategory": AVAudioSession.sharedInstance().category.rawValue,
            "lastInterrupt": lastInterruptInfo,
        ])
    }

    private func pushTimeUpdate() {
        guard let p = player else { return }
        let cur = p.currentTime().seconds
        let dur = p.currentItem?.duration.seconds ?? 0
        let curOk = cur.isFinite ? cur : 0
        let durOk = dur.isFinite ? dur : 0
        notifyListeners("timeUpdate", data: [
            "currentTime": curOk,
            "duration": durOk,
            "playing": p.rate != 0,
        ])
        updateNowPlayingState(elapsed: curOk, duration: durOk)
    }

    private func updateNowPlayingState(elapsed: Double? = nil, duration: Double? = nil) {
        guard let p = player else { return }
        var info = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
        info[MPMediaItemPropertyTitle] = title
        info[MPMediaItemPropertyArtist] = artist
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = elapsed ?? p.currentTime().seconds
        let d = duration ?? p.currentItem?.duration.seconds
        if let d = d, d.isFinite { info[MPMediaItemPropertyPlaybackDuration] = d }
        info[MPNowPlayingInfoPropertyPlaybackRate] = p.rate
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState = p.rate != 0 ? .playing : .paused
    }
}
