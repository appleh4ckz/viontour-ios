import SwiftUI

func pax(_ m: J) -> Int { max(1, Int(m["pax"].num)) }

struct GroupsView: View {
    @EnvironmentObject var store: Store
    var body: some View {
        ScrollView {
            LazyVStack(spacing: 12) {
                if store.groups.isEmpty { EmptyState(icon: "🧳", title: "Авторских туров пока нет", text: "Туры создаёт руководитель в программе на компьютере") }
                ForEach(store.groups, id: \.self) { g in
                    NavigationLink { GroupDetailView(id: g["id"].str) } label: { GroupCard(g: g) }.buttonStyle(.plain)
                }
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Авторские туры")
        .refreshable { await store.loadGroups() }
    }
}

struct GroupCard: View {
    let g: J
    var body: some View {
        let act = g["members"].arr.filter { !$0["cancel"].bool }
        let people = act.reduce(0) { $0 + pax($1) }
        let st = GST[g["status"].str] ?? GST["sale"]!
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .bottomLeading) {
                groupGradient(g["coverColor"].str)
                Image(systemName: "airplane").font(.system(size: 70, weight: .thin)).foregroundColor(.white.opacity(0.15)).rotationEffect(.degrees(-15)).frame(maxWidth: .infinity, alignment: .trailing).padding(.trailing, 14)
                VStack(alignment: .leading, spacing: 6) {
                    Text(st.0).font(.caption.weight(.bold)).padding(.horizontal, 8).padding(.vertical, 3).background(Color.white.opacity(0.25)).clipShape(Capsule())
                    Text(g["title"].str).font(.title3.bold()).lineLimit(2)
                }
                .foregroundColor(.white).padding(14)
            }
            .frame(height: 120)
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(g["dest"].str).font(.caption).foregroundColor(.secondary).lineLimit(1)
                    Text(Fmt.d(g["from"].str) + (g["to"].exists ? " — " + Fmt.d(g["to"].str) : "")).font(.subheadline.weight(.semibold))
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(Fmt.money(g["price"].num, g["currency"].str)).font(.subheadline.bold())
                    Text("👥 \(people)" + (g["seats"].num > 0 ? " / \(Int(g["seats"].num))" : "")).font(.caption).foregroundColor(.secondary)
                }
            }
            .padding(14)
        }
        .background(Color(.secondarySystemGroupedBackground)).clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

struct MemberRef: Identifiable { let id: Int }

struct GroupDetailView: View {
    @EnvironmentObject var store: Store
    let id: String
    @State private var member: MemberRef?
    @State private var addNew = false

    var body: some View {
        if let g = store.groups.first(where: { $0["id"].str == id }) {
            let cu = g["currency"].str.isEmpty ? "$" : g["currency"].str
            let ms = g["members"].arr
            let act = ms.filter { !$0["cancel"].bool }
            let paid = act.reduce(0.0) { $0 + memberPaid($1) }
            let total = act.reduce(0.0) { $0 + $1["price"].num }
            List {
                Section { GroupCard(g: g).listRowInsets(EdgeInsets()) }
                if g["status"].str == "plan" {
                    Text("📅 Тур в планах — набор ещё не начат").foregroundColor(.vtViolet).font(.subheadline.weight(.semibold))
                }
                Section {
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                        Kpi(v: "\(act.reduce(0) { $0 + pax($1) })" + (g["seats"].num > 0 ? " / \(Int(g["seats"].num))" : ""), l: "Участников", c: .primary)
                        Kpi(v: Fmt.money(g["price"].num, cu), l: "Цена на человека", c: .primary)
                        Kpi(v: Fmt.money(paid, cu), l: "Оплачено", c: .vtGreen)
                        Kpi(v: Fmt.money(max(0, total - paid), cu), l: "Осталось собрать", c: total - paid > 0 ? .vtRed : .vtGreen)
                    }
                    .padding(.vertical, 4)
                }
                Section("Участники") {
                    if ms.isEmpty { Text("Участников пока нет").foregroundColor(.secondary) }
                    ForEach(Array(ms.enumerated()), id: \.offset) { i, x in
                        let left = x["price"].num - memberPaid(x)
                        Button { member = MemberRef(id: i) } label: {
                            HStack(spacing: 10) {
                                Avatar(name: x["name"].str, size: 38)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(x["name"].str + (pax(x) > 1 ? " · 👥 \(pax(x))" : "")).font(.subheadline.weight(.semibold)).foregroundColor(.primary)
                                    Text(x["phone"].str + (x["passport"].exists ? " · 🛂 " + x["passport"].str : " · ⚠ нет паспорта")).font(.caption).foregroundColor(.secondary)
                                }
                                Spacer()
                                if x["cancel"].bool { Text("отказался").font(.caption).foregroundColor(.secondary) }
                                else if left > 0 { VStack(alignment: .trailing) { Text(Fmt.money(left, cu)).font(.subheadline.bold()).foregroundColor(.vtRed); Text("долг").font(.caption2).foregroundColor(.secondary) } }
                                else { Text("✓ оплачено").font(.caption.bold()).foregroundColor(.vtGreen) }
                            }
                            .opacity(x["cancel"].bool ? 0.5 : 1)
                        }
                    }
                }
                if g["program"].exists { Section("Программа") { Text(g["program"].str).font(.subheadline) } }
            }
            .listStyle(.insetGrouped)
            .navigationTitle(g["title"].str).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { if g["status"].str == "plan" && !store.isAdmin { store.say("📅 Тур в планах — набор ещё не начат") } else { addNew = true } } label: { Label("Участник", systemImage: "person.badge.plus") }
                }
            }
            .sheet(item: $member) { m in NavigationStack { MemberFormView(gid: id, index: m.id) } }
            .sheet(isPresented: $addNew) { NavigationStack { MemberFormView(gid: id, index: nil) } }
        } else {
            EmptyState(icon: "🤷", title: "Тур не найден")
        }
    }
}

