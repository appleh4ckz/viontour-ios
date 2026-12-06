import SwiftUI

struct VisaDetailView: View {
    @EnvironmentObject var store: Store
    let c: Client
    @State private var tab = "req"
    @State private var edit = false
    @State private var details = false
    @State private var step: String?
    @State private var notes = ""
    @State private var log: [J] = []
    @State private var newDoc = ""
    @State private var askDoc = false
    @State private var statusSheet = false

    var steps: J { var s = c.j["vSteps"]; if s.isNull { s = .o([:]) }; if !s["created"].exists { s["created"] = ["at": .i(c.created), "by": .s(c.j["createdBy"].str)] }; return s }

    var body: some View {
        let s = steps
        let done = VSTEPS.filter { s[$0.0].exists }.count
        let curI = VSTEPS.firstIndex { !s[$0.0].exists }
        let res: (String, Color) = c.j["vResult"].str == "approved" ? ("✓ Одобрено", .vtGreen) : c.j["vResult"].str == "refused" ? ("✕ Отказ", .vtRed) : ("⟳ В процессе", .vtBlue)
        return ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    Avatar(name: c.name, icon: c.sourceIcon, size: 58)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(c.name).font(.title3.bold()).foregroundColor(.white)
                        if !c.phone.isEmpty { Label(c.phone, systemImage: "phone.fill").font(.caption).foregroundColor(.white.opacity(0.85)) }
                        if !c.tg.isEmpty { Label("@" + c.tg, systemImage: "paperplane.fill").font(.caption).foregroundColor(.white.opacity(0.85)) }
                    }
                    Spacer()
                }
                .padding(16).background(LinearGradient(colors: [Color(hex: 0x4B2C91), Color(hex: 0x8A4FB5)], startPoint: .topLeading, endPoint: .bottomTrailing)).clipShape(RoundedRectangle(cornerRadius: 22))

                Picker("", selection: $tab) { Text("Заявка").tag("req"); Text("Документы").tag("docs"); Text("Заметки").tag("notes"); Text("История").tag("hist") }.pickerStyle(.segmented)

                if tab == "req" {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            VStack(alignment: .leading) {
                                Text((c.j["tour"].exists ? c.j["tour"].str : "Виза") + " — " + (c.j["vType"].exists ? c.j["vType"].str : "Туристическая").lowercased() + " виза").bold()
                                if c.j["vstage"].exists { Text(vstLabel(c.j["vstage"].str)).font(.caption).foregroundColor(.secondary) }
                            }
                            Spacer()
                            Pill(text: res.0, color: res.1)
                        }
                        HStack {
                            mini("Крайний срок", Fmt.d(c.j["vDeadline"].str))
                            mini("Поездка", Fmt.d(c.j["vFrom"].str))
                            mini("Туристов", c.j["pax"].exists ? c.j["pax"].str : "1")
                        }
                    }
                    .cardStyle()

                    VStack(alignment: .leading, spacing: 10) {
                        HStack { Text("Этапы заявки").font(.headline); Spacer(); Text("Выполнено \(done) из \(VSTEPS.count)").font(.caption).foregroundColor(.secondary) }
                        ProgressView(value: Double(done), total: Double(VSTEPS.count)).tint(.vtViolet)
                        ForEach(Array(VSTEPS.enumerated()), id: \.offset) { i, st in
                            let d = s[st.0], cur = i == curI
                            Button { step = st.0 } label: {
                                HStack(alignment: .top, spacing: 10) {
                                    Image(systemName: d.exists ? "checkmark.circle.fill" : cur ? "circle.inset.filled" : "circle").foregroundColor(d.exists ? .vtGreen : cur ? .vtBlue : .secondary).font(.title3)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(st.1).font(.subheadline.weight(.semibold)).foregroundColor(.primary)
                                        Text(d.exists ? Fmt.dhm.string(from: Fmt.ms(d["at"].int)) + (d["by"].exists ? " · " + d["by"].str : "") : c.j["vPlan"][st.0].exists ? "Ожидается: " + Fmt.d(c.j["vPlan"][st.0].str) : "Нажмите, чтобы отметить").font(.caption).foregroundColor(.secondary)
                                    }
                                    Spacer()
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .cardStyle()

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Документы для визы").font(.headline)
                        ForEach(VDOCS, id: \.0) { d in
                            let on = c.j["vDocs"][d.0].bool
                            Button { toggleDoc(d.0) } label: {
                                HStack { Image(systemName: on ? "checkmark.square.fill" : "square").foregroundColor(on ? .vtGreen : .secondary); Text(d.2 + " " + d.1).foregroundColor(.primary); Spacer() }
                            }
                            .buttonStyle(.plain)
                        }
                        ForEach(Array(c.j["vDocsX"].arr.enumerated()), id: \.offset) { i, x in
                            HStack {
                                Button { toggleX(i) } label: { HStack { Image(systemName: x["on"].bool ? "checkmark.square.fill" : "square").foregroundColor(x["on"].bool ? .vtGreen : .secondary); Text("📎 " + x["name"].str).foregroundColor(.primary) } }.buttonStyle(.plain)
                                Spacer()
                                Button { removeX(i) } label: { Image(systemName: "xmark.circle").foregroundColor(.secondary) }.buttonStyle(.plain)
                            }
                        }
                        Button("＋ Другой документ") { newDoc = ""; askDoc = true }
                    }
                    .cardStyle()
                }
                if tab == "docs" { DocsSection(c: c) }
                if tab == "notes" {
                    VStack(alignment: .leading) {
                        TextEditor(text: $notes).frame(minHeight: 160)
                        Button("Сохранить") { Task { do { try await store.patch(c) { $0["notes"] = .s(notes) }; store.haptic(); store.say("Заметки сохранены") } catch { store.say(error.localizedDescription) } } }.buttonStyle(.borderedProminent)
                    }
                    .cardStyle()
                    .onAppear { notes = c.j["notes"].str }
                }
                if tab == "hist" {
                    VStack(alignment: .leading, spacing: 10) {
                        if log.isEmpty { Text("Пока пусто").foregroundColor(.secondary) }
                        ForEach(Array(log.enumerated()), id: \.offset) { _, e in
                            VStack(alignment: .leading, spacing: 2) { Text(e["d"].str).font(.subheadline); Text(e["u"].str + " · " + Fmt.dhm.string(from: Fmt.ms(e["t"].int))).font(.caption).foregroundColor(.secondary) }
                        }
                    }
                    .cardStyle()
                    .task { if let d = try? await API.shared.get("/api/log?id=" + c.id + "&limit=60") { log = d["items"].arr } }
                }
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground))
        .safeAreaInset(edge: .bottom) {
            HStack(spacing: 10) {
                if let i = curI, i >= 1 {
                    Button { step = VSTEPS[i].0 } label: { Label(VSTEPS[i].1, systemImage: "airplane").lineLimit(1).frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent)
                } else {
                    Button { details = true } label: { Label("Детали", systemImage: "pencil").frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent)
                }
                Button { store.openTelegram(c.tg) } label: { Image(systemName: "paperplane.fill") }.buttonStyle(.bordered)
                Button { store.call(c.phone) } label: { Image(systemName: "phone.fill") }.buttonStyle(.bordered).tint(.vtGreen)
                Button { statusSheet = true } label: { Image(systemName: "ellipsis") }.buttonStyle(.bordered)
            }
            .padding(.horizontal, 16).padding(.vertical, 10).background(.bar)
        }
        .navigationTitle("Виза").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button { details = true } label: { Label("Детали визы", systemImage: "slider.horizontal.3") }
                    Button { edit = true } label: { Label("Изменить карточку", systemImage: "square.and.pencil") }
                } label: { Image(systemName: "square.and.pencil") }
            }
        }
        .sheet(isPresented: $edit) { NavigationStack { ClientFormView(kind: "visa", editId: c.id) } }
        .sheet(isPresented: $details) { NavigationStack { VisaDetailsForm(c: c) } }
        .sheet(item: Binding(get: { step.map { StepID(id: $0) } }, set: { step = $0?.id })) { s in StepSheet(c: c, key: s.id).presentationDetents([.medium]) }
        .alert("Другой документ", isPresented: $askDoc) {
            TextField("Название документа", text: $newDoc)
            Button("Добавить") { addX() }
            Button("Отмена", role: .cancel) {}
        }
        .confirmationDialog("Статус", isPresented: $statusSheet) {
            Button("🟠 Интересуется") { Task { try? await store.patch(c) { $0["status"] = "new" } } }
            Button("✅ Согласован") { Task { try? await store.patch(c) { $0["status"] = "bought" } } }
            Button("⚪ Отказался") { Task { try? await store.patch(c) { $0["status"] = "lost" } } }
        }
    }

    func mini(_ t: String, _ v: String) -> some View {
        VStack(spacing: 2) { Text(v.isEmpty ? "—" : v).font(.subheadline.bold()); Text(t).font(.caption2).foregroundColor(.secondary) }.frame(maxWidth: .infinity)
    }
    func toggleDoc(_ k: String) {
        UISelectionFeedbackGenerator().selectionChanged()
        Task { do { try await store.patch(c) { var d = $0["vDocs"]; if d.isNull { d = .o([:]) }; if d[k].bool { var m = d.obj; m[k] = nil; d = .o(m) } else { d[k] = .b(true) }; $0["vDocs"] = d } } catch { store.say(error.localizedDescription) } }
    }
    func toggleX(_ i: Int) {
        Task { do { try await store.patch(c) { var l = $0["vDocsX"].arr; if i < l.count { l[i]["on"] = .b(!l[i]["on"].bool) }; $0["vDocsX"] = .a(l) } } catch { store.say(error.localizedDescription) } }
    }
    func removeX(_ i: Int) {
        Task { do { try await store.patch(c) { var l = $0["vDocsX"].arr; if i < l.count { l.remove(at: i) }; $0["vDocsX"] = .a(l) } } catch { store.say(error.localizedDescription) } }
    }
    func addX() {
        let n = newDoc.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty else { return }
        Task { do { try await store.patch(c) { $0["vDocsX"] = .a($0["vDocsX"].arr + [["name": .s(n), "on": .b(false)]]) }; store.haptic() } catch { store.say(error.localizedDescription) } }
    }
}

