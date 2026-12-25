import WidgetKit
import SwiftUI
import AppIntents

// 桌面小组件:不用打开App就能看到"在一起第几天"、小玲的电量/在不在线,
// 大号的还会显示双时区时钟、对方天气和两人距离。
// 独立进程、不读App Group(这边签名方式拿不到那个权限),数据直接从relay的
// /status 和 /weather 接口拉,定期刷新,不依赖主App是不是开着。

let ANNIVERSARY_DATE = "2026-07-31" // 跟pwa.html里的 ANNIVERSARY_DATE 保持一致,改这边记得也改那边
// 构建时由 Codemagic 替换(见 codemagic.yaml),不把房间密钥提交进仓库
let WIDGET_ROOM_ID = "__ROOM_ID__"
let WIDGET_ROOM_SECRET = "__ROOM_SECRET__"
let WIDGET_MY_ID = "langchen"
let WIDGET_PEER_ID = "xiaoling"
let WIDGET_PEER_NAME = "小玲"

// 方案A视觉:暖米底 + 奶油卡片 + 渐变图标徽章
let BG_COLOR = Color(red: 0.98, green: 0.96, blue: 0.94)
let CARD_COLOR = Color(red: 1.0, green: 0.99, blue: 0.97)
let MUTED_COLOR = Color(red: 0.63, green: 0.54, blue: 0.37)
let INK_COLOR = Color(red: 0.29, green: 0.22, blue: 0.13)
let ACCENT_A = Color(red: 0.93, green: 0.55, blue: 0.38) // 暖橙,白天色调
let ACCENT_B = Color(red: 0.95, green: 0.72, blue: 0.35) // 金黄
let NIGHT_BG = Color(red: 0.16, green: 0.17, blue: 0.27) // 夜间时钟块的深色背景
let NIGHT_INK = Color(red: 0.88, green: 0.88, blue: 0.95)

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

func isDaytime(_ h: Int) -> Bool { h >= 7 && h < 19 }
func sleepIcon(_ h: Int) -> String { (h >= 23 || h < 7) ? "🌙" : (h >= 7 && h < 12) ? "☀️" : (h >= 12 && h < 18) ? "🌤️" : "🌆" }

// 两人经纬度算直线距离(haversine,公里)
func distanceKm(lat1: Double, lng1: Double, lat2: Double, lng2: Double) -> Double {
    let R = 6371.0
    let dLat = (lat2 - lat1) * .pi / 180
    let dLng = (lng2 - lng1) * .pi / 180
    let a = sin(dLat/2) * sin(dLat/2) + cos(lat1 * .pi / 180) * cos(lat2 * .pi / 180) * sin(dLng/2) * sin(dLng/2)
    let c = 2 * atan2(sqrt(a), sqrt(1-a))
    return R * c
}

struct PeerStatus {
    var online: Bool
    var batteryLevel: Int?
    var charging: Bool
    var screenOn: Bool?   // 小玲是安卓,能拿到真实亮屏状态;对方如果是iOS这里永远是nil(系统不给第三方App这个权限)
    var lat: Double?
    var lng: Double?
    var myLat: Double?
    var myLng: Double?
}

struct WeatherInfo { var weather: String; var temp: String }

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
        var lat: Double?; var lng: Double?; var myLat: Double?; var myLng: Double?
        if let batt = obj["battery"] as? [String: Any], let peerBatt = batt[WIDGET_PEER_ID] as? [String: Any] {
            level = peerBatt["level"] as? Int
            charging = (peerBatt["charging"] as? Bool) ?? false
        }
        if let scr = obj["screen"] as? [String: Any], let peerScr = scr[WIDGET_PEER_ID] as? [String: Any] {
            screenOn = peerScr["is_on"] as? Bool
        }
        if let loc = obj["location"] as? [String: Any] {
            if let peerLoc = loc[WIDGET_PEER_ID] as? [String: Any] {
                lat = peerLoc["lat"] as? Double; lng = peerLoc["lng"] as? Double
            }
            if let myLoc = loc[WIDGET_MY_ID] as? [String: Any] {
                myLat = myLoc["lat"] as? Double; myLng = myLoc["lng"] as? Double
            }
        }
        completion(PeerStatus(online: online, batteryLevel: level, charging: charging, screenOn: screenOn, lat: lat, lng: lng, myLat: myLat, myLng: myLng))
    }
    task.resume()
}

