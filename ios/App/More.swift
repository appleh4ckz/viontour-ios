import SwiftUI

struct AttendanceView: View {
    @EnvironmentObject var store: Store
    @State private var d: J = .null
    @State private var me: J = .null
    @State private var err: String?

    func hm(_ v: Int64) -> String { v > 0 ? Fmt.hm.string(from: Fmt.ms(v)) : "—" }
    func state(_ x: J) -> (String, Color) {
        if x["status"].str == "off" && x["in"].int == 0 { return ("Выходной", .gray) }
        if x["in"].int == 0 { return x["status"].str == "absent" ? ("Не пришёл", .vtRed) : ("Ещё не пришёл", .vtBlue) }
        if x["lateMin"].num > 0 { return ("Опоздал на \(Int(x["lateMin"].num)) мин", .vtOrange) }
        return (x["out"].int > 0 ? "Ушёл" : "На работе", .vtGreen)
    }

    var body: some View {
        List {
            if let e = err { Text(e).foregroundColor(.vtRed) }
            if store.isAdmin {
                let today = d["today"].str, s = d["settings"]
                Section { Text("Сегодня · график \(s["start"].str.isEmpty ? "09:00" : s["start"].str)–\(s["end"].str.isEmpty ? "18:00" : s["end"].str)").font(.subheadline).foregroundColor(.secondary) }
                ForEach(d["users"].arr, id: \.self) { u in
                    let x = u["days"].arr.first { $0["date"].str == today } ?? .null
                    let st = state(x)
                    Section {
                        HStack(spacing: 10) {
                            Avatar(name: u["name"].str, size: 40)
                            VStack(alignment: .leading, spacing: 3) { Text(u["name"].str).bold(); Pill(text: st.0, color: st.1) }
                        }
                        HStack { cell("Пришёл", hm(x["in"].int)); cell("Ушёл", hm(x["out"].int)) }
                        if x["inReason"].exists { Text("⏰ " + x["inReason"].str).font(.caption) }
                        if x["outReason"].exists { Text("🚪 " + x["outReason"].str).font(.caption) }
                        let fs = u["fines"].obj.filter { $0.value.num.rounded() != 0 }.map { Fmt.money($0.value.num.rounded(), $0.key) }.joined(separator: " + ")
                        KV(k: "За месяц: \(Int(u["lates"].num)) опозд. · \(Int(u["absents"].num)) пропуск.", v: fs.isEmpty ? "без штрафов" : fs, color: fs.isEmpty ? .vtGreen : .vtRed)
                    }
                }
            } else {
                let m = me["month"]
                Section {
                    KV(k: "Опозданий за месяц", v: "\(Int(m["lates"].num))")
                    KV(k: "Пропусков", v: "\(Int(m["absents"].num))")
                    let fs = m["fines"].obj.filter { $0.value.num.rounded() != 0 }.map { Fmt.money($0.value.num.rounded(), $0.key) }.joined(separator: " + ")
                    KV(k: "Штрафы", v: fs.isEmpty ? "нет" : fs, color: fs.isEmpty ? .vtGreen : .vtRed)
                }
                Section("Дни") {
                    ForEach(m["days"].arr.filter { $0["in"].int > 0 || $0["status"].str == "absent" }.reversed().map { $0 }, id: \.self) { x in
                        let st = state(x)
                        HStack {
                            Text(Fmt.sh(x["date"].str)).frame(width: 64, alignment: .leading)
                            Text(hm(x["in"].int) + " – " + hm(x["out"].int)).font(.subheadline.monospacedDigit())
                            Spacer()
                            Pill(text: st.0, color: st.1)
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Табель")
        .task { await load() }
        .refreshable { await load() }
    }
    func cell(_ t: String, _ v: String) -> some View {
        VStack(alignment: .leading) { Text(t).font(.caption).foregroundColor(.secondary); Text(v).font(.headline.monospacedDigit()) }.frame(maxWidth: .infinity, alignment: .leading)
    }
    func load() async {
        do {
            if store.isAdmin { d = try await API.shared.get("/api/att?month=" + Fmt.month()) } else { me = try await API.shared.get("/api/att/me") }
            err = nil
        } catch { err = error.localizedDescription }
    }
}

// MARK: - Отчёт по продажам (считается по базе клиентов, как в веб-версии)

struct StatsView: View {
    @EnvironmentObject var store: Store
    @State private var ym = Fmt.month()

    struct Row: Identifiable { let id: String; var n = 0; var rev = 0.0; var com = 0.0 }

    var body: some View {
        let adm = store.isAdmin, me = store.meName
        let sold = store.clients.filter { $0.status == "bought" && $0.saleDay.hasPrefix(ym) && (adm || $0.j["agent"].str == me) }
        let tours = sold.filter { !$0.isVisa }, visas = sold.filter { $0.isVisa }
        let usd = sold.filter { $0.cur == "$" }
        let rev = usd.reduce(0) { $0 + $1.j["price"].num }, com = usd.reduce(0) { $0 + $1.j["commission"].num }
        var by: [String: Row] = [:]
        for c in sold {
            let a = c.j["agent"].str.isEmpty ? "—" : c.j["agent"].str
            var r = by[a] ?? Row(id: a)
            r.n += 1
            if c.cur == "$" { r.rev += c.j["price"].num; r.com += c.j["commission"].num }
            by[a] = r
        }
        let rows = by.values.sorted { $0.n > $1.n || ($0.n == $1.n && $0.rev > $1.rev) }
        let made = store.clients.filter { $0.created > 0 && Fmt.ymd.string(from: Fmt.ms($0.created)).hasPrefix(ym) && (adm || $0.isMine(me)) }
        let lost = made.filter { $0.status == "lost" }.count
        var src: [String: Int] = [:]
        for c in made { src[c.source.isEmpty ? "Не указано" : c.source, default: 0] += 1 }
        return List {
            Section { MonthSwitcher(ym: $ym) }.listRowBackground(Color.clear)
            Section {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                    Kpi(v: "\(tours.count)", l: "Туров продано", c: .vtBlue)
                    Kpi(v: "\(visas.count)", l: "Виз", c: .vtViolet)
                    Kpi(v: Fmt.money(rev.rounded(), "$"), l: "Выручка", c: .primary)
                    Kpi(v: Fmt.money(com.rounded(), "$"), l: "Комиссия", c: .vtGreen)
                    Kpi(v: "\(made.count)", l: "Новых обращений", c: .vtOrange)
                    Kpi(v: made.isEmpty ? "—" : "\(Int((Double(made.filter { $0.status == "bought" }.count) * 100 / Double(made.count)).rounded()))%", l: "Конверсия · отказов \(lost)", c: .primary)
                }
                .padding(.vertical, 4)
            }
            if adm {
                Section("Агенты") {
                    if rows.isEmpty { Text("Продаж за месяц нет").foregroundColor(.secondary) }
                    ForEach(Array(rows.enumerated()), id: \.element.id) { i, r in
                        HStack(spacing: 10) {
                            Text(i == 0 ? "🥇" : i == 1 ? "🥈" : i == 2 ? "🥉" : "  ")
                            Avatar(name: r.id, size: 34)
                            VStack(alignment: .leading) {
                                Text(r.id).font(.subheadline.bold())
                                Text("\(r.n) \(Fmt.plural(r.n, "продажа", "продажи", "продаж"))" + (r.n >= store.kpi ? " · 🏆 KPI" : "")).font(.caption).foregroundColor(.secondary)
                            }
                            Spacer()
                            VStack(alignment: .trailing) {
                                Text(Fmt.money(r.rev.rounded(), "$")).font(.subheadline.bold())
                                Text("+" + Fmt.money(r.com.rounded(), "$")).font(.caption).foregroundColor(.vtGreen)
                            }
                        }
                    }
                }
            }
            Section("Откуда клиенты") {
                ForEach(src.sorted { $0.value > $1.value }, id: \.key) { kv in
                    let k = kv.key, v = kv.value
                    HStack {
                        Text(k)
                        Spacer()
                        GeometryReader { g in
                            Capsule().fill(Color.vtBlue.opacity(0.75)).frame(width: max(6, g.size.width * CGFloat(v) / CGFloat(max(1, made.count))), height: 8).frame(maxHeight: .infinity, alignment: .center)
                        }
                        .frame(width: 90, height: 16)
                        Text("\(v)").font(.subheadline.monospacedDigit()).frame(width: 30, alignment: .trailing)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(adm ? "Отчёт" : "Мои продажи")
    }
}

// MARK: - Журнал

struct LogView: View {
    @State private var items: [J] = []
    @State private var more = false
    var body: some View {
        List {
            ForEach(items, id: \.self) { e in
                VStack(alignment: .leading, spacing: 2) {
                    Text((e["n"].exists ? e["n"].str + " · " : "") + e["d"].str).font(.subheadline).foregroundColor(e["a"].str == "price" ? .vtGreen : .primary)
                    Text(e["u"].str + " · " + Fmt.dhm.string(from: Fmt.ms(e["t"].int))).font(.caption).foregroundColor(.secondary)
                }
            }
            if more { Button("Показать ещё") { Task { await load(before: items.last?["t"].int) } } }
        }
        .navigationTitle("Журнал действий")
        .task { if items.isEmpty { await load(before: nil) } }
        .refreshable { items = []; await load(before: nil) }
    }
    func load(before: Int64?) async {
        guard let d = try? await API.shared.get("/api/log?limit=50" + (before.map { "&before=\($0)" } ?? "")) else { return }
        items += d["items"].arr; more = d["more"].bool
    }
}

// MARK: - Ещё

struct MoreView: View {
    @EnvironmentObject var store: Store
    @AppStorage("faceid") private var faceId = false
    @State private var confirmOut = false

    var body: some View {
        List {
            Section {
                HStack(spacing: 14) {
                    MeAvatar(me: store.me, size: 56)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(store.meName).font(.title3.bold())
                        Text(store.isAdmin ? "Руководитель" : "Агент").foregroundColor(.secondary)
                        Text(store.host).font(.caption).foregroundColor(.secondary)
                    }
                }
                .padding(.vertical, 4)
            }
            Section("Работа") {
                row("Авторские туры", "airplane.departure", .vtBlue) { GroupsView() }
                row("Договоры", "signature", .vtViolet) { ContractsView() }
                row("Визы", "doc.text.fill", Color(hex: 0x8A4FB5)) { ClientsView(kind: "visa", filter: .constant("all")) }
                row(store.isAdmin ? "Отчёт по продажам" : "Мои продажи", "chart.pie.fill", .vtOrange) { StatsView() }
                row("Моя зарплата и книжка", "banknote.fill", .vtGreen) { PayView() }
                row("Табель", "calendar", Color(hex: 0x0A6E8A)) { AttendanceView() }
                if store.isAdmin { row("Журнал действий", "list.bullet.rectangle", .gray) { LogView() } }
            }
            Section {
                if !store.isDemo {
                    Toggle(isOn: $faceId) { Label("Вход по \(AppLock.biometryName)", systemImage: "faceid") }
                }
                if let u = URL(string: API.shared.base + "/") {
                    Link(destination: u) { Label("Полная версия в браузере", systemImage: "safari") }
                }
                Button { store.resetHost() } label: { Label("Сменить CRM", systemImage: "arrow.left.arrow.right") }
                if !store.isDemo {
                    Button(role: .destructive) { confirmOut = true } label: { Label("Выйти", systemImage: "rectangle.portrait.and.arrow.right") }
                }
            } header: { Text("Настройки") } footer: {
                Text("VION CRM для iPhone · версия \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")\nНастройки агентства, сотрудники и зарплаты — в полной версии")
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Ещё")
        .navigationDestination(for: String.self) { id in ClientDetailView(id: id) }
        .confirmationDialog("Выйти из CRM на этом iPhone?", isPresented: $confirmOut, titleVisibility: .visible) {
            Button("Выйти", role: .destructive) { Task { await store.logout() } }
        }
    }

    func row<D: View>(_ t: String, _ icon: String, _ c: Color, @ViewBuilder dest: @escaping () -> D) -> some View {
        NavigationLink {
            dest()
        } label: {
            Label { Text(t) } icon: { Image(systemName: icon).foregroundColor(.white).font(.system(size: 14, weight: .semibold)).frame(width: 30, height: 30).background(c).clipShape(RoundedRectangle(cornerRadius: 8)) }
        }
    }
}
