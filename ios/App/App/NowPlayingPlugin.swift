import Capacitor
import MediaPlayer
import AVFoundation

// "一起听"锁屏/控制中心播放条:用 MPNowPlayingInfoCenter 把当前歌曲信息发布出去,
// 用 MPRemoteCommandCenter 接收锁屏/耳机/控制中心发来的播放/暂停/切歌指令,
// 转成事件回传给JS(pwa.html里再去调真正的 ltTogglePause / ltPlayAdjacent)。
// 这俩API不跨进程、不需要App Group,靠的是App自己declare的"audio"后台模式,
// 跟widget/ShareExtension完全独立,风险很低。
//
// 只读小组件上的切歌/播放暂停按钮也走这里:widget扩展用Darwin通知(CFNotificationCenter)
// "敲一下门",不需要App Group——这几个通知名字跟XiaochenWidget.swift里的必须完全一致,
// 改一边记得改另一边。
private let NP_DARWIN_NEXT = "com.langchen.xiaochen.np.next" as CFString
private let NP_DARWIN_PREVIOUS = "com.langchen.xiaochen.np.previous" as CFString
private let NP_DARWIN_TOGGLE = "com.langchen.xiaochen.np.toggle" as CFString

private func npDarwinCallback(center: CFNotificationCenter?, observer: UnsafeMutableRawPointer?, name: CFNotificationName?, object: UnsafeRawPointer?, userInfo: CFDictionary?) {
    guard let observer = observer, let name = name else { return }
    let plugin = Unmanaged<NowPlayingPlugin>.fromOpaque(observer).takeUnretainedValue()
    switch name.rawValue as String {
    case NP_DARWIN_NEXT as String: plugin.notifyListeners("command", data: ["action": "next"])
    case NP_DARWIN_PREVIOUS as String: plugin.notifyListeners("command", data: ["action": "previous"])
    case NP_DARWIN_TOGGLE as String: plugin.notifyListeners("command", data: ["action": "toggle"])
    default: break
    }
}

@objc(NowPlayingPlugin)
public class NowPlayingPlugin: CAPPlugin, CAPBridgedPlugin {
    public let identifier = "NowPlayingPlugin"
    public let jsName = "NowPlaying"
    public let pluginMethods: [CAPPluginMethod] = [
        CAPPluginMethod(name: "update", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "clear", returnType: CAPPluginReturnPromise),
    ]

    private var didSetupCommands = false

    override public func load() {
        setupRemoteCommands()
        setupDarwinObservers()
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: [])
    }

    private func setupDarwinObservers() {
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        let observer = Unmanaged.passUnretained(self).toOpaque()
        for name in [NP_DARWIN_NEXT, NP_DARWIN_PREVIOUS, NP_DARWIN_TOGGLE] {
            CFNotificationCenterAddObserver(center, observer, npDarwinCallback, name, nil, .deliverImmediately)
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
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        call.resolve()
    }
}

private let WIDGET_LIKE_PEER_NAME_PLACEHOLDER = "小宸"