func fetchPeerWeather(lat: Double, lng: Double, completion: @escaping (WeatherInfo?) -> Void) {
    guard var comps = URLComponents(string: "https://web-production-97c5f4a1.up.railway.app/weather") else {
        completion(nil); return
    }
    comps.queryItems = [
        URLQueryItem(name: "secret", value: WIDGET_ROOM_SECRET),
        URLQueryItem(name: "lat", value: String(lat)),
        URLQueryItem(name: "lng", value: String(lng)),
    ]
    guard let url = comps.url else { completion(nil); return }
    let task = URLSession.shared.dataTask(with: url) { data, _, _ in
        guard let data = data,
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let w = obj["weather"] as? String, let t = obj["temperature"] as? String else {
            completion(nil); return
        }
        completion(WeatherInfo(weather: w, temp: t))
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
    let peerLat: Double?
    let peerLng: Double?
    let distanceKm: Double?
    let weather: WeatherInfo?
}

struct XiaochenProvider: TimelineProvider {
    func placeholder(in context: Context) -> XiaochenEntry {
        XiaochenEntry(date: Date(), days: loveDaysCount(), peerOnline: false, peerBattery: nil, peerCharging: false, peerScreenOn: nil, peerLat: nil, peerLng: nil, distanceKm: nil, weather: nil)
    }

    func getSnapshot(in context: Context, completion: @escaping (XiaochenEntry) -> Void) {
        completion(XiaochenEntry(date: Date(), days: loveDaysCount(), peerOnline: false, peerBattery: nil, peerCharging: false, peerScreenOn: nil, peerLat: nil, peerLng: nil, distanceKm: nil, weather: nil))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<XiaochenEntry>) -> Void) {
        let days = loveDaysCount()
        fetchPeerStatus { status in
            var dist: Double? = nil
            if let pLat = status?.lat, let pLng = status?.lng, let mLat = status?.myLat, let mLng = status?.myLng {
                dist = distanceKm(lat1: mLat, lng1: mLng, lat2: pLat, lng2: pLng)
            }
            func finish(_ weather: WeatherInfo?) {
                let entry = XiaochenEntry(
                    date: Date(), days: days,
                    peerOnline: status?.online ?? false,
                    peerBattery: status?.batteryLevel,
                    peerCharging: status?.charging ?? false,
                    peerScreenOn: status?.screenOn,
                    peerLat: status?.lat, peerLng: status?.lng,
                    distanceKm: dist, weather: weather
                )
                // 5分钟刷新一次;iOS自己有预算限制,实际频率可能没这么高,这是能请求到的上限
                let nextRefresh = Date().addingTimeInterval(5 * 60)
                completion(Timeline(entries: [entry], policy: .after(nextRefresh)))
            }
            if context.family == .systemLarge, let pLat = status?.lat, let pLng = status?.lng {
                fetchPeerWeather(lat: pLat, lng: pLng) { w in finish(w) }
            } else {
                finish(nil)
            }
        }
    }
}

// 渐变图标徽章:方案A的标志性视觉元素,每个统计项前面一个小圆徽章
func iconBadge(_ emoji: String, size: CGFloat, colors: [Color]) -> some View {
    ZStack {
        Circle().fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
        Text(emoji).font(.system(size: size * 0.52))
    }
    .frame(width: size, height: size)
}

// 右上角一个半透明装饰圆,方案A的背景识别元素——缩小、挪到更靠角落,
// 避免把内容往左挤变成视觉上"整体偏右"
struct DecorCircle: View {
    var body: some View {
        Circle()
            .fill(ACCENT_B.opacity(0.14))
            .frame(width: 90, height: 90)
            .offset(x: 34, y: -34)
    }
}

// 最近纪念日倒计时(100天倍数 / 周年),跟pwa.html首页的nearestAnniv()同一套算法;
// App里自定义的纪念日存在本机,widget这边读不到,所以只算这两类
func nearestAnniversary(days: Int) -> (name: String, daysLeft: Int)? {
    if days < 1 { return nil }
    var candidates: [(String, Int)] = []
    let next100 = ((days + 1) / 100 + 1) * 100
    if next100 > days { candidates.append(("\(next100)天纪念日", next100 - days)) }
    let next365 = ((days + 1) / 365 + 1) * 365
    if next365 > days { candidates.append(("\(next365/365)周年纪念日", next365 - days)) }
    return candidates.min(by: { $0.1 < $1.1 }).map { (name: $0.0, daysLeft: $0.1) }
}

