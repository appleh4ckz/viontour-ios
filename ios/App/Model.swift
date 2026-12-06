import SwiftUI

// MARK: - Даты и форматирование

enum Fmt {
    static let tz = TimeZone(identifier: "Asia/Tashkent") ?? .current
    static let ru = Locale(identifier: "ru_RU")
    static var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = tz; c.locale = ru; return c }

    static let ymd: DateFormatter = { let f = DateFormatter(); f.calendar = Calendar(identifier: .gregorian); f.timeZone = tz; f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"; return f }()
    static let dmy: DateFormatter = { let f = DateFormatter(); f.timeZone = tz; f.locale = ru; f.dateFormat = "dd.MM.yyyy"; return f }()
    static let short: DateFormatter = { let f = DateFormatter(); f.timeZone = tz; f.locale = ru; f.dateFormat = "d MMM"; return f }()
    static let hm: DateFormatter = { let f = DateFormatter(); f.timeZone = tz; f.locale = ru; f.dateFormat = "HH:mm"; return f }()
    static let dhm: DateFormatter = { let f = DateFormatter(); f.timeZone = tz; f.locale = ru; f.dateFormat = "dd.MM HH:mm"; return f }()
    static let long: DateFormatter = { let f = DateFormatter(); f.timeZone = tz; f.locale = ru; f.dateFormat = "EEEE, d MMMM"; return f }()
    static let monthName: DateFormatter = { let f = DateFormatter(); f.timeZone = tz; f.locale = ru; f.dateFormat = "LLLL yyyy"; return f }()

    static func today() -> String { ymd.string(from: Date()) }
    static func addDays(_ n: Int) -> String { ymd.string(from: cal.date(byAdding: .day, value: n, to: Date()) ?? Date()) }
    static func date(_ s: String) -> Date? { s.count >= 10 ? ymd.date(from: String(s.prefix(10))) : nil }
    static func d(_ s: String) -> String { date(s).map { dmy.string(from: $0) } ?? "" }
    static func sh(_ s: String) -> String { date(s).map { short.string(from: $0) } ?? "" }
    static func ms(_ v: Int64) -> Date { Date(timeIntervalSince1970: Double(v) / 1000) }
    static func month(_ offset: Int = 0) -> String {
        let d = cal.date(byAdding: .month, value: offset, to: Date()) ?? Date()
        return String(ymd.string(from: d).prefix(7))
    }
    static func monthTitle(_ ym: String) -> String {
        guard let d = date(ym + "-01") else { return ym }
        let s = monthName.string(from: d)
        return s.prefix(1).uppercased() + s.dropFirst()
    }
    static func daysBetween(_ a: String, _ b: String) -> Int {
        guard let x = date(a), let y = date(b) else { return 0 }
        return cal.dateComponents([.day], from: x, to: y).day ?? 0
    }

    static func money(_ n: Double, _ cur: String) -> String {
        let f = NumberFormatter()
        f.locale = ru
        f.numberStyle = .decimal
        f.maximumFractionDigits = n == n.rounded() ? 0 : 2
        let s = f.string(from: NSNumber(value: (n * 100).rounded() / 100)) ?? String(n)
        let c = cur.isEmpty ? "$" : cur
        return (c == "$" || c == "€") ? c + s : s + " " + c
    }
    static func plural(_ n: Int, _ one: String, _ few: String, _ many: String) -> String {
        let a = n % 10, b = n % 100
        if a == 1 && b != 11 { return one }
        if a >= 2 && a <= 4 && (b < 12 || b > 14) { return few }
        return many
    }
}

// MARK: - Цвета

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xff) / 255, green: Double((hex >> 8) & 0xff) / 255, blue: Double(hex & 0xff) / 255, opacity: alpha)
    }
    static let vtNavy = Color(hex: 0x02275C)
    static let vtBlue = Color(hex: 0x0B6BFF)
    static let vtGreen = Color(hex: 0x1FA971)
    static let vtOrange = Color(hex: 0xF08A24)
    static let vtRed = Color(hex: 0xE5484D)
    static let vtViolet = Color(hex: 0x7C3AED)
    static let vtPink = Color(hex: 0xE23E86)
    static let vtMuted = Color.secondary
}

func initials(_ name: String) -> String {
    let p = name.split(separator: " ").prefix(2)
    let s = p.compactMap { $0.first }.map { String($0) }.joined().uppercased()
    return s.isEmpty ? "?" : s
}
func nameColor(_ name: String) -> Color {
    let pal: [UInt32] = [0x2F6FDB, 0x8A4FB5, 0x1FA971, 0xF08A24, 0xE23E86, 0x0A6E8A, 0x5A6B8C, 0xC9791A]
    var h: UInt32 = 0
    for u in name.unicodeScalars { h = (h &* 31) &+ u.value }
    return Color(hex: pal[Int(h % UInt32(pal.count))])
}
func phoneDigits(_ p: String) -> String { p.filter { $0.isNumber } }

// MARK: - Клиент (свободный JSON-объект с сервера)

