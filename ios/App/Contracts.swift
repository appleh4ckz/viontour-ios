import SwiftUI
import SafariServices

struct ContractsView: View {
    @EnvironmentObject var store: Store
    @State private var filter = "all"
    @State private var loading = true
    @State private var showNew = false

    func match(_ c: J) -> Bool {
        let s = c["status"].str
        switch filter { case "all": return true; case "wait": return s == "sent" || s == "opened"; default: return s == filter }
    }
    var body: some View {
        let list = store.contracts.filter(match).sorted { $0["created"].int > $1["created"].int }
        List {
            Picker("", selection: $filter) { Text("Все").tag("all"); Text("Черновики").tag("draft"); Text("Ждут").tag("wait"); Text("Подписаны").tag("signed") }
                .pickerStyle(.segmented).listRowBackground(Color.clear)
            if loading && store.contracts.isEmpty { HStack { Spacer(); ProgressView(); Spacer() } }
            else if list.isEmpty { EmptyState(icon: "📄", title: "Договоров нет", text: "Создайте договор из карточки клиента или кнопкой «+»") }
            ForEach(list, id: \.self) { c in
                NavigationLink { ContractDetailView(id: c["id"].str) } label: { ContractRow(c: c) }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Договоры")
        .toolbar { ToolbarItem(placement: .primaryAction) { Button { showNew = true } label: { Image(systemName: "plus.circle.fill") } } }
        .sheet(isPresented: $showNew) { NavigationStack { ContractFormView() } }
        .task { await store.loadContracts(); loading = false }
        .refreshable { await store.loadContracts() }
    }
}

struct ContractRow: View {
    let c: J
    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 3) {
                Text("№ " + c["no"].str).font(.caption.weight(.bold)).foregroundColor(.secondary)
                Text(c["f"]["cname"].str.isEmpty ? "—" : c["f"]["cname"].str).font(.body.weight(.semibold))
                Text([c["f"]["route"].str, c["f"]["dates"].str].filter { !$0.isEmpty }.joined(separator: " · ")).font(.caption).foregroundColor(.secondary).lineLimit(2)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 4) {
                if c["f"]["usd"].exists {
                    Text(c["f"]["usd"].str + " $").font(.subheadline.bold())
                    if c["f"]["uzs"].exists { Text(c["f"]["uzs"].str + " сум").font(.caption2).foregroundColor(.secondary) }
                } else {
                    Text(ctMoney(c)).font(.subheadline.bold())
                }
                Pill(text: ctLabel(c), color: ctColor(c["status"].str))
            }
            .fixedSize()
        }
        .padding(.vertical, 3)
    }
}