// 小号:数字为主,在一起天数占主体,下方一行在线/电量/亮屏
struct SmallWidgetView: View {
    var entry: XiaochenEntry
    var body: some View {
        ZStack(alignment: .topTrailing) {
            DecorCircle()
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    iconBadge("💕", size: 20, colors: [ACCENT_A, ACCENT_B])
                    Text("在一起").font(.system(size: 12)).foregroundColor(MUTED_COLOR)
                }
                Text("\(entry.days)").font(.system(size: 40, weight: .heavy)).foregroundColor(INK_COLOR)
                Text("天").font(.system(size: 12)).foregroundColor(MUTED_COLOR)
                Spacer()
                HStack(spacing: 5) {
                    Circle().fill(entry.peerOnline ? Color.green : Color.gray.opacity(0.5)).frame(width: 7, height: 7)
                    Text(WIDGET_PEER_NAME).font(.system(size: 11, weight: .medium)).foregroundColor(INK_COLOR)
                    if let lvl = entry.peerBattery {
                        Text("\(lvl)%\(entry.peerCharging ? "⚡" : "")").font(.system(size: 11)).foregroundColor(MUTED_COLOR)
                    }
                }
                if let screenOn = entry.peerScreenOn {
                    Text(screenOn ? "📱 使用中" : "🔒 锁屏中").font(.system(size: 10)).foregroundColor(MUTED_COLOR)
                }
            }
            .padding(14)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

// 中号:左边A的统计面板(天数+在线+电量),右边B式双时区时钟——
// 每个人的时钟块背景颜色各自独立地按自己当下是白天还是黑夜决定,不是固定左浅右深
struct MediumWidgetView: View {
    var entry: XiaochenEntry
    var body: some View {
        ZStack(alignment: .topTrailing) {
            DecorCircle()
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    iconBadge("💕", size: 22, colors: [ACCENT_A, ACCENT_B])
                    Text("在一起").font(.system(size: 11)).foregroundColor(MUTED_COLOR)
                    Text("\(entry.days)天").font(.system(size: 28, weight: .heavy)).foregroundColor(INK_COLOR)
                    HStack(spacing: 5) {
                        Circle().fill(entry.peerOnline ? Color.green : Color.gray.opacity(0.5)).frame(width: 6, height: 6)
                        Text(WIDGET_PEER_NAME).font(.system(size: 10)).foregroundColor(MUTED_COLOR)
                        if let lvl = entry.peerBattery {
                            Text("\(lvl)%\(entry.peerCharging ? "⚡" : "")").font(.system(size: 10)).foregroundColor(MUTED_COLOR)
                        }
                    }
                }
                Spacer(minLength: 8)
                VStack(spacing: 6) {
                    clockTile(label: "你", date: entry.date)
                    if let lng = entry.peerLng {
                        clockTile(label: WIDGET_PEER_NAME, date: peerLocalTime(lng: lng, at: entry.date))
                    }
                }
                .frame(width: 136)
            }
            .padding(14)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
    func clockTile(label: String, date: Date) -> some View {
        let h = Calendar.current.component(.hour, from: date)
        let day = isDaytime(h)
        return HStack(spacing: 5) {
            Text(sleepIcon(h)).font(.system(size: 11))
            Text(label).font(.system(size: 10)).foregroundColor(day ? MUTED_COLOR : NIGHT_INK.opacity(0.7)).lineLimit(1)
            Spacer(minLength: 2)
            Text(timeStr(date)).font(.system(size: 13, weight: .bold)).foregroundColor(day ? INK_COLOR : NIGHT_INK).lineLimit(1).fixedSize()
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 10).fill(day ? CARD_COLOR : NIGHT_BG))
    }
    func timeStr(_ d: Date) -> String {
        let f = DateFormatter(); f.dateFormat = "HH:mm"; return f.string(from: d)
    }
}