struct StepID: Identifiable { let id: String }

/// Отметить этап визы / запланировать дату
struct StepSheet: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    let c: Client
    let key: String
    @State private var plan = Date()

    var body: some View {
        let cur = store.client(c.id) ?? c
        let title = VSTEPS.first { $0.0 == key }?.1 ?? ""
        let d = cur.j["vSteps"][key]
        NavigationStack {
            Form {
                Section {
                    Text(d.exists ? "Отмечено " + Fmt.dhm.string(from: Fmt.ms(d["at"].int)) + (d["by"].exists ? " · " + d["by"].str : "") : cur.j["vPlan"][key].exists ? "Запланировано на " + Fmt.d(cur.j["vPlan"][key].str) : "Этап ещё не выполнен").foregroundColor(.secondary)
                    if d.exists {
                        Button("↩︎ Отменить отметку") { apply { s, p in var m = s.obj; m[key] = nil; s = .o(m); if key == "result" { p["vResult"] = "" } } }
                    } else if key == "result" {
                        Button("✅ Виза одобрена") { apply { s, p in s[key] = stamp(); p["vResult"] = "approved"; p["status"] = "bought" } }
                        Button("✕ Отказ", role: .destructive) { apply { s, p in s[key] = stamp(); p["vResult"] = "refused" } }
                    } else {
                        Button("✓ Отметить выполненным") { apply { s, _ in s[key] = stamp() } }
                    }
                }
                if !d.exists {
                    Section("Запланировать") {
                        DatePicker("Дата", selection: $plan, displayedComponents: .date)
                        Button("📅 Сохранить дату") {
                            let v = Fmt.ymd.string(from: plan)
                            Task { do { try await store.patch(cur) { var p = $0["vPlan"]; if p.isNull { p = .o([:]) }; p[key] = .s(v); $0["vPlan"] = p }; store.haptic(); store.say("Дата сохранена"); dismiss() } catch { store.say(error.localizedDescription) } }
                        }
                    }
                }
            }
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } } }
        }
    }
    func stamp() -> J { ["at": .i(Int64(Date().timeIntervalSince1970 * 1000)), "by": .s(store.meName)] }
    func apply(_ f: @escaping (inout J, inout J) -> Void) {
        let cur = store.client(c.id) ?? c
        Task {
            do {
                try await store.patch(cur) { p in
                    var s = p["vSteps"]; if s.isNull { s = .o([:]) }
                    f(&s, &p)
                    p["vSteps"] = s
                    p["vstage"] = .s(vStageOf(p))
                }
                store.haptic(); store.say("Сохранено"); dismiss()
            } catch { store.say(error.localizedDescription) }
        }
    }
}

