import SwiftUI

struct ClientsView: View {
    @EnvironmentObject var store: Store
    let kind: String
    @Binding var filter: String
    @State private var q = ""
    @State private var showNew = false
    @State private var limit = 80

    var isVisa: Bool { kind == "visa" }
    var filters: [(String, String)] {
        var f: [(String, String)] = isVisa && store.biz != "visa"
            ? [("all", "Все"), ("new", "Интересуются"), ("bought", "Согласованы"), ("lost", "Отказались")]
            : [("all", "Все"), ("leads", "Заявки"), ("remind", "Перезвонить"), ("new", "Интересуются"), ("bought", isVisa ? "Согласованы" : "Купили"), ("lost", "Отказались")]
        if !store.isAdmin && !isVisa { f.append(("mine", "Мои")) }
        if filter == "new7" { f.insert(("new7", "За 7 дней"), at: 0) }
        return f
    }
    func test(_ k: String, _ c: Client) -> Bool {
        switch k {
        case "leads": return c.isLead
        case "remind": return c.isDue
        case "new7": return c.status == "new" && c.created >= Int64((Date().timeIntervalSince1970 - 7 * 86400) * 1000)
        case "new": return c.status == "new" && !c.isLead
        case "bought": return c.status == "bought"
        case "lost": return c.status == "lost"
        case "mine": return c.isMine(store.meName)
        default: return true
        }
    }

