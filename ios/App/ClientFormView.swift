import SwiftUI

struct ClientFormView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    let kind: String
    var editId: String? = nil
    var forceStatus: String? = nil

    @State private var loaded = false
    @State private var base: J = .o([:])
    @State private var st = "new"
    @State private var name = ""
    @State private var phone = ""
    @State private var tg = ""
    @State private var source = ""
    @State private var wish = ""
    @State private var tags = ""
    @State private var remindOn = true
    @State private var remind = Date()
    @State private var tour = ""
    @State private var from = Date()
    @State private var to = Date()
    @State private var hasFrom = false
    @State private var hasTo = false
    @State private var price = ""
    @State private var basePrice = ""
    @State private var commission = ""
    @State private var currency = "$"
    @State private var hasBirth = false
    @State private var birth = Date()
    @State private var buyDate = Date()
    @State private var agent = ""
    @State private var vstage = ""
    @State private var notes = ""
    @State private var busy = false
    @State private var confirmDelete = false
    @State private var dup: Client?

    var isVisa: Bool { base["kind"].str == "visa" || (editId == nil && kind == "visa") }
    var existing: Client? { editId.flatMap { store.client($0) } }

    var body: some View {
        Form {
            Section {
                Picker("Статус", selection: $st) {
                    Text("Интересуется").tag("new")
                    Text(isVisa ? "Согласован" : "Купил").tag("bought")
                    Text("Отказался").tag("lost")
                }
                .pickerStyle(.segmented)
            }
            Section("Клиент") {
                TextField("Имя и фамилия", text: $name).textInputAutocapitalization(.words)
                TextField("+998 __ ___ __ __", text: $phone).keyboardType(.phonePad).disabled(existing?.masked == true)
                TextField("@telegram", text: $tg).textInputAutocapitalization(.never).autocorrectionDisabled()
                Picker("Откуда узнал", selection: $source) {
                    Text("—").tag("")
                    ForEach(SOURCES, id: \.self) { Text($0).tag($0) }
                    if !source.isEmpty && !SOURCES.contains(source) { Text(source).tag(source) }
                }
            }
            if let d = dup {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("👀 Такой клиент уже есть").bold()
                        Text(d.name + " · " + d.phone).font(.subheadline)
                        if d.j["wish"].exists { Text("Хотел: " + d.j["wish"].str).font(.caption).foregroundColor(.secondary).lineLimit(2) }
                        HStack {
                            Button("Это другой клиент") { dupSkip.insert(d.id); dup = nil }.buttonStyle(.bordered)
                            if d.status == "bought" { Button("Повторный") { dupSkip.insert(d.id); tags = (tags + " #повторный").trimmingCharacters(in: .whitespaces); dup = nil }.buttonStyle(.borderedProminent) }
                        }
                    }
                }
            }
            Section(isVisa ? "Что нужно" : "Что хочет") {
                TextField(isVisa ? "Страна, тип визы, сроки…" : "Куда, когда, сколько человек, бюджет…", text: $wish, axis: .vertical).lineLimit(2...6)
                TextField("#Дубай #март", text: $tags).textInputAutocapitalization(.never)
            }
            if st == "new" {
                Section("Напомнить позвонить") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack {
                            ForEach([(1, "Завтра"), (3, "3 дня"), (7, "Неделя"), (14, "2 недели")], id: \.0) { d in
                                Button(d.1) { remindOn = true; remind = Fmt.cal.date(byAdding: .day, value: d.0, to: Date()) ?? Date() }.buttonStyle(.bordered)
                            }
                            Button("Не напоминать") { remindOn = false }.buttonStyle(.bordered).tint(.gray)
                        }
                    }
                    Toggle("Напомнить", isOn: $remindOn)
                    if remindOn { DatePicker("Дата", selection: $remind, displayedComponents: .date) }
                }
            }
            if st == "bought" {
                Section(isVisa ? "Виза" : "Продажа") {
                    TextField(isVisa ? "Виза (страна, тип)" : "Тур (страна, отель)", text: $tour)
                    Toggle(isVisa ? "Дата подачи" : "Вылет", isOn: $hasFrom)
                    if hasFrom { DatePicker(isVisa ? "Подача" : "Вылет", selection: $from, displayedComponents: .date) }
                    Toggle(isVisa ? "Готовность" : "Возвращение", isOn: $hasTo)
                    if hasTo { DatePicker(isVisa ? "Готовность" : "Возвращение", selection: $to, displayedComponents: .date) }
                    HStack {
                        TextField(isVisa ? "Взяли с туриста" : "Цена продажи", text: $price).keyboardType(.decimalPad)
                        Picker("", selection: $currency) { ForEach(CURRENCIES, id: \.self) { Text($0).tag($0) } }.labelsHidden().frame(width: 80)
                    }
                    TextField(isVisa ? "Расходы и сбор" : "Цена по прайсу", text: $basePrice).keyboardType(.decimalPad)
                    HStack {
                        TextField(isVisa ? "Прибыль" : "Комиссия", text: $commission).keyboardType(.decimalPad).disabled(isVisa)
                        if !isVisa, let s = suggested { Button("≈ \(Fmt.money(s, currency))") { commission = String(s) }.font(.caption).buttonStyle(.bordered) }
                    }
                    if !isVisa, suggested != nil {
                        Text("Заработок: \(pct)% от прайса, −1% банка от себестоимости").font(.caption).foregroundColor(.secondary)
                    }
                    Toggle("🎂 Дата рождения туриста", isOn: $hasBirth)
                    if hasBirth { DatePicker("Родился", selection: $birth, in: ...Date(), displayedComponents: .date) }
                    DatePicker("Дата продажи", selection: $buyDate, displayedComponents: .date)
                    if store.isAdmin {
                        Picker("Агент", selection: $agent) { ForEach(Array(Set(store.staff + [agent].filter { !$0.isEmpty })).sorted(), id: \.self) { Text($0).tag($0) } }
                    } else { KV(k: "Агент", v: agent) }
                    if isVisa {
                        Picker("Этап визы", selection: $vstage) { Text("—").tag(""); ForEach(VST, id: \.0) { Text($0.1).tag($0.0) } }
                    }
                }
                .onChange(of: price) { _ in if isVisa { visaProfit() } }
                .onChange(of: basePrice) { _ in if isVisa { visaProfit() } }
            }
            Section("Заметки") {
                TextField("Любая дополнительная информация", text: $notes, axis: .vertical).lineLimit(3...10)
            }
            if let e = existing, store.isAdmin || e.j["createdBy"].str == store.meName {
                Section { Button("Удалить карточку", role: .destructive) { confirmDelete = true } }
            }
        }
        .navigationTitle(existing?.name ?? (isVisa ? "Новая виза" : "Новый клиент"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) { Button { save() } label: { if busy { ProgressView() } else { Text("Сохранить").bold() } }.disabled(busy) }
        }
        .onAppear(perform: fill)
        .onChange(of: name) { _ in checkDup() }
        .onChange(of: phone) { _ in checkDup() }
        .confirmationDialog("Удалить карточку?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Удалить", role: .destructive) {
                Task { do { try await store.delete(editId ?? ""); store.say("Удалено"); dismiss() } catch { store.say(error.localizedDescription) } }
            }
        } message: { Text((existing?.name ?? "") + " будет удалён у всех сотрудников.") }
    }

    @State private var dupSkip = Set<String>()
    func checkDup() {
        guard editId == nil else { return }
        let nn: (String) -> String = { $0.lowercased().replacingOccurrences(of: "ё", with: "е").split(separator: " ").map(String.init).sorted().joined(separator: " ") }
        let pk: (String) -> String = { let d = phoneDigits($0); return d.count >= 7 ? String(d.suffix(9)) : "" }
        let n = nn(name), p = pk(phone)
        dup = store.clients.first { x in
            guard x.isVisa == isVisa, !dupSkip.contains(x.id) else { return false }
            return !n.isEmpty && nn(x.name) == n && !p.isEmpty && pk(x.phone) == p
        }
    }

    var pct: Double { let p = base["commissionPct"].num; return p > 0 ? p : 8 }
    var suggested: Double? {
        let list = J.s(basePrice).num, sold = J.s(price).num
        guard list > 0 || sold > 0 else { return nil }
        let r: (Double) -> Double = { ($0 * 100).rounded() / 100 }
        let b = list > 0 ? list : sold
        var com = r(b * pct / 100)
        let cost = r(b - com)
        if list > 0 && sold > 0 && sold < list { com = r(sold - cost) }
        if cost > 0 { com = r(com - cost / 100) }
        return com
    }
    func visaProfit() {
        let p = J.s(price).num - J.s(basePrice).num
        commission = price.isEmpty && basePrice.isEmpty ? "" : J.d((p * 100).rounded() / 100).str
    }

    func fill() {
        guard !loaded else { return }
        loaded = true
        let c = existing?.j ?? .o(["status": "new"])
        base = c
        if editId == nil && kind == "visa" { base["kind"] = "visa" }
        st = forceStatus ?? (c["status"].str.isEmpty ? "new" : c["status"].str)
        name = c["name"].str; phone = c["phone"].str; tg = c["tg"].exists ? "@" + c["tg"].str : ""
        source = c["source"].str; wish = c["wish"].str; tags = c["tags"].str; notes = c["notes"].str
        if editId == nil { remind = Fmt.cal.date(byAdding: .day, value: 3, to: Date()) ?? Date(); remindOn = true }
        else if let d = Fmt.date(c["remind"].str) { remind = d; remindOn = true } else { remindOn = false }
        tour = c["tour"].str
        if let d = Fmt.date(c["from"].str) { from = d; hasFrom = true }
        if let d = Fmt.date(c["to"].str) { to = d; hasTo = true }
        price = c["price"].str; basePrice = c["basePrice"].str; commission = c["commission"].str
        currency = c["currency"].str.isEmpty ? "$" : c["currency"].str
        if let d = Fmt.date(c["birth"].str) { birth = d; hasBirth = true }
        if let d = Fmt.date(c["buyDate"].str) { buyDate = d }
        agent = c["agent"].str.isEmpty ? store.meName : c["agent"].str
        vstage = c["vstage"].str
    }

    func save() {
        let tgN = tg.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "@", with: "").replacingOccurrences(of: "https://t.me/", with: "")
        if !tgN.isEmpty && (tgN.count < 3 || tgN.count > 32 || !tgN.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") })) {
            store.say("Telegram: латиница, цифры и _, 3–32 символа"); return
        }
        if name.trimmingCharacters(in: .whitespaces).isEmpty && phone.trimmingCharacters(in: .whitespaces).isEmpty { store.say("Впишите имя или телефон"); return }
        var d = base
        let tr: (String) -> String = { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        d["name"] = .s(tr(name)); d["phone"] = .s(tr(phone)); d["tg"] = .s(tgN); d["source"] = .s(source)
        d["wish"] = .s(tr(wish)); d["tags"] = .s(normTags(tags)); d["notes"] = .s(tr(notes)); d["status"] = .s(st)
        if editId == nil { d["called"] = .s(Fmt.today()) }
        if st == "new" { d["remind"] = .s(remindOn ? Fmt.ymd.string(from: remind) : "") }
        if st == "bought" {
            d["remind"] = ""
            d["tour"] = .s(tr(tour)); d["from"] = .s(hasFrom ? Fmt.ymd.string(from: from) : ""); d["to"] = .s(hasTo ? Fmt.ymd.string(from: to) : "")
            d["price"] = .s(tr(price)); d["basePrice"] = .s(tr(basePrice)); d["commission"] = .s(tr(commission)); d["currency"] = .s(currency)
            d["buyDate"] = .s(Fmt.ymd.string(from: buyDate)); d["birth"] = .s(hasBirth ? Fmt.ymd.string(from: birth) : "")
            if store.isAdmin { d["agent"] = .s(agent) }
            if isVisa { d["vstage"] = .s(vstage) }
        }
        if isVisa { d["kind"] = "visa" }
        if d["leadNew"] == .b(true) { d["leadNew"] = .b(false); if !d["owner"].exists { d["owner"] = .s(store.meName) } }
        busy = true
        let wasBought = existing?.status == "bought"
        Task {
            do {
                try await store.save(d)
                store.haptic()
                store.say(st == "bought" && !wasBought ? "🎉 Продажа сохранена!" : editId != nil ? "Сохранено" : "Клиент добавлен")
                dismiss()
            } catch { store.haptic(false); store.say("Не сохранено: " + error.localizedDescription) }
            busy = false
        }
    }
}

func normTags(_ s: String) -> String {
    var seen = Set<String>()
    return s.split(whereSeparator: { $0 == " " || $0 == "," }).map { t -> String in
        let x = String(t).trimmingCharacters(in: .punctuationCharacters.subtracting(CharacterSet(charactersIn: "#")))
        return x.hasPrefix("#") ? x : "#" + x
    }
    .filter { $0.count > 1 && seen.insert($0.lowercased()).inserted }
    .joined(separator: " ")
}
