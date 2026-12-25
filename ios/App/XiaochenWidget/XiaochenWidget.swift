import WidgetKit
import SwiftUI

// 桌面小组件:不用打开App就能看到"在一起第几天"、小玲的电量/在不在线,
// 大号的还会显示双时区时钟和最合适的通话时间建议。
// 独立进程、不读App Group(这边签名方式拿不到那个权限),数据直接从relay的
// /status 接口拉,定期刷新,不依赖主App是不是开着。

let ANNIVERSARY_DATE = "2026-07-31" // 跟pwa.html里的 ANNIVERSARY_DATE 保持一致,改这边记得也改那边
// 构建时由 Codemagic 替换(见 codemagic.yaml),不把房间密钥提交进仓库
let WIDGET_ROOM_ID = "__ROOM_ID__"
let WIDGET_ROOM_SECRET = "__ROOM_SECRET__"
let WIDGET_PEER_ID = "xiaoling"
let WIDGET_PEER_NAME = "小玲"
let BG_COLOR = Color(red: 0.98, green: 0.96, blue: 0.94)
let MUTED_COLOR = Color(red: 0.63, green: 0.54, blue: 0.37)
let INK_COLOR = Color(red: 0.29, green: 0.22, blue: 0.13)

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

// 没法读到对方手机的真实时区,只能用她共享的经度估算(每15度算1小时),
// 跟pwa.html首页那行时差时钟用的是同一套算法,保持两边数字一致
func peerLocalTime(lng: Double, at date: Date = Date()) -> Date {
    // Calendar.current 在这个widget进程里固定用"本机(郎宸)自己的时区"把Date转成挂钟时分。
    // 要让同一个Calendar读出"对方那边的挂钟时间",得把时刻挪动"对方时区 - 本机时区"这个差值,
    // 而不是直接加对方的绝对偏移(那样会多算一次本机自己的时区,差一个本机UTC偏移量那么多)。
    let peerOffsetHours = (lng / 15).rounded()
    let myOffsetHours = Double(TimeZone.current.secondsFromGMT(for: date)) / 3600
    return date.addingTimeInterval((peerOffsetHours - myOffsetHours) * 3600)
}

func sleepIcon(_ h: Int) -> String { (h >= 23 || h < 7) ? "🌙" : (h >= 7 && h < 12) ? "☀️" : (h >= 12 && h < 18) ? "🌤️" : "🌆" }

// 从现在起24小时内,找双方本地时间都在8:00-23:00(醒着/方便)的第一段,跟pwa.html那套算法一致
struct CallSuggestion { var now: Bool; var myHourLabel: String; var peerHourLabel: String }
func bestCallWindow(peerLng: Double) -> CallSuggestion? {
    let AWAKE: Range<Int> = 8..<23
    let now = Date()
    func myHour(_ d: Date) -> Int { Calendar.current.component(.hour, from: d) }
    func peerHour(_ d: Date) -> Int { Calendar.current.component(.hour, from: peerLocalTime(lng: peerLng, at: d)) }
    if AWAKE.contains(myHour(now)) && AWAKE.contains(peerHour(now)) {
        return CallSuggestion(now: true, myHourLabel: "", peerHourLabel: "")
    }
    for i in 1...24 {
        let t = now.addingTimeInterval(Double(i) * 3600)
        if AWAKE.contains(myHour(t)) && AWAKE.contains(peerHour(t)) {
            let fmt = DateFormatter(); fmt.dateFormat = "M月d日 HH:00"
            return CallSuggestion(now: false, myHourLabel: fmt.string(from: t), peerHourLabel: String(format: "%02d:00", peerHour(t)))
        }
    }
    return nil
}