struct VisaDetailsForm: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    let c: Client
    @State private var vType = "Туристическая"
    @State private var hasDl = false
    @State private var dl = Date()
    @State private var hasFrom = false
    @State private var from = Date()
    @State private var hasTo = false
    @State private var to = Date()
    @State private var pax = 1
    var body: some View {
        Form {
            Picker("Тип визы", selection: $vType) { ForEach(VTYPES, id: \.self) { Text($0) } }
            Toggle("Крайний срок", isOn: $hasDl); if hasDl { DatePicker("Срок", selection: $dl, displayedComponents: .date) }
            Toggle("Поездка с", isOn: $hasFrom); if hasFrom { DatePicker("С", selection: $from, displayedComponents: .date) }
            Toggle("Поездка по", isOn: $hasTo); if hasTo { DatePicker("По", selection: $to, displayedComponents: .date) }
            Stepper("Туристов: \(pax)", value: $pax, in: 1...50)
        }
        .navigationTitle("Детали визы").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) { Button("Сохранить") { save() }.bold() }
        }
        .onAppear {
            let j = c.j
            if j["vType"].exists { vType = j["vType"].str }
            if let d = Fmt.date(j["vDeadline"].str) { dl = d; hasDl = true }
            if let d = Fmt.date(j["vFrom"].str) { from = d; hasFrom = true }
            if let d = Fmt.date(j["vTo"].str) { to = d; hasTo = true }
            pax = max(1, Int(j["pax"].num))
        }
    }
    func save() {
        Task {
            do {
                try await store.patch(c) {
                    $0["vType"] = .s(vType)
                    $0["vDeadline"] = .s(hasDl ? Fmt.ymd.string(from: dl) : "")
                    $0["vFrom"] = .s(hasFrom ? Fmt.ymd.string(from: from) : "")
                    $0["vTo"] = .s(hasTo ? Fmt.ymd.string(from: to) : "")
                    $0["pax"] = .s(String(pax))
                }
                store.haptic(); store.say("Сохранено"); dismiss()
            } catch { store.say(error.localizedDescription) }
        }
    }
}
