import SwiftUI

func usdOf(_ m: J, _ rate: Double) -> Double {
    var v = 0.0
    for (k, x) in m.obj { if k == "$" { v += x.num } else if k == "сум" && rate > 0 { v += x.num / rate } }
    return v.rounded()
}
func mapStr(_ m: [String: Double]) -> String {
    let e = m.filter { $0.value.rounded() != 0 }.sorted { $0.value > $1.value }
    if e.isEmpty { return "0" }
    return e.enumerated().map { i, kv in
        i == 0 ? (kv.value < 0 ? "−" : "") + Fmt.money(abs(kv.value), kv.key) : (kv.value < 0 ? " − " : " + ") + Fmt.money(abs(kv.value), kv.key)
    }.joined()
}
func hasMap(_ m: J) -> Bool { m.obj.values.contains { $0.num.rounded() != 0 } }

struct MonthSwitcher: View {
    @Binding var ym: String
    var body: some View {
        HStack {
            Button { shift(-1) } label: { Image(systemName: "chevron.left").padding(10).background(Color(.tertiarySystemFill)).clipShape(Circle()) }
            Spacer()
            Text(Fmt.monthTitle(ym)).font(.headline)
            Spacer()
            Button { shift(1) } label: { Image(systemName: "chevron.right").padding(10).background(Color(.tertiarySystemFill)).clipShape(Circle()) }
                .disabled(ym >= Fmt.month())
        }
    }
    func shift(_ n: Int) {
        guard let d = Fmt.date(ym + "-01"), let x = Fmt.cal.date(byAdding: .month, value: n, to: d) else { return }
        ym = String(Fmt.ymd.string(from: x).prefix(7))
        UISelectionFeedbackGenerator().selectionChanged()
    }
}

struct PayView: View {
    @EnvironmentObject var store: Store
    @State private var ym = Fmt.month()
    @State private var d: J = .null
    @State private var book: [J] = []
    @State private var err: String?
    @State private var addKind: String?
    @State private var tour: J?

    var body: some View {
        List {
            Section { MonthSwitcher(ym: $ym) }.listRowBackground(Color.clear)
            if let e = err { Text(e).foregroundColor(.vtRed) }
            if !d.isNull {
                let r = d["rate"].num
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("К выплате").font(.subheadline).foregroundColor(.white.opacity(0.8))
                        Text(Fmt.money(usdOf(d["pay"], r), "$")).font(.system(size: 36, weight: .bold)).foregroundColor(.white)
                        Text("начислено " + Fmt.money(usdOf(d["total"], r), "$") + (hasMap(d["advance"]) ? " · аванс " + Fmt.money(usdOf(d["advance"], r), "$") : "")).font(.caption).foregroundColor(.white.opacity(0.8))
                        HStack { Text("\(Int(d["pct"].num))%").font(.title3.bold()); Text("от дохода").font(.caption) }.foregroundColor(.white)
                    }
                    .padding(16).frame(maxWidth: .infinity, alignment: .leading)
                    .background(LinearGradient(colors: [Color(hex: 0x02275C), Color(hex: 0x0B6BFF)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .listRowInsets(EdgeInsets())
                }
                Section {
                    let cnt = Int(d["count"].num), tn = max(1, Int(d["tierN"].num))
                    ProgressView(value: Double(min(cnt, tn)), total: Double(tn)).tint(.vtOrange)
                    Text(cnt >= tn ? "🔥 \(Int(d["tierPct"].num))% на все туры месяца — продано \(cnt)" : "Продано \(cnt) · ещё \(tn - cnt) до \(Int(d["tierPct"].num))%").font(.caption).foregroundColor(.secondary)
                    KV(k: "\(Int(d["pct"].num))% от чистого дохода", v: Fmt.money(usdOf(d["earn"], r), "$"))
                    if hasMap(d["bonus"]) { KV(k: "Сверх прайса \(Int(d["share"].num))%", v: Fmt.money(usdOf(d["bonus"], r), "$")) }
                    if hasMap(d["salary"]) { KV(k: "Оклад", v: Fmt.money(usdOf(d["salary"], r), "$")) }
                    if hasMap(d["extra"]) { KV(k: "🎁 Бонусы", v: Fmt.money(usdOf(d["extra"], r), "$")) }
                    if hasMap(d["fines"]) { KV(k: "Штрафы", v: "−" + Fmt.money(usdOf(d["fines"], r), "$"), color: .vtRed) }
                    if hasMap(d["advance"]) { KV(k: "Аванс", v: "−" + Fmt.money(usdOf(d["advance"], r), "$"), color: .vtRed) }
                    if r > 0 { Text("💱 1 $ = \(Fmt.money(r, "сум")) · курс пишет руководитель").font(.caption).foregroundColor(.secondary) }
                }
                Section("Туры за месяц · \(d["tours"].arr.count)") {
                    if d["tours"].arr.isEmpty { Text("Продаж пока нет").foregroundColor(.secondary) }
                    ForEach(d["tours"].arr, id: \.self) { t in
                        Button { tour = t } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(t["tour"].str.isEmpty ? "Тур" : t["tour"].str).font(.subheadline.weight(.semibold)).foregroundColor(.primary).lineLimit(1)
                                    Text(t["client"].str + " · " + Fmt.d(t["date"].str)).font(.caption).foregroundColor(.secondary)
                                }
                                Spacer()
                                Text("+" + Fmt.money(t["earn"].num + t["bonus"].num, t["cur"].str)).font(.subheadline.bold()).foregroundColor(.vtGreen)
                            }
                        }
                    }
                }
                bookSection
            } else if err == nil {
                HStack { Spacer(); ProgressView(); Spacer() }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Моя зарплата")
        .task(id: ym) { await load() }
        .refreshable { await load() }
        .sheet(item: Binding(get: { addKind.map { StepID(id: $0) } }, set: { addKind = $0?.id })) { k in
            NavigationStack { BookForm(kind: k.id, ym: ym) { Task { await load() } } }.presentationDetents([.medium, .large])
        }
        .sheet(item: Binding(get: { tour.map { TourRef(j: $0) } }, set: { tour = $0?.j })) { t in
            NavigationStack {
                List {
                    KV(k: "Клиент", v: t.j["client"].str)
                    KV(k: "Дата продажи", v: Fmt.d(t.j["date"].str))
                    KV(k: "Цена", v: Fmt.money(t.j["price"].num, t.j["cur"].str))
                    KV(k: "Доход агентства", v: Fmt.money(t.j["profit"].num, t.j["cur"].str))
                    KV(k: "Я заработал", v: Fmt.money(t.j["earn"].num + t.j["bonus"].num, t.j["cur"].str), color: .vtGreen)
                }
                .navigationTitle("✈️ " + (t.j["tour"].str.isEmpty ? "Тур" : t.j["tour"].str)).navigationBarTitleDisplayMode(.inline)
            }
            .presentationDetents([.medium])
        }
    }