struct PeerStatus {
    var online: Bool
    var batteryLevel: Int?
    var charging: Bool
    var screenOn: Bool?   // 小玲是安卓,能拿到真实亮屏状态;对方如果是iOS这里永远是nil(系统不给第三方App这个权限)
    var lng: Double?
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
        var level: Int?; var charging = false; var screenOn: Bool?; var lng: Double?
        if let batt = obj["battery"] as? [String: Any], let peerBatt = batt[WIDGET_PEER_ID] as? [String: Any] {
            level = peerBatt["level"] as? Int
            charging = (peerBatt["charging"] as? Bool) ?? false
        }
        if let scr = obj["screen"] as? [String: Any], let peerScr = scr[WIDGET_PEER_ID] as? [String: Any] {
            screenOn = peerScr["is_on"] as? Bool
        }
        if let loc = obj["location"] as? [String: Any], let peerLoc = loc[WIDGET_PEER_ID] as? [String: Any] {
            lng = peerLoc["lng"] as? Double
        }
        completion(PeerStatus(online: online, batteryLevel: level, charging: charging, screenOn: screenOn, lng: lng))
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
    let peerLng: Double?
}

struct XiaochenProvider: TimelineProvider {
    func placeholder(in context: Context) -> XiaochenEntry {
        XiaochenEntry(date: Date(), days: loveDaysCount(), peerOnline: false, peerBattery: nil, peerCharging: false, peerScreenOn: nil, peerLng: nil)
    }

    func getSnapshot(in context: Context, completion: @escaping (XiaochenEntry) -> Void) {
        completion(XiaochenEntry(date: Date(), days: loveDaysCount(), peerOnline: false, peerBattery: nil, peerCharging: false, peerScreenOn: nil, peerLng: nil))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<XiaochenEntry>) -> Void) {
        let days = loveDaysCount()
        fetchPeerStatus { status in
            let entry = XiaochenEntry(
                date: Date(), days: days,
                peerOnline: status?.online ?? false,
                peerBattery: status?.batteryLevel,
                peerCharging: status?.charging ?? false,
                peerScreenOn: status?.screenOn,
                peerLng: status?.lng
            )
            // 5分钟刷新一次;iOS自己有预算限制,实际频率可能没这么高,这是能请求到的上限
            let nextRefresh = Date().addingTimeInterval(5 * 60)
            completion(Timeline(entries: [entry], policy: .after(nextRefresh)))
        }
    }
}