struct Client: Identifiable, Hashable {
    var j: J
    var id: String { j["id"].str }
    var name: String { j["name"].str.isEmpty ? "Без имени" : j["name"].str }
    var phone: String { j["phone"].str }
    var tg: String { j["tg"].str }
    var status: String { j["status"].str.isEmpty ? "new" : j["status"].str }
    var isVisa: Bool { j["kind"].str == "visa" }
    var cur: String { j["currency"].str.isEmpty ? "$" : j["currency"].str }
    var isLead: Bool { j["leadNew"] == .b(true) }
    var masked: Bool { j["masked"].bool }
    var remind: String { j["remind"].str }
    var isDue: Bool { status == "new" && !remind.isEmpty && remind <= Fmt.today() }
    var saleDay: String { let b = j["buyDate"].str; return b.isEmpty ? (j["created"].int > 0 ? Fmt.ymd.string(from: Fmt.ms(j["created"].int)) : "") : b }
    var tags: [String] { j["tags"].str.split(whereSeparator: { $0 == " " || $0 == "," }).map(String.init).filter { $0.hasPrefix("#") } }
    var created: Int64 { j["created"].int }
    var updated: Int64 { max(j["updated"].int, created) }
    var isBday: Bool { let b = j["birth"].str; return b.count == 10 && b.suffix(5) == Fmt.today().suffix(5) }

    func isMine(_ me: String) -> Bool {
        if status == "bought" && !j["agent"].str.isEmpty { return j["agent"].str == me }
        if !j["owner"].str.isEmpty { return j["owner"].str == me }
        return !j["leadId"].exists && j["createdBy"].str == me
    }

    var statusLabel: (String, Color) {
        if isLead { return ("Заявка", .vtPink) }
        switch status {
        case "bought": return (isVisa ? "Согласован" : "Купил", .vtGreen)
        case "lost": return ("Отказался", .gray)
        default: return ("Интересуется", .vtOrange)
        }
    }
    var source: String { j["source"].str }
    var sourceIcon: String? {
        let s = (source + " " + j["tags"].str).lowercased()
        if s.contains("instagram") || s.contains("insta") { return "camera.circle.fill" }
        if s.contains("telegram") { return "paperplane.circle.fill" }
        if s.contains("facebook") { return "f.circle.fill" }
        if s.contains("whatsapp") { return "phone.bubble.left.fill" }
        if s.contains("сайт") || s.contains("site") || s.contains("web") { return "globe" }
        return nil
    }
}

let VST: [(String, String)] = [("process", "В процессе"), ("docs", "Подготовка документов"), ("review", "Рассмотрение"), ("approved", "Одобрено"), ("refused", "Отказано")]
func vstLabel(_ k: String) -> String { VST.first { $0.0 == k }?.1 ?? k }
let VSTEPS: [(String, String)] = [("created", "Заявка создана"), ("docs", "Документы получены"), ("check", "Проверка документов"), ("submit", "Подача в визовый центр"), ("review", "Рассмотрение визы"), ("result", "Получение результата")]
let VDOCS: [(String, String, String)] = [("pass", "Загранпаспорт", "📘"), ("photo", "Фото (3,5×4,5)", "🖼"), ("form", "Анкета", "📝"), ("bank", "Выписка из банка", "🏦"), ("job", "Справка с работы", "💼"), ("avia", "Бронь авиабилетов", "✈️"), ("hotel", "Бронь отеля", "🏨")]
let VTYPES = ["Туристическая", "Деловая", "Гостевая", "Студенческая", "Транзитная", "Рабочая"]
let SOURCES = ["Звонок", "Instagram", "Telegram", "Facebook", "Сайт", "Офис", "Рекомендация", "Повторный клиент", "Другое"]
let CURRENCIES = ["$", "€", "сум", "₽"]

func vStageOf(_ c: J) -> String {
    let s = c["vSteps"]
    if c["vResult"].str == "approved" { return "approved" }
    if c["vResult"].str == "refused" { return "refused" }
    if s["submit"].exists || s["review"].exists { return "review" }
    if s["docs"].exists && !s["check"].exists { return "docs" }
    return s["docs"].exists ? "process" : "docs"
}

// MARK: - Групповые туры, договоры

let GST: [String: (String, Color)] = ["plan": ("📅 В планах", .vtViolet), "sale": ("Идёт набор", .vtBlue), "full": ("Группа собрана", .vtGreen), "done": ("Завершён", .gray), "cancel": ("Отменён", .vtRed)]
func groupGradient(_ k: String) -> LinearGradient {
    let m: [String: (UInt32, UInt32)] = ["navy": (0x02275C, 0x0B4DA8), "sea": (0x0A6E8A, 0x19B5B5), "sunset": (0xF2709C, 0xFF9472), "forest": (0x1E5631, 0x4C9A2A), "sand": (0xC9791A, 0xF0A33A), "violet": (0x4B2C91, 0x8A4FB5)]
    let p = m[k] ?? m["navy"]!
    return LinearGradient(colors: [Color(hex: p.0), Color(hex: p.1)], startPoint: .topLeading, endPoint: .bottomTrailing)
}
func memberPaid(_ m: J) -> Double { m["payments"].arr.reduce(0) { $0 + $1["amount"].num } }

let CT_LBL: [String: String] = ["draft": "Черновик", "sent": "Отправлен", "opened": "Открыт клиентом", "signed": "Подписан", "cancelled": "Аннулирован"]
func ctLabel(_ c: J) -> String { c["paper"].bool ? "Подписан в офисе" : (CT_LBL[c["status"].str] ?? c["status"].str) }
func ctColor(_ s: String) -> Color {
    switch s { case "signed": return .vtGreen; case "sent", "opened": return .vtBlue; case "cancelled": return .vtRed; default: return .gray }
}
func ctMoney(_ c: J) -> String {
    let f = c["f"]
    if f["usd"].exists { return f["usd"].str + " $" + (f["uzs"].exists ? " · " + f["uzs"].str + " сум" : "") }
    return [f["total"].str, f["currency"].str].filter { !$0.isEmpty }.joined(separator: " ")
}
