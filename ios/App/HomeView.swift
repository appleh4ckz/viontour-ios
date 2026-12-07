import SwiftUI

enum Tab: Hashable { case home, clients, visas, chat, more }

struct MainTabs: View {
    @EnvironmentObject var store: Store
    @State private var tab: Tab = .home
    @State private var clientFilter = "all"

    @State private var debugOpen = UserDefaults.standard.string(forKey: "vtOpen") ?? ""

    var body: some View {
        VStack(spacing: 0) {
            if store.isDemo { DemoBar() }
            TabView(selection: $tab) {
                NavigationStack { HomeView(tab: $tab, clientFilter: $clientFilter) }
                    .tabItem { Label("Главная", systemImage: "house.fill") }.tag(Tab.home)
                    .badge(dueCount)
                NavigationStack { ClientsView(kind: store.biz == "visa" ? "visa" : "tour", filter: $clientFilter) }
                    .tabItem { Label(store.biz == "visa" ? "Визы" : "Клиенты", systemImage: "person.2.fill") }.tag(Tab.clients)
                NavigationStack { ChatView() }
                    .tabItem { Label("Чат", systemImage: "bubble.left.and.bubble.right.fill") }.tag(Tab.chat)
                    .badge(store.chatUnread)
                if store.biz != "visa" {
                    NavigationStack { ClientsView(kind: "visa", filter: .constant("all")) }
                        .tabItem { Label("Визы", systemImage: "doc.text.fill") }.tag(Tab.visas)
                }
                NavigationStack { MoreView() }
                    .tabItem { Label("Ещё", systemImage: "square.grid.2x2.fill") }.tag(Tab.more)
            }
        }
        .onAppear {
            // Параметры запуска для автоматических скриншотов (-vtTab clients, -vtOpen pay)
            switch UserDefaults.standard.string(forKey: "vtTab") ?? "" {
            case "clients": tab = .clients
            case "visas": tab = .visas
            case "chat": tab = .chat
            case "more": tab = .more
            default: break
            }
        }
        .fullScreenCover(isPresented: Binding(get: { !debugOpen.isEmpty }, set: { if !$0 { debugOpen = "" } })) {
            NavigationStack { DebugScreen(name: debugOpen) }
        }
    }
    var dueCount: Int {
        let me = store.meName
        return store.clients.filter { $0.isDue && (store.isAdmin || $0.isMine(me)) }.count + store.clients.filter { $0.isLead }.count
    }
}

struct HomeView: View {
    @EnvironmentObject var store: Store
    @Binding var tab: Tab
    @Binding var clientFilter: String
    @State private var homeF = "leads"
    @State private var showNew = false
    @State private var att: J = .null
    @State private var attErr: String?
    @Environment(\.scenePhase) private var scenePhase
    @State private var attBusy = false
    @State private var reasonFor: String?
    @State private var reason = ""