// 大号:天数+在线状态,双时区时钟(昼夜配色),电量+锁屏/亮屏合并一行,天气,两人距离
struct LargeWidgetView: View {
    var entry: XiaochenEntry
    var body: some View {
        ZStack(alignment: .topTrailing) {
            DecorCircle()
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 8) {
                    iconBadge("💕", size: 24, colors: [ACCENT_A, ACCENT_B])
                    Text("在一起").font(.system(size: 12)).foregroundColor(MUTED_COLOR)
                    Text("\(entry.days)").font(.system(size: 32, weight: .heavy)).foregroundColor(INK_COLOR)
                    Text("天").font(.system(size: 12)).foregroundColor(MUTED_COLOR)
                    Spacer()
                    Circle().fill(entry.peerOnline ? Color.green : Color.gray.opacity(0.5)).frame(width: 8, height: 8)
                    Text(entry.peerOnline ? "在线" : "离线").font(.system(size: 11)).foregroundColor(MUTED_COLOR)
                }
                Divider()
                HStack(spacing: 12) {
                    clockBlock(label: "你", date: entry.date)
                    if let lng = entry.peerLng {
                        clockBlock(label: WIDGET_PEER_NAME, date: peerLocalTime(lng: lng, at: entry.date))
                    }
                    Spacer()
                }
                HStack(spacing: 14) {
                    if let lvl = entry.peerBattery {
                        statChip(icon: lvl > 20 ? "🔋" : "🪫", text: "\(lvl)%\(entry.peerCharging ? "⚡" : "")")
                    }
                    if let screenOn = entry.peerScreenOn {
                        statChip(icon: screenOn ? "📱" : "🔒", text: screenOn ? "使用中" : "锁屏中")
                    }
                }
                Divider()
                HStack(spacing: 18) {
                    if let w = entry.weather {
                        statChip(icon: "🌤️", text: "\(WIDGET_PEER_NAME) \(w.weather) \(w.temp)℃")
                    } else {
                        statChip(icon: "🌤️", text: "天气获取中…")
                    }
                    if let d = entry.distanceKm {
                        statChip(icon: "📍", text: d < 1 ? "相距 \(Int(d*1000))米" : "相距 \(Int(d))公里")
                    }
                }
                if let anniv = nearestAnniversary(days: entry.days) {
                    Divider()
                    statChip(icon: "📅", text: "距\(anniv.name)还有\(anniv.daysLeft)天")
                }
            }
            .padding(16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
    func clockBlock(label: String, date: Date) -> some View {
        let h = Calendar.current.component(.hour, from: date)
        let day = isDaytime(h)
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Text(sleepIcon(h)).font(.system(size: 12))
                Text(label).font(.system(size: 11)).foregroundColor(day ? MUTED_COLOR : NIGHT_INK.opacity(0.7))
            }
            Text(timeStr(date)).font(.system(size: 22, weight: .heavy)).foregroundColor(day ? INK_COLOR : NIGHT_INK)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 12).fill(day ? CARD_COLOR : NIGHT_BG))
    }
    func statChip(icon: String, text: String) -> some View {
        HStack(spacing: 4) {
            Text(icon).font(.system(size: 12))
            Text(text).font(.system(size: 11, weight: .medium)).foregroundColor(INK_COLOR)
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
        .description("在一起第几天 · 双时区时钟 · TA 在不在线/电量/天气/距离")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

// ===== 一起听:只读小组件 + 切歌/播放暂停按钮 =====
// 按钮不走网络也不走relay:widget扩展跟主App是同一台手机上的两个进程,没有App Group,
// 但不需要App Group也能做进程间"敲一下门"——系统级的Darwin通知(CFNotificationCenter),
// 这几个通知名字两边(这个文件 + 主App里的NowPlayingPlugin.swift)都要完全一致,改一边记得改另一边。
let NP_DARWIN_NEXT = "com.langchen.xiaochen.np.next"
let NP_DARWIN_PREVIOUS = "com.langchen.xiaochen.np.previous"
let NP_DARWIN_TOGGLE = "com.langchen.xiaochen.np.toggle"

// AppIntent这个执行环境是个极短命的进程,CFNotificationCenterPostNotification把消息交给
// notifyd是要走一次XPC的,发完马上return有概率消息还没真正发出去进程就被系统收掉了——
// 所以发完故意等一下子,把这次XPC派发的时间留出来,这是这类"widget按钮敲另一个进程"场景下
// 一个已知的坑(App Intents进程比普通后台App更短命)。
func postDarwinCommand(_ name: String) async {
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), CFNotificationName(name as CFString), nil, nil, true)
    try? await Task.sleep(nanoseconds: 300_000_000)
}

