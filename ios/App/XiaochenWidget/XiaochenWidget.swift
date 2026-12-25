import WidgetKit
import SwiftUI

// 桌面小组件:不用打开App就能看到"在一起第几天"和小玲的电量/在不在线。
// 跟分享扩展一样,独立进程、不读App Group(这边签名方式拿不到那个权限),
// 数据直接从relay的 /status 接口拉,定期刷新,不依赖主App是不是开着。

let ANNIVERSARY_DATE = "2026-07-31" // 跟pwa.html里的 ANNIVERSARY_DATE 保持一致,改这边记得也改那边
// 构建时由 Codemagic 替换(见 codemagic.yaml),不把房间密钥提交进仓库
let WIDGET_ROOM_ID = "__ROOM_ID__"
let WIDGET_ROOM_SECRET = "__ROOM_SECRET__"
let WIDGET_PEER_ID = "xiaoling"
let WIDGET_PEER_NAME = "小玲"

func loveDaysCount() -> Int {
    let fmt = DateFormatter()
    fmt.dateFormat = "yyyy-MM-dd"
    fmt.timeZone = TimeZone(identifier: "Asia/Shanghai")
    guard let start = fmt.date(from: ANNIVERSARY_DATE) else { return 0 }
    let cal = Calendar(identifier: .gregorian)
    let startDay = cal.startOfDay(for: start)
    let today = cal.startOfDay(for: Date())
    let days = cal.dateComponents([.day], from: startDay, to: today).day ?? 0
    return days + 1
}

struct PeerStatus {
    var online: Bool
    var batteryLevel: Int?
    var charging: Bool
    var screenOn: Bool?   // 小玲是安卓,能拿到真实亮屏状态;对方如果是iOS这里永远是nil(系统不给第三方App这个权限)
}

func fetchPeerStatus(completion: @escaping (PeerStatus?) -> Void) {
    guard var comps = URLComponents(string: "https://web-production-97c5f4a1.up.railway.app/status/\(WIDGET_ROOM_ID)") else {
        completion(nil); return
    }
    comps.queryItems = [URLQueryItem(name: "secret", value: WIDGET_ROOM_SECRET)]
    guard let url = comps.url else { completion(nil); return }
    let task = URLSession.shared.dataTask(with: url) { data, _, _ in
        guard let data = data,
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            completion(nil); return
        }
        let online = (obj["online"] as? [String: Any])?[WIDGET_PEER_ID] != nil
        var level: Int?; var charging = false; var screenOn: Bool?
        if let batt = obj["battery"] as? [String: Any], let peerBatt = batt[WIDGET_PEER_ID] as? [String: Any] {
            level = peerBatt["level"] as? Int
            charging = (peerBatt["charging"] as? Bool) ?? false
        }
        if let scr = obj["screen"] as? [String: Any], let peerScr = scr[WIDGET_PEER_ID] as? [String: Any] {
            screenOn = peerScr["is_on"] as? Bool
        }
        completion(PeerStatus(online: online, batteryLevel: level, charging: charging, screenOn: screenOn))
    }
    task.resume()
}

struct XiaochenEntry: TimelineEntry {
    let date: Date
    let days: Int
    let peerOnline: Bool
    let peerBattery: Int?
    let peerCharging: Bool
    let peerScreenOn: Bool?
}

struct XiaochenProvider: TimelineProvider {
    func placeholder(in context: Context) -> XiaochenEntry {
        XiaochenEntry(date: Date(), days: loveDaysCount(), peerOnline: false, peerBattery: nil, peerCharging: false, peerScreenOn: nil)
    }

    func getSnapshot(in context: Context, completion: @escaping (XiaochenEntry) -> Void) {
        completion(XiaochenEntry(date: Date(), days: loveDaysCount(), peerOnline: false, peerBattery: nil, peerCharging: false, peerScreenOn: nil))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<XiaochenEntry>) -> Void) {
        let days = loveDaysCount()
        fetchPeerStatus { status in
            let entry = XiaochenEntry(
                date: Date(), days: days,
                peerOnline: status?.online ?? false,
                peerBattery: status?.batteryLevel,
                peerCharging: status?.charging ?? false,
                peerScreenOn: status?.screenOn
            )
            // 5分钟刷新一次;iOS自己有预算限制,实际频率可能没这么高,这是能请求到的上限
            let nextRefresh = Date().addingTimeInterval(5 * 60)
            completion(Timeline(entries: [entry], policy: .after(nextRefresh)))
        }
    }
}

struct XiaochenWidgetView: View {
    var entry: XiaochenEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("在一起").font(.system(size: 12)).foregroundColor(Color(red: 0.63, green: 0.54, blue: 0.37))
            Text("\(entry.days)").font(.system(size: 34, weight: .bold)).foregroundColor(Color(red: 0.29, green: 0.22, blue: 0.13))
            Text("天").font(.system(size: 12)).foregroundColor(Color(red: 0.63, green: 0.54, blue: 0.37))
            Spacer()
            HStack(spacing: 5) {
                Circle().fill(entry.peerOnline ? Color.green : Color.gray.opacity(0.5)).frame(width: 7, height: 7)
                Text(WIDGET_PEER_NAME).font(.system(size: 11)).foregroundColor(Color(red: 0.29, green: 0.22, blue: 0.13))
                if let lvl = entry.peerBattery {
                    Text("\(lvl)%\(entry.peerCharging ? "⚡" : "")").font(.system(size: 11)).foregroundColor(Color(red: 0.63, green: 0.54, blue: 0.37))
                }
            }
            if let screenOn = entry.peerScreenOn {
                Text(screenOn ? "📱 正在用手机" : "🔒 锁屏中").font(.system(size: 10)).foregroundColor(Color(red: 0.63, green: 0.54, blue: 0.37))
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .containerBackground(Color(red: 0.98, green: 0.96, blue: 0.94), for: .widget)
    }
}

struct XiaochenWidget: Widget {
    let kind: String = "XiaochenWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: XiaochenProvider()) { entry in
            XiaochenWidgetView(entry: entry)
        }
        .configurationDisplayName("小宸")
        .description("在一起第几天 · TA 在不在线/电量")
        .supportedFamilies([.systemSmall])
    }
}

@main
struct XiaochenWidgetBundle: WidgetBundle {
    var body: some Widget {
        XiaochenWidget()
    }
}