    var body: some View {
        let me = store.meName, adm = store.isAdmin, t = Fmt.today(), ym = String(t.prefix(7))
        let mine: (Client) -> Bool = { adm || $0.isMine(me) }
        let due = store.clients.filter { $0.isDue && mine($0) }
        let leads = store.clients.filter { $0.isLead }
        let wk = Int64((Date().timeIntervalSince1970 - 7 * 86400) * 1000)
        let wait = store.clients.filter { $0.status == "new" && mine($0) && $0.created >= wk }
        let base = store.clients.filter { adm || $0.isMine(me) || $0.j["agent"].str == me }
        let sold = store.clients.filter { $0.status == "bought" && $0.saleDay.hasPrefix(ym) && (adm || $0.j["agent"].str == me) }
        let revenue = sold.filter { $0.cur == "$" }.reduce(0) { $0 + $1.j["price"].num }
        let list = homeF == "leads" ? leads : homeF == "work" ? wait.filter { !$0.isLead } : sold

        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header
                attCard
                HStack(spacing: 12) {
                    BigTile(n: due.count, label: "Позвонить сегодня", icon: "phone.fill", colors: [0x0B6BFF, 0x00A8FF]) { go("remind") }
                    BigTile(n: leads.count, label: "Новые заявки", icon: "tray.full.fill", colors: [0xE23E86, 0x7B3FE4]) { go("leads") }
                }
                HStack(spacing: 10) {
                    SmallTile(n: base.count, label: "Клиентов в базе", icon: "person.2.fill", color: .vtOrange) { go("all") }
                    SmallTile(n: wait.count, label: "Ждут ответа · 7 дн.", icon: "airplane", color: .vtGreen) { go("new7") }
                    SmallTile(n: sold.count, label: "Продаж за месяц", icon: "chart.bar.fill", color: .vtViolet) { go("bought") }
                }
                quick
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Продажи за месяц").font(.caption.weight(.semibold)).foregroundColor(.secondary)
                        Text(Fmt.money(revenue.rounded(), "$")).font(.title3.bold()).minimumScaleFactor(0.6).lineLimit(1)
                        Sparkline(values: cumulative(sold)).frame(height: 44)
                    }
                    .cardStyle()
                    kpiCard(sold: sold, ym: ym)
                }
                tasksCard
                HStack {
                    Text(homeF == "leads" ? "Новые заявки" : homeF == "work" ? "В работе" : "Купили").font(.headline)
                    Text("\(list.count)").font(.caption.bold()).foregroundColor(.secondary)
                    Spacer()
                    Picker("", selection: $homeF) { Text("Заявки").tag("leads"); Text("В работе").tag("work"); Text("Купили").tag("sold") }
                        .pickerStyle(.segmented).frame(width: 220)
                }
                if list.isEmpty {
                    EmptyState(icon: "👌", title: "Пусто", text: "Здесь появятся " + (homeF == "leads" ? "новые заявки" : "клиенты")).cardStyle()
                } else {
                    VStack(spacing: 0) {
                        ForEach(list.prefix(8)) { c in
                            NavigationLink(value: c.id) { ClientRow(c: c) }.buttonStyle(.plain)
                            Divider()
                        }
                    }
                    .cardStyle()
                }
            }
            .padding(.horizontal, 16).padding(.bottom, 24)
        }
        .background(Color(.systemGroupedBackground))
        .navigationBarHidden(true)
        .navigationDestination(for: String.self) { id in ClientDetailView(id: id) }
        .refreshable { await store.reloadAll(); await loadAtt() }
        .sheet(isPresented: $showNew) { NavigationStack { ClientFormView(kind: store.biz == "visa" ? "visa" : "tour") } }
        .task { await loadAtt() }
        .onChange(of: scenePhase) { p in if p == .active { Task { await loadAtt() } } }
        .alert(reasonFor == "in" ? "Опоздание" : "Ранний уход", isPresented: Binding(get: { reasonFor != nil }, set: { if !$0 { reasonFor = nil } })) {
            TextField("Причина", text: $reason)
            Button("Отметить") { let a = reasonFor ?? "in"; reasonFor = nil; mark(a, reason) }
            Button("Отмена", role: .cancel) { reasonFor = nil }
        } message: { Text("Напишите причину") }
    }

    func go(_ f: String) { clientFilter = f; tab = .clients }

    var header: some View {
        let hour = Fmt.cal.component(.hour, from: Date())
        let hi = hour < 12 ? "Доброе утро" : hour < 18 ? "Добрый день" : "Добрый вечер"
        return ZStack(alignment: .bottomLeading) {
            LinearGradient(colors: [Color(hex: 0x02275C), Color(hex: 0x0B4DA8), Color(hex: 0x36A3FF)], startPoint: .topLeading, endPoint: .bottomTrailing)
            Image(systemName: "airplane").font(.system(size: 90, weight: .thin)).foregroundColor(.white.opacity(0.13)).rotationEffect(.degrees(-18)).offset(x: 220, y: -60)
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("VION TOUR").font(.headline.weight(.heavy)).foregroundColor(.white)
                    Text("CRM").font(.caption.weight(.heavy)).padding(.horizontal, 6).padding(.vertical, 2).background(Color.white.opacity(0.2)).clipShape(Capsule()).foregroundColor(.white)
                    Spacer()
                    Button { tab = .clients; clientFilter = "all" } label: { Image(systemName: "magnifyingglass").padding(9).background(Color.white.opacity(0.18)).clipShape(Circle()) }
                    Button { showNew = true } label: { Image(systemName: "plus").padding(9).background(Color.white).foregroundColor(.vtBlue).clipShape(Circle()) }
                }
                .foregroundColor(.white)
                HStack(spacing: 12) {
                    MeAvatar(me: store.me, size: 46).overlay(Circle().stroke(Color.white.opacity(0.6), lineWidth: 2))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(hi), \(store.meName)!").font(.headline).foregroundColor(.white).lineLimit(1).minimumScaleFactor(0.7)
                        Text(Fmt.long.string(from: Date())).font(.subheadline).foregroundColor(.white.opacity(0.8))
                    }
                }
            }
            .padding(16)
        }
        .frame(height: 150)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .padding(.top, 8)
    }

    var quick: some View {
        let items: [(String, String, String)] = [("groups", "airplane.departure", "Туры"), ("visas", "doc.text.fill", "Визы"), ("contracts", "signature", "Договоры"), ("pay", "banknote.fill", "Зарплата"), ("att", "calendar", "Табель"), ("stats", "chart.pie.fill", "Отчёт")]
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
            ForEach(items, id: \.0) { it in
                NavigationLink {
                    switch it.0 {
                    case "groups": GroupsView()
                    case "visas": ClientsView(kind: "visa", filter: .constant("all"))
                    case "contracts": ContractsView()
                    case "pay": PayView()
                    case "att": AttendanceView()
                    default: StatsView()
                    }
                } label: {
                    VStack(spacing: 6) {
                        Image(systemName: it.1).font(.title3).foregroundColor(.vtBlue)
                        Text(it.2).font(.caption.weight(.semibold)).foregroundColor(.primary)
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 12)
                    .background(Color(.secondarySystemGroupedBackground)).clipShape(RoundedRectangle(cornerRadius: 16))
                }
            }
        }
    }

    func cumulative(_ sold: [Client]) -> [Double] {
        let day = Fmt.cal.component(.day, from: Date())
        var per = Array(repeating: 0.0, count: max(day, 1))
        for c in sold where c.cur == "$" {
            if let d = Int(c.saleDay.suffix(2)), d >= 1, d <= per.count { per[d - 1] += c.j["price"].num }
        }
        var acc = 0.0
        return per.map { acc += $0; return acc }
    }

    func kpiCard(sold: [Client], ym: String) -> some View {
        let me = store.meName
        let agents = Set(store.staff.filter { $0 != me } + store.clients.filter { $0.status == "bought" && $0.saleDay.hasPrefix(ym) && !$0.j["agent"].str.isEmpty && $0.j["agent"].str != me }.map { $0.j["agent"].str })
        let done = agents.filter { a in store.clients.filter { $0.status == "bought" && !$0.isVisa && $0.j["agent"].str == a && $0.saleDay.hasPrefix(ym) }.count >= store.kpi }.count
        let mySold = sold.filter { !$0.isVisa }.count
        let left = max(0, store.kpi - mySold)
        let pct = store.isAdmin ? (agents.isEmpty ? 0 : Double(done) / Double(agents.count)) : min(1, Double(mySold) / Double(store.kpi))
        let won = !store.isAdmin && left == 0
        return VStack(spacing: 6) {
            Text("🏆 Бонус KPI").font(.caption.weight(.semibold)).foregroundColor(.secondary)
            ZStack {
                Circle().stroke(Color.secondary.opacity(0.15), lineWidth: 8)
                Circle().trim(from: 0, to: pct).stroke(LinearGradient(colors: won ? [Color(hex: 0xFFD66B), Color(hex: 0xE0A21B)] : [Color(hex: 0x36A3FF), Color(hex: 0x0B3B8C)], startPoint: .top, endPoint: .bottom), style: StrokeStyle(lineWidth: 8, lineCap: .round)).rotationEffect(.degrees(-90))
                Text(store.isAdmin ? "\(done)/\(agents.count)" : won ? "🎉" : "\(mySold)/\(store.kpi)").font(.headline.bold())
            }
            .frame(width: 66, height: 66)
            Text(store.isAdmin ? "KPI команды" : won ? "Бонус заработан!" : "Ещё \(left) \(Fmt.plural(left, "тур", "тура", "туров"))").font(.caption.weight(.bold)).multilineTextAlignment(.center)
        }
        .frame(width: 118).padding(.vertical, 12).background(Color(.secondarySystemGroupedBackground)).clipShape(RoundedRectangle(cornerRadius: 18))
    }

    struct TaskItem: Identifiable { let id: String; let kind: String; let text: String; let when: String; let red: Bool }
    var tasks: [TaskItem] {
        let t = Fmt.today(), tm = Fmt.addDays(1), me = store.meName, adm = store.isAdmin
        var out: [TaskItem] = []
        for c in store.clients where (adm || c.isMine(me)) {
            if c.isBday && c.j["bdayDone"].str != String(t.prefix(4)) { out.insert(TaskItem(id: c.id + "b", kind: "bday", text: "🎂 Поздравить: " + c.name, when: "сегодня", red: true), at: 0) }
            guard c.status == "bought" && !c.isVisa else { continue }
            let from = c.j["from"].str, to = c.j["to"].str
            if !c.j["depOk"].exists && (from == t || from == tm) { out.append(TaskItem(id: c.id + "d", kind: "dep", text: "Предупредить о вылете: " + c.name, when: from == t ? "вылет сегодня" : "вылет завтра", red: from == t)) }
            if !c.j["fb"].exists && !to.isEmpty && to < t && Fmt.daysBetween(to, t) <= 14 {
                let d = Fmt.daysBetween(to, t)
                out.append(TaskItem(id: c.id + "f", kind: "fb", text: "⭐ Узнать отзыв: " + c.name, when: d <= 1 ? "вернулся вчера" : "вернулся \(d) дн. назад", red: false))
            }
        }
        return out
    }

    var tasksCard: some View {
        let ts = tasks
        return VStack(alignment: .leading, spacing: 10) {
            HStack { Image(systemName: "clock"); Text("Ближайшие задачи").font(.headline); Text("\(ts.count)").font(.caption.bold()).foregroundColor(.secondary); Spacer() }
            if ts.isEmpty {
                Text("Вылетов, возвращений и дней рождения сегодня нет 👌").font(.subheadline).foregroundColor(.secondary)
            }
            ForEach(ts.prefix(6)) { x in
                NavigationLink(value: String(x.id.dropLast())) {
                    HStack {
                        Image(systemName: x.kind == "dep" ? "airplane.departure" : x.kind == "fb" ? "star.fill" : "gift.fill").foregroundColor(x.red ? .vtRed : .vtBlue).frame(width: 22)
                        Text(x.text).font(.subheadline).foregroundColor(.primary).lineLimit(2)
                        Spacer()
                        Text(x.when).font(.caption.weight(.semibold)).foregroundColor(x.red ? .vtRed : .secondary)
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .cardStyle()
    }

    // Приход / уход: агенту карточка видна всегда (выходной, запрет с телефона, нет связи — с пояснением)
    @ViewBuilder var attCard: some View {
        if att.isNull {
            if attErr != nil && !store.isAdmin {
                HStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle.fill").font(.title2).foregroundColor(.vtOrange).frame(width: 34)
                    VStack(alignment: .leading, spacing: 2) { Text("Отметка «Пришёл» не загрузилась").font(.subheadline.bold()); Text(attErr ?? "").font(.caption).foregroundColor(.secondary) }
                    Spacer()
                    Button("Повторить") { Task { await loadAtt() } }.buttonStyle(.bordered)
                }
                .cardStyle()
            }
        } else if att["tracked"].bool {
            let td = att["today"]
            let tIn = td["in"].int, tOut = td["out"].int
            let off = !att["workday"].bool
            if tIn > 0 && tOut > 0 {
                attRow(icon: "checkmark.seal.fill", title: "Рабочий день закрыт", sub: "Пришёл \(Fmt.hm.string(from: Fmt.ms(tIn))) · ушёл \(Fmt.hm.string(from: Fmt.ms(tOut)))", button: nil, ok: true)
            } else if !att["phoneWifi"].bool {
                attRow(icon: "desktopcomputer", title: tIn > 0 ? "Пришёл в \(Fmt.hm.string(from: Fmt.ms(tIn)))" : off ? "Сегодня выходной" : "Отметьте приход",
                       sub: "Отметка — в программе на рабочем компьютере. С телефона руководитель пока не разрешил", button: nil, ok: false)
            } else {
                let ok = att["canMark"].bool || att["geo"].bool
                let how = att["canMark"].bool ? "Вы в Wi-Fi офиса" : att["geo"].bool ? "Отметка по геолокации — нужно быть в офисе" : "Подключитесь к Wi-Fi офиса"
                attRow(icon: att["canMark"].bool ? "wifi" : att["geo"].bool ? "location.fill" : "wifi.slash",
                       title: tIn > 0 ? "Пришёл в \(Fmt.hm.string(from: Fmt.ms(tIn)))" : off ? "Сегодня выходной" : "Отметьте приход",
                       sub: (off && tIn == 0 ? "Если вышли на работу — отметьте приход. " : "") + how,
                       button: tIn > 0 ? "Ушёл" : "Пришёл", ok: ok)
            }
        }
    }
    func attRow(icon: String, title: String, sub: String, button: String?, ok: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.title2).foregroundColor(ok ? .vtGreen : .secondary).frame(width: 34)
            VStack(alignment: .leading, spacing: 2) { Text(title).font(.subheadline.bold()); Text(sub).font(.caption).foregroundColor(.secondary) }
            Spacer()
            if let b = button {
                Button { mark(att["today"]["in"].int > 0 ? "out" : "in", "") } label: {
                    if attBusy { ProgressView() } else { Text(b).bold() }
                }
                .buttonStyle(.borderedProminent).tint(b == "Пришёл" ? .vtGreen : .vtOrange).disabled(!ok || attBusy)
            }
        }
        .cardStyle()
    }
    func loadAtt() async {
        do { att = try await API.shared.get("/api/att/me"); attErr = nil }
        catch { if att.isNull { attErr = error.localizedDescription } }
    }
    func mark(_ act: String, _ why: String) {
        attBusy = true
        Task {
            defer { attBusy = false }
            var body: J = ["reason": .s(why)]
            if !att["canMark"].bool && att["geo"].bool {
                store.say("📍 Определяю место…")
                guard let loc = await Geo.shared.current() else { store.say("Разрешите геолокацию для VION CRM в Настройках"); return }
                body["lat"] = .d(loc.coordinate.latitude); body["lng"] = .d(loc.coordinate.longitude); body["acc"] = .d(loc.horizontalAccuracy)
            }
            do {
                try await API.shared.call("POST", "/api/att/" + act, body: body)
                store.haptic(); store.say(act == "in" ? "✅ Приход отмечен" : "👋 Уход отмечен")
                await loadAtt()
            } catch let e as APIError where e.status == 409 {
                reason = ""; reasonFor = act
            } catch { store.haptic(false); store.say(error.localizedDescription) }
        }
    }
}