// 小号:只放得下在一起天数 + 对方在线/电量/亮屏
struct SmallWidgetView: View {
    var entry: XiaochenEntry
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("在一起").font(.system(size: 12)).foregroundColor(MUTED_COLOR)
            Text("\(entry.days)").font(.system(size: 34, weight: .bold)).foregroundColor(INK_COLOR)
            Text("天").font(.system(size: 12)).foregroundColor(MUTED_COLOR)
            Spacer()
            HStack(spacing: 5) {
                Circle().fill(entry.peerOnline ? Color.green : Color.gray.opacity(0.5)).frame(width: 7, height: 7)
                Text(WIDGET_PEER_NAME).font(.system(size: 11)).foregroundColor(INK_COLOR)
                if let lvl = entry.peerBattery {
                    Text("\(lvl)%\(entry.peerCharging ? "⚡" : "")").font(.system(size: 11)).foregroundColor(MUTED_COLOR)
                }
            }
            if let screenOn = entry.peerScreenOn {
                Text(screenOn ? "📱 正在用手机" : "🔒 锁屏中").font(.system(size: 10)).foregroundColor(MUTED_COLOR)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

// 中号:天数 + 双时区时钟,左右分栏
struct MediumWidgetView: View {
    var entry: XiaochenEntry
    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("在一起").font(.system(size: 11)).foregroundColor(MUTED_COLOR)
                Text("\(entry.days)天").font(.system(size: 26, weight: .bold)).foregroundColor(INK_COLOR)
                HStack(spacing: 5) {
                    Circle().fill(entry.peerOnline ? Color.green : Color.gray.opacity(0.5)).frame(width: 6, height: 6)
                    if let lvl = entry.peerBattery {
                        Text("\(lvl)%\(entry.peerCharging ? "⚡" : "")").font(.system(size: 10)).foregroundColor(MUTED_COLOR)
                    }
                }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 6) {
                clockRow(label: "你", date: entry.date, icon: nil)
                if let lng = entry.peerLng {
                    let pt = peerLocalTime(lng: lng, at: entry.date)
                    clockRow(label: WIDGET_PEER_NAME, date: pt, icon: sleepIcon(Calendar.current.component(.hour, from: pt)))
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
    func clockRow(label: String, date: Date, icon: String?) -> some View {
        HStack(spacing: 4) {
            if let icon = icon { Text(icon).font(.system(size: 11)) }
            Text(label).font(.system(size: 11)).foregroundColor(MUTED_COLOR)
            Text(timeStr(date)).font(.system(size: 15, weight: .semibold)).foregroundColor(INK_COLOR)
        }
    }
    func timeStr(_ d: Date) -> String {
        let f = DateFormatter(); f.dateFormat = "HH:mm"; return f.string(from: d)
    }
}

// 大号:天数 + 双时区时钟(带作息提示)+ 电量/亮屏 + 最佳通话时间建议
struct LargeWidgetView: View {
    var entry: XiaochenEntry
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text("在一起").font(.system(size: 12)).foregroundColor(MUTED_COLOR)
                Text("\(entry.days)").font(.system(size: 30, weight: .bold)).foregroundColor(INK_COLOR)
                Text("天").font(.system(size: 12)).foregroundColor(MUTED_COLOR)
                Spacer()
                Circle().fill(entry.peerOnline ? Color.green : Color.gray.opacity(0.5)).frame(width: 7, height: 7)
                if let lvl = entry.peerBattery {
                    Text("\(lvl)%\(entry.peerCharging ? "⚡" : "")").font(.system(size: 11)).foregroundColor(MUTED_COLOR)
                }
            }
            Divider()
            HStack {
                clockBlock(label: "你", date: entry.date, icon: sleepIcon(Calendar.current.component(.hour, from: entry.date)))
                Spacer()
                if let lng = entry.peerLng {
                    let pt = peerLocalTime(lng: lng, at: entry.date)
                    clockBlock(label: WIDGET_PEER_NAME, date: pt, icon: sleepIcon(Calendar.current.component(.hour, from: pt)))
                }
            }
            if let screenOn = entry.peerScreenOn {
                Text(screenOn ? "📱 \(WIDGET_PEER_NAME)正在用手机" : "🔒 \(WIDGET_PEER_NAME)锁屏中").font(.system(size: 11)).foregroundColor(MUTED_COLOR)
            }
            Spacer(minLength: 2)
            if let lng = entry.peerLng, let call = bestCallWindow(peerLng: lng) {
                Divider()
                if call.now {
                    Text("📞 现在双方应该都方便,适合视频通话~").font(.system(size: 11)).foregroundColor(INK_COLOR)
                } else {
                    Text("📞 最近合适通话:\(call.myHourLabel)(你)· \(WIDGET_PEER_NAME) \(call.peerHourLabel)").font(.system(size: 11)).foregroundColor(INK_COLOR)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
    func clockBlock(label: String, date: Date, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(icon) \(label)").font(.system(size: 11)).foregroundColor(MUTED_COLOR)
            Text(timeStr(date)).font(.system(size: 22, weight: .bold)).foregroundColor(INK_COLOR)
        }
    }
    func timeStr(_ d: Date) -> String {
        let f = DateFormatter(); f.dateFormat = "HH:mm"; return f.string(from: d)
    }
}

struct XiaochenWidgetView: View {
    @Environment(\.widgetFamily) var family
    var entry: XiaochenEntry

    var body: some View {
        Group {
            switch family {
            case .systemMedium: MediumWidgetView(entry: entry)
            case .systemLarge: LargeWidgetView(entry: entry)
            default: SmallWidgetView(entry: entry)
            }
        }
        .containerBackground(BG_COLOR, for: .widget)
    }
}

struct XiaochenWidget: Widget {
    let kind: String = "XiaochenWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: XiaochenProvider()) { entry in
            XiaochenWidgetView(entry: entry)
        }
        .configurationDisplayName("小宸")
        .description("在一起第几天 · 双时区时钟 · TA 在不在线/电量/通话建议")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

@main
struct XiaochenWidgetBundle: WidgetBundle {
    var body: some Widget {
        XiaochenWidget()
    }
}