struct NpToggleIntent: AppIntent {
    static var title: LocalizedStringResource = "播放/暂停"
    func perform() async throws -> some IntentResult { await postDarwinCommand(NP_DARWIN_TOGGLE); return .result() }
}
struct NpNextIntent: AppIntent {
    static var title: LocalizedStringResource = "下一首"
    func perform() async throws -> some IntentResult { await postDarwinCommand(NP_DARWIN_NEXT); return .result() }
}
struct NpPreviousIntent: AppIntent {
    static var title: LocalizedStringResource = "上一首"
    func perform() async throws -> some IntentResult { await postDarwinCommand(NP_DARWIN_PREVIOUS); return .result() }
}

struct NpInfo { var title: String; var artist: String; var playing: Bool }

func fetchNowPlaying(completion: @escaping (NpInfo?) -> Void) {
    guard var comps = URLComponents(string: "https://web-production-97c5f4a1.up.railway.app/status/\(WIDGET_ROOM_ID)") else {
        completion(nil); return
    }
    comps.queryItems = [URLQueryItem(name: "secret", value: WIDGET_ROOM_SECRET)]
    guard let url = comps.url else { completion(nil); return }
    URLSession.shared.dataTask(with: url) { data, _, _ in
        guard let data = data,
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let np = obj["nowplaying"] as? [String: Any],
              let mine = np[WIDGET_MY_ID] as? [String: Any],
              let title = mine["title"] as? String, !title.isEmpty else {
            completion(nil); return
        }
        completion(NpInfo(title: title, artist: mine["artist"] as? String ?? "", playing: mine["playing"] as? Bool ?? false))
    }.resume()
}

struct NpEntry: TimelineEntry {
    let date: Date
    let info: NpInfo?
}

struct NpProvider: TimelineProvider {
    func placeholder(in context: Context) -> NpEntry { NpEntry(date: Date(), info: nil) }
    func getSnapshot(in context: Context, completion: @escaping (NpEntry) -> Void) { completion(NpEntry(date: Date(), info: nil)) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<NpEntry>) -> Void) {
        fetchNowPlaying { info in
            let entry = NpEntry(date: Date(), info: info)
            completion(Timeline(entries: [entry], policy: .after(Date().addingTimeInterval(5 * 60))))
        }
    }
}

struct NpWidgetView: View {
    var entry: NpEntry
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 5) {
                iconBadge("🎵", size: 18, colors: [ACCENT_A, ACCENT_B])
                Text("一起听").font(.system(size: 10)).foregroundColor(MUTED_COLOR)
            }
            Spacer(minLength: 2)
            if let info = entry.info {
                Text(info.title).font(.system(size: 15, weight: .bold)).foregroundColor(INK_COLOR).lineLimit(1)
                Text(info.artist).font(.system(size: 11)).foregroundColor(MUTED_COLOR).lineLimit(1)
                Spacer(minLength: 8)
                HStack(spacing: 14) {
                    Button(intent: NpPreviousIntent()) { Image(systemName: "backward.fill").font(.system(size: 13)).foregroundColor(INK_COLOR) }
                        .buttonStyle(.plain)
                    Button(intent: NpToggleIntent()) {
                        Image(systemName: info.playing ? "pause.fill" : "play.fill")
                            .font(.system(size: 16)).foregroundColor(.white)
                            .frame(width: 30, height: 30).background(Circle().fill(INK_COLOR))
                    }.buttonStyle(.plain)
                    Button(intent: NpNextIntent()) { Image(systemName: "forward.fill").font(.system(size: 13)).foregroundColor(INK_COLOR) }
                        .buttonStyle(.plain)
                }
            } else {
                Spacer(minLength: 8)
                Text("还没人在听歌~").font(.system(size: 12)).foregroundColor(MUTED_COLOR.opacity(0.7))
                Spacer(minLength: 8)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .containerBackground(BG_COLOR, for: .widget)
    }
}

struct XiaochenNowPlayingWidget: Widget {
    let kind: String = "XiaochenNowPlayingWidget"
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: NpProvider()) { entry in
            NpWidgetView(entry: entry)
        }
        .configurationDisplayName("小宸 · 一起听")
        .description("当前播放的歌,支持播放/暂停/切歌")
        .supportedFamilies([.systemSmall])
    }
}

@main
struct XiaochenWidgetBundle: WidgetBundle {
    var body: some Widget {
        XiaochenWidget()
        XiaochenNowPlayingWidget()
    }
}