struct Kpi: View {
    let v: String; let l: String; let c: Color
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(v).font(.headline).foregroundColor(c).lineLimit(1).minimumScaleFactor(0.6)
            Text(l).font(.caption).foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(10).background(Color(.tertiarySystemFill)).clipShape(RoundedRectangle(cornerRadius: 12))
    }
}

struct MemberFormView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    let gid: String
    let index: Int?
    @State private var x: J = .o([:])
    @State private var payAmount = ""
    @State private var payMethod = "наличные"
    @State private var hasBirth = false
    @State private var birth = Date()
    @State private var priceS = ""
    @State private var loaded = false
    @State private var busy = false

    var g: J? { store.groups.first { $0["id"].str == gid } }
    var cu: String { let c = g?["currency"].str ?? ""; return c.isEmpty ? "$" : c }
    func b(_ k: String, upper: Bool = false) -> Binding<String> { Binding(get: { x[k].str }, set: { x[k] = .s(upper ? $0.uppercased() : $0) }) }

    var body: some View {
        let orig = index.flatMap { i in g?["members"][i] }
        let paid = orig.map(memberPaid) ?? 0
        let left = (orig?["price"].num ?? 0) - paid
        Form {
            if let o = orig {
                Section {
                    HStack { Kpi(v: Fmt.money(paid, cu), l: "Оплатил", c: .vtGreen); Kpi(v: Fmt.money(max(0, left), cu), l: "Осталось", c: left > 0 ? .vtRed : .vtGreen) }
                }
                if !o["cancel"].bool && left > 0 {
                    Section("Принять оплату") {
                        TextField("Сумма, \(cu)", text: $payAmount).keyboardType(.decimalPad)
                        Picker("Способ", selection: $payMethod) { ForEach(["наличные", "карта", "перевод"], id: \.self) { Text($0) } }
                        Button { pay() } label: { Label("💵 Записать оплату", systemImage: "banknote") }.disabled(busy)
                    }
                }
                if !o["payments"].arr.isEmpty {
                    Section("Оплаты") {
                        ForEach(Array(o["payments"].arr.enumerated()), id: \.offset) { _, p in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(Fmt.money(p["amount"].num, cu) + " · " + p["method"].str).font(.subheadline.bold())
                                Text(Fmt.d(p["date"].str) + " · " + p["by"].str).font(.caption).foregroundColor(.secondary)
                            }
                        }
                    }
                }
            }
            Section("Участник") {
                TextField("Имя (как в паспорте)", text: b("name"))
                TextField("Телефон", text: b("phone")).keyboardType(.phonePad)
                TextField("Паспорт", text: b("passport", upper: true)).textInputAutocapitalization(.characters)
                TextField("@telegram", text: b("tg")).textInputAutocapitalization(.never).autocorrectionDisabled()
                Toggle("Дата рождения", isOn: $hasBirth)
                if hasBirth { DatePicker("Родился", selection: $birth, in: ...Date(), displayedComponents: .date) }
                TextField("Цена, \(cu)", text: $priceS).keyboardType(.decimalPad)
                TextField("Размещение (DBL с …)", text: b("room"))
                TextField("Заметки", text: b("notes"), axis: .vertical).lineLimit(1...5)
            }
        }
        .navigationTitle(orig?["name"].str ?? "Новый участник").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) { Button("Сохранить") { save() }.bold().disabled(busy) }
        }
        .onAppear {
            guard !loaded else { return }
            loaded = true
            if let o = orig { x = o; payAmount = left > 0 ? J.d(left).str : "" } else { x = ["name": "", "price": .d(g?["price"].num ?? 0), "payments": [], "docs": []] }
            priceS = x["price"].num > 0 ? x["price"].str : ""
            if let d = Fmt.date(x["birth"].str) { birth = d; hasBirth = true }
        }
    }

    func save() {
        guard var gg = g else { return }
        if x["name"].str.trimmingCharacters(in: .whitespaces).isEmpty { store.say("Впишите имя"); return }
        var nx = x
        nx["tg"] = .s(x["tg"].str.replacingOccurrences(of: "@", with: ""))
        nx["birth"] = .s(hasBirth ? Fmt.ymd.string(from: birth) : "")
        nx["price"] = .d(J.s(priceS).num)
        var ms = gg["members"].arr
        if let i = index, i < ms.count { ms[i] = nx } else { ms.append(nx) }
        gg["members"] = .a(ms)
        busy = true
        Task {
            do { try await store.putGroup(gg); store.haptic(); store.say(index == nil ? "Участник добавлен" : "Сохранено"); dismiss() }
            catch { store.say(error.localizedDescription) }
            busy = false
        }
    }
    func pay() {
        let a = J.s(payAmount).num
        guard a > 0, var gg = g, let i = index else { store.say("Введите сумму"); return }
        var ms = gg["members"].arr
        guard i < ms.count else { return }
        let pid = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8)).lowercased()
        ms[i]["payments"] = .a(ms[i]["payments"].arr + [["id": .s(pid), "amount": .d(a), "date": .s(Fmt.today()), "method": .s(payMethod), "by": .s(store.meName)]])
        gg["members"] = .a(ms)
        busy = true
        Task {
            do { try await store.putGroup(gg); store.haptic(); store.say("💵 Оплата записана"); payAmount = "" }
            catch { store.say(error.localizedDescription) }
            busy = false
        }
    }
}