    var body: some View {
        let pool = store.clients.filter { $0.isVisa == isVisa }
        let terms = q.lowercased().split(separator: " ").map(String.init)
        var rows = pool.filter { test(filter, $0) }.filter { c in
            if terms.isEmpty { return true }
            let tx = [c.name, c.phone, "@" + c.tg, c.j["wish"].str, c.j["tags"].str, c.j["tour"].str, c.j["notes"].str].joined(separator: " ").lowercased()
            let dg = phoneDigits(c.phone)
            return terms.allSatisfy { t in tx.contains(t) || (t.count >= 3 && t.allSatisfy { $0.isNumber } && dg.contains(t)) }
        }
        if filter == "remind" { rows.sort { $0.remind < $1.remind } } else { rows.sort { $0.updated > $1.updated } }

        return List {
            Section {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(filters, id: \.0) { f in
                            let n = pool.filter { test(f.0, $0) }.count
                            Button { filter = f.0; limit = 80; UISelectionFeedbackGenerator().selectionChanged() } label: {
                                HStack(spacing: 4) { Text(f.1); Text("\(n)").opacity(0.7) }
                                    .font(.subheadline.weight(.semibold)).padding(.horizontal, 12).padding(.vertical, 7)
                                    .background(filter == f.0 ? Color.vtBlue : Color(.tertiarySystemFill))
                                    .foregroundColor(filter == f.0 ? .white : .primary).clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                .listRowBackground(Color.clear)
            }
            Section {
                if rows.isEmpty {
                    EmptyState(icon: "🔍", title: pool.isEmpty ? (isVisa ? "Виз пока нет" : "Клиентов пока нет") : "Ничего не найдено", text: pool.isEmpty ? "Нажмите «+», чтобы добавить" : "Попробуйте другой запрос")
                }
                ForEach(rows.prefix(limit)) { c in
                    NavigationLink(value: c.id) { ClientRow(c: c) }
                        .swipeActions(edge: .leading) {
                            if !c.phone.isEmpty && !c.masked {
                                Button { store.call(c.phone); Task { try? await store.patch(c) { $0["called"] = .s(Fmt.today()) } } } label: { Label("Позвонить", systemImage: "phone.fill") }.tint(.vtGreen)
                            }
                        }
                        .swipeActions(edge: .trailing) {
                            if c.status == "new" {
                                Button { later(c, 3) } label: { Label("+3 дня", systemImage: "bell") }.tint(.vtOrange)
                                Button { later(c, 14) } label: { Label("Готово", systemImage: "checkmark") }.tint(.vtBlue)
                            }
                        }
                }
                if rows.count > limit {
                    Button("Показать ещё (\(rows.count - limit))") { limit += 80 }
                }
            }
        }
        .listStyle(.insetGrouped)
        .searchable(text: $q, prompt: "Имя, телефон, @telegram, #хештег")
        .navigationTitle(isVisa ? "Визы" : "Клиенты")
        .toolbar { ToolbarItem(placement: .primaryAction) { Button { showNew = true } label: { Image(systemName: "plus.circle.fill").font(.title3) } } }
        .navigationDestination(for: String.self) { id in ClientDetailView(id: id) }
        .refreshable { await store.loadClients() }
        .sheet(isPresented: $showNew) { NavigationStack { ClientFormView(kind: kind) } }
    }

    func later(_ c: Client, _ d: Int) {
        Task {
            do {
                try await store.patch(c) { $0["called"] = .s(Fmt.today()); $0["remind"] = .s(Fmt.addDays(d)) }
                store.haptic(); store.say(d == 3 ? "Напомню через 3 дня" : "Следующее напоминание через 2 недели")
            } catch { store.say(error.localizedDescription) }
        }
    }
}

// MARK: - Карточка клиента

struct ClientDetailView: View {
    @EnvironmentObject var store: Store
    let id: String
    @State private var edit = false
    @State private var buyEdit = false
    @State private var statusSheet = false
    @State private var log: [J] = []
    @State private var preview: URL?

    var body: some View {
        if let c = store.client(id) {
            if c.isVisa { VisaDetailView(c: c) } else { content(c) }
        } else {
            EmptyState(icon: "🤷", title: "Карточка не найдена")
        }
    }

    func content(_ c: Client) -> some View {
        let j = c.j
        return ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                VStack(spacing: 10) {
                    Avatar(name: c.name, icon: c.sourceIcon, size: 72)
                    Text(c.name).font(.title2.bold()).multilineTextAlignment(.center)
                    Text(c.masked ? "🔒 контакты у агента, который ведёт клиента" : (c.phone.isEmpty ? "нет телефона" : c.phone) + (c.tg.isEmpty ? "" : " · @" + c.tg))
                        .font(.subheadline).foregroundColor(.secondary)
                    let st = c.statusLabel
                    Pill(text: st.0, color: st.1)
                    HStack(spacing: 10) {
                        ActionBtn(icon: "phone.fill", label: "Позвонить", color: .vtGreen, disabled: c.masked || c.phone.isEmpty) {
                            store.call(c.phone); Task { try? await store.patch(c) { $0["called"] = .s(Fmt.today()) } }
                        }
                        ActionBtn(icon: "paperplane.fill", label: "Telegram", color: Color(hex: 0x229ED9), disabled: c.tg.isEmpty) { store.openTelegram(c.tg) }
                        ActionBtn(icon: "bell.fill", label: "Статус", color: .vtOrange) { statusSheet = true }
                        ActionBtn(icon: "pencil", label: "Изменить", color: .vtBlue) { edit = true }
                    }
                }
                .frame(maxWidth: .infinity).cardStyle()

                if c.status == "bought" {
                    NavigationLink {
                        if j["contractId"].exists && j["contractSt"].str != "cancelled" { ContractDetailView(id: j["contractId"].str) }
                        else { ContractFormView(clientId: c.id) }
                    } label: {
                        HStack {
                            Text("📄").font(.title2)
                            VStack(alignment: .leading) {
                                Text(j["contractNo"].exists ? "Договор № " + j["contractNo"].str : "Создать договор").bold()
                                Text(j["contractNo"].exists ? (CT_LBL[j["contractSt"].str] ?? "") : "Данные клиента подставятся сами").font(.caption).foregroundColor(.secondary)
                            }
                            Spacer(); Image(systemName: "chevron.right").foregroundColor(.secondary)
                        }
                        .cardStyle()
                    }
                    .buttonStyle(.plain)
                }
                if c.isLead {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("📥 Новая заявка" + (c.source.isEmpty ? "" : " из " + c.source)).bold()
                        Button("Взять себе") {
                            Task {
                                do { try await store.patch(c) { $0["leadNew"] = .b(false); $0["owner"] = .s(store.meName); $0["take"] = .b(true) }; store.haptic(); store.say("Заявка ваша — позвоните клиенту") }
                                catch { store.haptic(false); store.say(error.localizedDescription); await store.loadClients() }
                            }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .cardStyle()
                }
                if c.isBday {
                    Button { congratulate(c) } label: {
                        HStack { Text("🎂").font(.title); VStack(alignment: .leading) { Text("Сегодня день рождения!").bold(); Text("Отправьте поздравление").font(.caption) }; Spacer(); Text("Поздравить →").bold() }
                            .foregroundColor(.white).padding(14).background(LinearGradient(colors: [Color(hex: 0xF2709C), Color(hex: 0xFF9472)], startPoint: .leading, endPoint: .trailing)).clipShape(RoundedRectangle(cornerRadius: 18))
                    }
                }
                if j["wish"].exists { SectionTitle(text: "Что хотел"); Text(j["wish"].str).cardStyle() }
                if c.status == "bought" {
                    SectionTitle(text: "Продажа")
                    VStack(spacing: 8) {
                        KV(k: "Тур", v: j["tour"].str)
                        KV(k: "Вылет", v: Fmt.d(j["from"].str))
                        KV(k: "Возвращение", v: Fmt.d(j["to"].str))
                        KV(k: "Цена", v: j["price"].exists ? Fmt.money(j["price"].num, c.cur) : "")
                        KV(k: "По прайсу", v: j["basePrice"].exists ? Fmt.money(j["basePrice"].num, c.cur) : "")
                        KV(k: "Комиссия", v: j["commission"].exists ? Fmt.money(j["commission"].num, c.cur) : "", color: .vtGreen)
                        KV(k: "Агент", v: j["agent"].str)
                        KV(k: "Дата продажи", v: Fmt.d(j["buyDate"].str))
                        KV(k: "🎂 День рождения", v: Fmt.d(j["birth"].str))
                    }
                    .cardStyle()
                }
                SectionTitle(text: "Сведения")
                VStack(spacing: 8) {
                    KV(k: "Откуда", v: c.source)
                    KV(k: "Последний раз спрашивал", v: Fmt.d(j["called"].str))
                    if c.status == "new" { KV(k: "Напомнить", v: c.remind.isEmpty ? "—" : Fmt.sh(c.remind)) }
                    KV(k: "Ведёт", v: j["owner"].exists ? j["owner"].str : j["createdBy"].str)
                    KV(k: "Хештеги", v: c.tags.joined(separator: " "))
                    KV(k: "Добавлен", v: c.created > 0 ? Fmt.dmy.string(from: Fmt.ms(c.created)) : "")
                }
                .cardStyle()
                if j["notes"].exists { SectionTitle(text: "Заметки"); Text(j["notes"].str).cardStyle() }
                DocsSection(c: c)
                SectionTitle(text: "История")
                VStack(alignment: .leading, spacing: 10) {
                    if log.isEmpty { Text("Пока пусто").foregroundColor(.secondary) }
                    ForEach(Array(log.enumerated()), id: \.offset) { _, e in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(e["d"].str).font(.subheadline).foregroundColor(e["a"].str == "price" ? .vtGreen : .primary)
                            Text(e["u"].str + " · " + Fmt.dhm.string(from: Fmt.ms(e["t"].int))).font(.caption).foregroundColor(.secondary)
                        }
                    }
                }
                .cardStyle()
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Клиент").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .primaryAction) { Button { edit = true } label: { Image(systemName: "square.and.pencil") } } }
        .sheet(isPresented: $edit) { NavigationStack { ClientFormView(kind: "tour", editId: c.id) } }
        .sheet(isPresented: $buyEdit) { NavigationStack { ClientFormView(kind: "tour", editId: c.id, forceStatus: "bought") } }
        .confirmationDialog("Статус — " + c.name, isPresented: $statusSheet, titleVisibility: .visible) {
            Button("🟠 Интересуется") { setStatus(c, "new") }
            Button("✅ Купил тур") { buyEdit = true }
            Button("⚪ Отказался") { setStatus(c, "lost") }
        }
        .task(id: c.updated) {
            if let d = try? await API.shared.get("/api/log?id=" + c.id + "&limit=40") { log = d["items"].arr }
        }
    }

    func setStatus(_ c: Client, _ s: String) {
        Task {
            do {
                try await store.patch(c) { $0["status"] = .s(s); if s == "new" && !$0["remind"].exists { $0["remind"] = .s(Fmt.addDays(3)) } }
                store.haptic(); store.say("Сохранено")
            } catch { store.say(error.localizedDescription) }
        }
    }
    func congratulate(_ c: Client) {
        let first = c.name.split(separator: " ").first.map(String.init) ?? ""
        let text = "🎉 \(first), поздравляем вас с днём рождения! Желаем здоровья, счастья и самых ярких путешествий ✈️🌴\nВаше турагентство"
        let digits = phoneDigits(c.phone)
        if !c.tg.isEmpty, let u = URL(string: "https://t.me/" + c.tg) { UIPasteboard.general.string = text; store.say("Текст скопирован — вставьте в Telegram"); UIApplication.shared.open(u) }
        else if !digits.isEmpty, let u = URL(string: "https://wa.me/" + digits + "?text=" + (text.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "")) { UIApplication.shared.open(u) }
        else { UIPasteboard.general.string = text; store.say("Текст поздравления скопирован") }
        Task { try? await store.patch(c) { $0["bdayDone"] = .s(String(Fmt.today().prefix(4))) } }
    }
}

struct ActionBtn: View {
    let icon: String; let label: String; let color: Color; var disabled = false; let action: () -> Void
    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: icon).font(.headline).foregroundColor(.white).frame(width: 44, height: 44).background(color).clipShape(Circle())
                Text(label).font(.caption2.weight(.semibold)).foregroundColor(.primary)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain).opacity(disabled ? 0.35 : 1).disabled(disabled)
    }
}