struct ContractDetailView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    let id: String
    @State private var edit = false
    @State private var safari: URL?
    @State private var ask: String?

    var body: some View {
        Group {
            if let c = store.contracts.first(where: { $0["id"].str == id }) { content(c) }
            else { ProgressView().task { await store.loadContracts() } }
        }
        .navigationTitle("Договор").navigationBarTitleDisplayMode(.inline)
    }

    func content(_ c: J) -> some View {
        let f = c["f"], st = c["status"].str
        let foreign = c["mine"] == .b(false)
        let locked = st == "signed" || st == "cancelled" || foreign
        return List {
            Section {
                VStack(spacing: 8) {
                    Text("📄").font(.system(size: 44))
                    Text("№ " + c["no"].str).font(.title2.bold())
                    Text(f["cname"].str + (f["cphone"].exists ? " · " + f["cphone"].str : "")).foregroundColor(.secondary).multilineTextAlignment(.center)
                    Pill(text: ctLabel(c), color: ctColor(st))
                    if c["signed"].int > 0 {
                        Text(Fmt.dhm.string(from: Fmt.ms(c["signed"].int)) + (c["signPhone"].exists ? " · тел. " + c["signPhone"].str : "")).font(.caption).foregroundColor(.secondary)
                    }
                }
                .frame(maxWidth: .infinity)
            }
            if !locked {
                Section {
                    HStack {
                        Button { share(c, "tg") } label: { Label("Telegram", systemImage: "paperplane.fill").frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent).tint(Color(hex: 0x229ED9))
                        Button { share(c, "wa") } label: { Label("WhatsApp", systemImage: "phone.bubble.left.fill").frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent).tint(Color(hex: 0x25D366))
                    }
                    HStack {
                        Button { share(c, "copy") } label: { Text("Ссылку").frame(maxWidth: .infinity) }.buttonStyle(.bordered)
                        Button { share(c, "msg") } label: { Text("Сообщение").frame(maxWidth: .infinity) }.buttonStyle(.bordered)
                    }
                } header: { Text("Отправить клиенту на подпись") } footer: {
                    Text(st == "opened" ? "👀 Клиент открыл договор — ждём подпись" : "После подписи статус сменится сам")
                }
            }
            Section("Договор") {
                KV(k: "Маршрут", v: f["route"].str)
                KV(k: "Даты", v: f["dates"].str)
                KV(k: "Отель", v: [f["hotel"].str, f["meal"].str].filter { !$0.isEmpty }.joined(separator: ", "))
                KV(k: "Стоимость", v: ctMoney(c))
                KV(k: "Курс", v: f["rate"].exists ? "1 $ = " + f["rate"].str + " сум" : "")
                KV(k: "Язык", v: f["lang"].str == "ru" ? "🇷🇺 Русский" : f["lang"].str == "uz" ? "🇺🇿 O‘zbekcha" : "")
                KV(k: "Составил", v: c["by"].str)
                KV(k: "Создан", v: c["created"].int > 0 ? Fmt.dhm.string(from: Fmt.ms(c["created"].int)) : "")
            }
            Section("Действия") {
                Button { if let u = URL(string: c["url"].str + "?staff=1") { safari = u } } label: { Label("Открыть / PDF", systemImage: "eye") }
                if !locked {
                    Button { edit = true } label: { Label("Изменить", systemImage: "square.and.pencil") }
                    Button { ask = "paper" } label: { Label("Подписан в офисе", systemImage: "signature") }
                }
                if st != "cancelled" && !foreign { Button(role: .destructive) { ask = "cancel" } label: { Label("Аннулировать", systemImage: "xmark.circle") } }
                if store.isAdmin || (c["by"].str == store.meName && (st == "draft" || st == "cancelled")) {
                    Button(role: .destructive) { ask = "del" } label: { Label("Удалить договор", systemImage: "trash") }
                }
            }
        }
        .sheet(isPresented: $edit) { NavigationStack { ContractFormView(editId: id) } }
        .sheet(item: Binding(get: { safari.map { SafariItem(url: $0) } }, set: { safari = $0?.url })) { s in SafariView(url: s.url).ignoresSafeArea() }
        .confirmationDialog(ask == "paper" ? "Подписан в офисе?" : ask == "cancel" ? "Аннулировать договор?" : "Удалить договор \(c["no"].str)?",
                            isPresented: Binding(get: { ask != nil }, set: { if !$0 { ask = nil } }), titleVisibility: .visible) {
            Button(ask == "paper" ? "Да, подписан" : ask == "cancel" ? "Аннулировать" : "Удалить", role: ask == "paper" ? nil : .destructive) { act(c, ask ?? "") }
        } message: {
            Text(ask == "paper" ? "Ссылка для онлайн-подписи перестанет работать." : ask == "cancel" ? "Ссылка перестанет работать. Договор останется в архиве." : st == "signed" ? "⚠️ Договор подписан клиентом. Удаляйте только тестовые или ошибочные." : "Договор исчезнет из CRM.")
        }
    }

    func act(_ c: J, _ a: String) {
        Task {
            do {
                switch a {
                case "paper": try await API.shared.call("POST", "/api/contracts/" + id + "/paper"); store.say("Договор подписан")
                case "cancel": try await API.shared.call("POST", "/api/contracts/" + id + "/cancel"); store.say("Договор аннулирован")
                case "del": try await API.shared.call("DELETE", "/api/contracts/" + id); store.say("Договор удалён"); dismiss()
                default: break
                }
                store.haptic()
                await store.loadContracts(); await store.loadClients()
            } catch { store.haptic(false); store.say(error.localizedDescription) }
        }
    }

    func share(_ c: J, _ how: String) {
        Task {
            if c["status"].str == "draft" {
                _ = try? await API.shared.call("POST", "/api/contracts/" + id + "/send")
            }
            let url = c["url"].str
            let msg = contractMessage(c, agency: store.agency, withLink: how != "tg")
            switch how {
            case "tg":
                let u = "https://t.me/share/url?url=" + enc("📄 " + url) + "&text=" + enc("\n" + msg)
                if let x = URL(string: u) { await UIApplication.shared.open(x) }
            case "wa":
                let u = "https://wa.me/" + phoneDigits(c["f"]["cphone"].str) + "?text=" + enc(msg)
                if let x = URL(string: u) { await UIApplication.shared.open(x) }
            case "copy": UIPasteboard.general.string = url; store.say("Ссылка скопирована")
            default: UIPasteboard.general.string = msg; store.say("Сообщение скопировано")
            }
            await store.loadContracts(); await store.loadClients()
        }
    }
    func enc(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._~"))) ?? s }
}