    var bookSection: some View {
        var inc: [String: Double] = [:], out: [String: Double] = [:]
        for e in book { if e["kind"].str == "in" { inc[e["cur"].str, default: 0] += e["amount"].num } else { out[e["cur"].str, default: 0] += e["amount"].num } }
        var bal: [String: Double] = [:]
        for k in Set(inc.keys).union(out.keys) { bal[k] = (inc[k] ?? 0) - (out[k] ?? 0) }
        return Section {
            KV(k: "Доход", v: mapStr(inc), color: .vtGreen)
            KV(k: "Расход", v: mapStr(out), color: .vtRed)
            KV(k: "Остаток", v: mapStr(bal))
            HStack {
                Button("＋ Доход") { addKind = "in" }.buttonStyle(.borderedProminent)
                Button("− Расход") { addKind = "out" }.buttonStyle(.bordered)
            }
            ForEach(book, id: \.self) { e in
                HStack {
                    VStack(alignment: .leading) { Text(e["cat"].str + (e["note"].exists ? " · " + e["note"].str : "")).font(.subheadline); Text(Fmt.d(e["date"].str)).font(.caption).foregroundColor(.secondary) }
                    Spacer()
                    Text((e["kind"].str == "in" ? "+" : "−") + Fmt.money(e["amount"].num, e["cur"].str)).bold().foregroundColor(e["kind"].str == "in" ? .vtGreen : .vtRed)
                }
                .swipeActions { Button(role: .destructive) { Task { try? await API.shared.call("DELETE", "/api/book/" + e["id"].str); await load() } } label: { Label("Удалить", systemImage: "trash") } }
            }
        } header: { Text("📒 Моя книжка") }
    }

    func load() async {
        do {
            async let a = API.shared.get("/api/pay/me?month=" + ym)
            async let b = API.shared.get("/api/book?month=" + ym)
            let (x, y) = try await (a, b)
            d = x; book = y["list"].arr; err = nil
        } catch { err = error.localizedDescription }
    }
}

struct TourRef: Identifiable { let j: J; var id: Int { j.hashValue } }

struct BookForm: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    let kind: String
    let ym: String
    let done: () -> Void
    @State private var amount = ""
    @State private var cur = "сум"
    @State private var cat = ""
    @State private var note = ""
    @State private var date = Date()
    var cats: [String] { kind == "in" ? ["Зарплата", "Аванс", "Бонус", "Подработка", "Подарок", "Прочее"] : ["Еда", "Транспорт", "Связь", "Семья", "Покупки", "Кредит", "Здоровье", "Ремонт", "Прочее"] }
    var body: some View {
        Form {
            TextField("Сумма", text: $amount).keyboardType(.decimalPad)
            Picker("Валюта", selection: $cur) { Text("сум").tag("сум"); Text("$").tag("$") }.pickerStyle(.segmented)
            Picker(kind == "in" ? "Откуда" : "На что", selection: $cat) { ForEach(cats, id: \.self) { Text($0) } }
            TextField("Заметка (необязательно)", text: $note)
            DatePicker("Дата", selection: $date, displayedComponents: .date)
        }
        .navigationTitle(kind == "in" ? "＋ Доход" : "− Расход").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) { Button("Сохранить") { save() }.bold() }
        }
        .onAppear {
            cat = cats[0]
            if ym != Fmt.month(), let d = Fmt.date(ym + "-01") { date = d }
        }
    }
    func save() {
        let a = J.s(amount).num
        guard a > 0 else { store.say("Введите сумму"); return }
        Task {
            do {
                try await API.shared.call("POST", "/api/book", body: ["kind": .s(kind), "amount": .d(a), "cur": .s(cur), "cat": .s(cat), "note": .s(note), "date": .s(Fmt.ymd.string(from: date))])
                store.haptic(); store.say(kind == "in" ? "Доход записан" : "Расход записан"); done(); dismiss()
            } catch { store.say(error.localizedDescription) }
        }
    }
}