struct BigTile: View {
    let n: Int; let label: String; let icon: String; let colors: [UInt32]; let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.title3).frame(width: 40, height: 40).background(Color.white.opacity(0.22)).clipShape(Circle())
                VStack(alignment: .leading, spacing: 0) {
                    Text("\(n)").font(.title.bold())
                    Text(label).font(.caption.weight(.semibold)).opacity(0.9).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .foregroundColor(.white).padding(14).frame(maxWidth: .infinity)
            .background(LinearGradient(colors: colors.map { Color(hex: $0) }, startPoint: .topLeading, endPoint: .bottomTrailing))
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

struct SmallTile: View {
    let n: Int; let label: String; let icon: String; let color: Color; let action: () -> Void
    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                Image(systemName: icon).font(.subheadline).foregroundColor(color).frame(width: 30, height: 30).background(color.opacity(0.13)).clipShape(Circle())
                Text("\(n)").font(.title3.bold()).foregroundColor(.primary)
                Text(label).font(.caption2).foregroundColor(.secondary).lineLimit(2).multilineTextAlignment(.leading)
            }
            .padding(11).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemGroupedBackground)).clipShape(RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
    }
}

struct Sparkline: View {
    let values: [Double]
    var body: some View {
        GeometryReader { g in
            let mx = max(values.max() ?? 1, 1), w = g.size.width, h = g.size.height
            let pts: [CGPoint] = values.enumerated().map { i, v in
                CGPoint(x: values.count > 1 ? CGFloat(i) * w / CGFloat(values.count - 1) : w, y: h - 3 - CGFloat(v / mx) * (h - 8))
            }
            ZStack {
                Path { p in
                    guard let f = pts.first else { return }
                    p.move(to: CGPoint(x: 0, y: h)); p.addLine(to: f); pts.dropFirst().forEach { p.addLine(to: $0) }; p.addLine(to: CGPoint(x: w, y: h)); p.closeSubpath()
                }
                .fill(LinearGradient(colors: [Color.vtBlue.opacity(0.3), Color.vtBlue.opacity(0)], startPoint: .top, endPoint: .bottom))
                Path { p in
                    guard let f = pts.first else { return }
                    p.move(to: f); pts.dropFirst().forEach { p.addLine(to: $0) }
                }
                .stroke(Color.vtBlue, style: StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round))
            }
        }
    }
}

/// Экран для автоматических скриншотов при сборке (открывается только с параметром запуска -vtOpen)
struct DebugScreen: View {
    @EnvironmentObject var store: Store
    let name: String
    var body: some View {
        switch name {
        case "groups": GroupsView()
        case "group": GroupDetailView(id: store.groups.first?["id"].str ?? "")
        case "contracts": ContractsView()
        case "pay": PayView()
        case "att": AttendanceView()
        case "stats": StatsView()
        case "client": ClientDetailView(id: store.clients.first { $0.status == "bought" && !$0.isVisa }?.id ?? "")
        case "visa": ClientDetailView(id: store.clients.first { $0.isVisa }?.id ?? "")
        case "form": ClientFormView(kind: "tour")
        default: Text(name)
        }
    }
}