/// Сообщение клиенту со ссылкой на договор (как в веб-версии)
func contractMessage(_ c: J, agency a: J, withLink: Bool) -> String {
    let f = c["f"], ru = f["lang"].str == "ru"
    let br = a["brand"].exists ? a["brand"].str : a["name"].str
    let parts = f["cname"].str.split(separator: " ").map(String.init)
    let first0 = parts.count > 1 ? parts[1] : (parts.first ?? "")
    let first = first0.isEmpty ? "" : first0.prefix(1).uppercased() + first0.dropFirst().lowercased()
    let money = f["usd"].exists ? f["usd"].str + " $" + (f["uzs"].exists ? " (" + f["uzs"].str + (ru ? " сум)" : " so‘m)") : "") : [f["total"].str, f["currency"].str].filter { !$0.isEmpty }.joined(separator: " ")
    var L: [String] = []
    L.append(ru ? "🌴 Здравствуйте" + (first.isEmpty ? "" : ", " + first) + "!" : "🌴 Assalomu alaykum" + (first.isEmpty ? "" : ", " + first) + "!")
    L.append(ru ? "Ваш договор на путешествие" + (br.isEmpty ? "" : " с " + br) + " готов ✅" : (br.isEmpty ? "" : br + " bilan ") + "sayohat shartnomangiz tayyor ✅")
    L.append("")
    L.append("📄 " + (ru ? "Договор" : "Shartnoma") + " № " + c["no"].str)
    if f["route"].exists { L.append("✈️ " + f["route"].str) }
    if f["dates"].exists { L.append("📅 " + f["dates"].str) }
    if f["hotel"].exists { L.append("🏨 " + [f["hotel"].str, f["meal"].str].filter { !$0.isEmpty }.joined(separator: ", ")) }
    if !money.isEmpty { L.append("💰 " + money) }
    L.append("")
    if withLink { L.append((ru ? "✍️ Ссылка для подписи:\n" : "✍️ Imzolash uchun havola:\n") + c["url"].str) }
    else { L.append(ru ? "✍️ Ссылка для подписи — выше 👆" : "✍️ Imzolash uchun havola — yuqorida 👆") }
    L.append("")
    L.append(ru ? "Откройте ссылку → прочитайте договор → напишите номер телефона → распишитесь → «ПРИНИМАЮ» 👍 Это займёт 2 минуты."
                : "Havolani oching → shartnomani o‘qing → telefon raqamingizni yozing → imzo qo‘ying → «QABUL QILDIM» 👍 Bu 2 daqiqa vaqt oladi.")
    L.append("")
    L.append(ru ? "📞 Контакты:" : "📞 Bog‘lanish:")
    if a["phone"].exists { L.append("☎️ " + a["phone"].str) }
    if a["tg"].exists { L.append("💬 Telegram: " + a["tg"].str) }
    if !br.isEmpty { L.append("🏢 " + br) }
    return L.joined(separator: "\n")
}

struct SafariItem: Identifiable { let url: URL; var id: String { url.absoluteString } }
struct SafariView: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController { SFSafariViewController(url: url) }
    func updateUIViewController(_ vc: SFSafariViewController, context: Context) {}
}

// MARK: - Новый договор / изменить

struct ContractFormView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    var editId: String? = nil
    var clientId: String? = nil

    @State private var f: [String: String] = [:]
    @State private var tourists: [[String]] = [["", "", ""]] // имя, паспорт, дата рождения
    @State private var dFrom = Date()
    @State private var dTo = Date()
    @State private var hasDates = false
    @State private var busy = false
    @State private var loaded = false

    func b(_ k: String) -> Binding<String> { Binding(get: { f[k] ?? "" }, set: { f[k] = $0 }) }
    func flag(_ k: String) -> Binding<Bool> { Binding(get: { (f[k] ?? "1") == "1" }, set: { f[k] = $0 ? "1" : "0" }) }

    var nights: Int { Fmt.cal.dateComponents([.day], from: Fmt.cal.startOfDay(for: dFrom), to: Fmt.cal.startOfDay(for: dTo)).day ?? 0 }
    var uzs: String {
        let u = J.s(f["usd"] ?? "").num, r = J.s(f["rate"] ?? "").num
        guard u > 0, r > 0 else { return "" }
        let nf = NumberFormatter(); nf.numberStyle = .decimal; nf.groupingSeparator = " "; nf.maximumFractionDigits = 0
        return (nf.string(from: NSNumber(value: (u * r).rounded())) ?? "")
    }

    var body: some View {
        Form {
            Section("Язык договора") {
                Picker("", selection: b("lang")) { Text("🇺🇿 O‘zbekcha").tag("uz"); Text("🇷🇺 Русский").tag("ru") }.pickerStyle(.segmented)
            }
            Section {
                ForEach(tourists.indices, id: \.self) { i in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(i == 0 ? "Заказчик" : "Турист \(i + 1)").font(.caption.weight(.bold)).foregroundColor(.secondary)
                        TextField("Ф.И.О. как в паспорте", text: Binding(get: { tourists[i][0] }, set: { tourists[i][0] = $0.uppercased() })).textInputAutocapitalization(.characters)
                        TextField("Паспорт (FA1234567)", text: Binding(get: { tourists[i][1] }, set: { tourists[i][1] = $0.uppercased() })).textInputAutocapitalization(.characters)
                    }
                }
                .onDelete { idx in if tourists.count > 1 { tourists.remove(atOffsets: idx) } }
                if tourists.count < 12 { Button("＋ Добавить туриста") { tourists.append(["", "", ""]) } }
                TextField("Телефон заказчика", text: b("cphone")).keyboardType(.phonePad)
            } header: { Text("Туристы") }
            Section("Тур") {
                Picker("Страна", selection: b("country")) {
                    Text("—").tag("")
                    ForEach(COUNTRIES, id: \.0) { Text($0.1).tag($0.0) }
                }
                TextField("Курорт / город", text: b("resort"))
                Toggle("Даты поездки", isOn: $hasDates)
                if hasDates {
                    DatePicker("Вылет", selection: $dFrom, displayedComponents: .date)
                    DatePicker("Прилёт", selection: $dTo, in: dFrom..., displayedComponents: .date)
                    Text(nights > 0 ? "🌙 \(nights) \(Fmt.plural(nights, "ночь", "ночи", "ночей"))" : "Выберите даты — ночи посчитаются сами").font(.caption).foregroundColor(.secondary)
                }
                if f["country"] == "XA" {
                    Picker("Отели", selection: b("hotelCat")) { Text("3*").tag("3"); Text("4*").tag("4"); Text("5*").tag("5"); Text("По программе").tag("0") }
                } else {
                    TextField("Отель", text: b("hotel"))
                }
                Picker("Питание", selection: b("meal")) {
                    Text("—").tag("")
                    ForEach([("BB", "Завтрак"), ("HB", "Завтрак и ужин"), ("FB", "Полный пансион"), ("AI", "Всё включено"), ("UAL", "Ультра всё вкл."), ("RO", "Без питания")], id: \.0) { Text($0.0 + " — " + $0.1).tag($0.0) }
                }
                Toggle("✈️ Авиабилеты", isOn: flag("incAvia"))
                Toggle("🚐 Трансфер", isOn: flag("incTrf"))
                Toggle("🛡 Страховка", isOn: flag("incIns"))
                if f["country"] == "XA" { Toggle("🧑‍✈️ Сопровождающий", isOn: flag("incGuide")) }
            }
            Section {
                TextField("Стоимость, $", text: b("usd")).keyboardType(.decimalPad)
                TextField("Курс: 1 $ = … сум", text: b("rate")).keyboardType(.decimalPad)
                if !uzs.isEmpty { KV(k: "В сумах", v: uzs + " сум") }
                if f["country"] == "XA" {
                    Picker("Оплата", selection: b("pay")) { Text("100% сразу").tag("100"); Text("Предоплата 30%").tag("30") }
                }
                TextField("Особые условия (необязательно)", text: b("special"), axis: .vertical).lineLimit(1...5)
            } header: { Text("Цена") }
        }
        .navigationTitle(editId == nil ? "Новый договор" : "Изменить договор").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) { Button { save() } label: { if busy { ProgressView() } else { Text("Сохранить").bold() } }.disabled(busy) }
        }
        .onAppear(perform: fill)
    }

    func fill() {
        guard !loaded else { return }
        loaded = true
        if let id = editId, let ex = store.contracts.first(where: { $0["id"].str == id }) {
            for (k, v) in ex["f"].obj { f[k] = v.str }
            let t = ex["tourists"].arr.map { r in [r[0].str, r[2].str, r[1].str] }
            tourists = t.isEmpty ? [[f["cname"] ?? "", f["cpass"] ?? "", ""]] : t
            if let a = Fmt.date(f["dFrom"] ?? ""), let b = Fmt.date(f["dTo"] ?? "") { dFrom = a; dTo = b; hasDates = true }
        } else {
            let cl = clientId.flatMap { store.client($0) }
            f["lang"] = UserDefaults.standard.string(forKey: "vt-ct-lang") ?? "uz"
            if let r = UserDefaults.standard.string(forKey: "vt-ct-rate") { f["rate"] = r }
            if let c = cl {
                tourists = [[c.name.uppercased(), "", c.j["birth"].str]]
                f["cphone"] = c.phone
                if c.j["price"].exists && c.cur == "$" { f["usd"] = c.j["price"].str }
                f["resort"] = c.j["tour"].str
                if let a = Fmt.date(c.j["from"].str), let b = Fmt.date(c.j["to"].str) { dFrom = a; dTo = b; hasDates = true }
            }
        }
        for k in ["incAvia", "incTrf", "incIns", "incGuide"] where f[k] == nil { f[k] = "1" }
        if f["hotelCat"] == nil { f["hotelCat"] = "4" }
        if f["pay"] == nil { f["pay"] = "100" }
    }

    func save() {
        let tr = tourists.filter { !$0[0].trimmingCharacters(in: .whitespaces).isEmpty }
        guard let first = tr.first else { store.say("Укажите Ф.И.О. заказчика"); return }
        var body = f
        body["dFrom"] = hasDates ? Fmt.ymd.string(from: dFrom) : ""
        body["dTo"] = hasDates ? Fmt.ymd.string(from: dTo) : ""
        body["route"] = [countryName(f["country"] ?? ""), f["resort"] ?? ""].filter { !$0.isEmpty }.joined(separator: ", ")
        body["cname"] = first[0].trimmingCharacters(in: .whitespaces)
        body["cpass"] = first[1].trimmingCharacters(in: .whitespaces)
        if !uzs.isEmpty { body["uzs"] = uzs }
        if let l = f["lang"] { UserDefaults.standard.set(l, forKey: "vt-ct-lang") }
        if let r = f["rate"], !r.isEmpty { UserDefaults.standard.set(r, forKey: "vt-ct-rate") }
        var fj: [String: J] = [:]
        for (k, v) in body { fj[k] = .s(v) }
        let rows: [J] = tr.map { r in .a([.s(r[0]), .s(r[2]), .s(r[1]), .s("")]) } // сервер: имя, дата рождения, паспорт
        var cid = clientId ?? ""
        if let id = editId, let ex = store.contracts.first(where: { $0["id"].str == id }) { cid = ex["clientId"].str }
        let payload: J = ["clientId": .s(cid), "f": .o(fj), "tourists": .a(rows)]
        busy = true
        Task {
            do {
                if let id = editId { try await API.shared.call("PUT", "/api/contracts/" + id, body: payload) }
                else { try await API.shared.call("POST", "/api/contracts", body: payload) }
                store.haptic(); store.say(editId == nil ? "📄 Договор создан" : "Сохранено")
                await store.loadContracts(); await store.loadClients()
                dismiss()
            } catch { store.haptic(false); store.say(error.localizedDescription) }
            busy = false
        }
    }
}
