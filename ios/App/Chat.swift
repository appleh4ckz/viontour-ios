import SwiftUI

struct ChatView: View {
    @EnvironmentObject var store: Store
    @State private var msgs: [J] = []
    @State private var users: [J] = []
    @State private var text = ""
    @State private var reply: J?
    @State private var since: Int64 = 0
    @State private var sending = false
    @State private var loadedOnce = false
    @FocusState private var focused: Bool

    var myId: String { store.me["id"].str }

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 6) {
                        if msgs.count >= 50 {
                            Button("Показать раньше") { Task { await older() } }.font(.caption).padding(.top, 8)
                        }
                        ForEach(Array(msgs.enumerated()), id: \.element) { i, m in
                            let showDay = i == 0 || dayOf(msgs[i - 1]) != dayOf(m)
                            if showDay { Text(dayOf(m)).font(.caption.weight(.semibold)).foregroundColor(.secondary).padding(.vertical, 6) }
                            Bubble(m: m, mine: m["uid"].str == myId, showName: i == 0 || msgs[i - 1]["uid"].str != m["uid"].str || showDay, replyTo: msgs.first { $0["id"].str == m["reply"].str })
                                .id(m["id"].str)
                                .contextMenu {
                                    if !m["deleted"].bool {
                                        Button { reply = m; focused = true } label: { Label("Ответить", systemImage: "arrowshape.turn.up.left") }
                                        Button { UIPasteboard.general.string = m["text"].str } label: { Label("Скопировать", systemImage: "doc.on.doc") }
                                        if m["uid"].str == myId || store.isAdmin {
                                            Button(role: .destructive) { Task { await del(m) } } label: { Label("Удалить", systemImage: "trash") }
                                        }
                                    }
                                }
                        }
                        Color.clear.frame(height: 4).id("bottom")
                    }
                    .padding(.horizontal, 12)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: msgs.count) { _ in withAnimation { proxy.scrollTo("bottom", anchor: .bottom) } }
                .onAppear { proxy.scrollTo("bottom", anchor: .bottom) }
            }
            VStack(spacing: 6) {
                if let r = reply {
                    HStack {
                        Rectangle().fill(Color.vtBlue).frame(width: 3)
                        VStack(alignment: .leading) { Text(r["name"].str).font(.caption.bold()).foregroundColor(.vtBlue); Text(r["text"].str).font(.caption).lineLimit(1) }
                        Spacer()
                        Button { reply = nil } label: { Image(systemName: "xmark.circle.fill").foregroundColor(.secondary) }
                    }
                    .frame(height: 34)
                }
                HStack(alignment: .bottom, spacing: 8) {
                    TextField("Сообщение", text: $text, axis: .vertical).lineLimit(1...5).focused($focused)
                        .padding(.horizontal, 12).padding(.vertical, 9).background(Color(.tertiarySystemFill)).clipShape(RoundedRectangle(cornerRadius: 20))
                    Button { Task { await send() } } label: {
                        Image(systemName: "arrow.up.circle.fill").font(.system(size: 34)).foregroundColor(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? .secondary : .vtBlue)
                    }
                    .disabled(sending || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 8).background(.bar)
        }
        .navigationTitle("Чат команды").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    ForEach(users, id: \.self) { u in
                        Label(u["name"].str + (u["online"].bool ? " · в сети" : ""), systemImage: u["online"].bool ? "circle.fill" : "circle")
                    }
                } label: { Image(systemName: "person.3") }
            }
        }
        .task {
            await load()
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                if Task.isCancelled { break }
                await load()
            }
        }
    }

    func dayOf(_ m: J) -> String {
        let d = Fmt.ms(m["at"].int)
        if Fmt.cal.isDateInToday(d) { return "Сегодня" }
        if Fmt.cal.isDateInYesterday(d) { return "Вчера" }
        return Fmt.short.string(from: d)
    }

    func load() async {
        let last = msgs.last?["at"].int ?? 0
        guard let d = try? await API.shared.get("/api/chat" + (last > 0 ? "?after=\(last)&since=\(since)" : "")) else { return }
        users = d["users"].arr
        since = d["now"].int
        var cur = last > 0 ? msgs : []
        for m in d["msgs"].arr {
            if let i = cur.firstIndex(where: { $0["id"].str == m["id"].str }) { cur[i] = m } else { cur.append(m) }
        }
        let gone = Set(d["deleted"].arr.map { $0.str })
        if !gone.isEmpty {
            for i in cur.indices where gone.contains(cur[i]["id"].str) { cur[i]["deleted"] = .b(true); cur[i]["text"] = "" }
        }
        if cur != msgs { msgs = cur }
        if let at = msgs.last?["at"].int, at > 0, d["unread"].num > 0 || !loadedOnce {
            if let r = try? await API.shared.call("POST", "/api/chat/read", body: ["at": .i(at)]) { store.chatUnread = Int(r["unread"].num) }
        }
        loadedOnce = true
    }
    func older() async {
        guard let first = msgs.first?["at"].int, let d = try? await API.shared.get("/api/chat?before=\(first)") else { return }
        let old = d["msgs"].arr.filter { m in !msgs.contains { $0["id"].str == m["id"].str } }
        msgs = old + msgs
    }
    func send() async {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        sending = true
        defer { sending = false }
        do {
            let m = try await API.shared.call("POST", "/api/chat", body: ["text": .s(t), "reply": .s(reply?["id"].str ?? "")])
            text = ""; reply = nil
            if !msgs.contains(where: { $0["id"].str == m["id"].str }) { msgs.append(m) }
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        } catch { store.say(error.localizedDescription) }
    }
    func del(_ m: J) async {
        do {
            try await API.shared.call("DELETE", "/api/chat/" + m["id"].str)
            if let i = msgs.firstIndex(of: m) { msgs[i]["deleted"] = .b(true); msgs[i]["text"] = "" }
        } catch { store.say(error.localizedDescription) }
    }
}

struct Bubble: View {
    let m: J
    let mine: Bool
    let showName: Bool
    let replyTo: J?
    var body: some View {
        HStack(alignment: .bottom, spacing: 6) {
            if mine { Spacer(minLength: 50) }
            if !mine { if showName { Avatar(name: m["name"].str, size: 28) } else { Color.clear.frame(width: 28, height: 1) } }
            VStack(alignment: .leading, spacing: 3) {
                if showName && !mine { Text(m["name"].str).font(.caption.bold()).foregroundColor(nameColor(m["name"].str)) }
                if let r = replyTo {
                    HStack(spacing: 6) {
                        Rectangle().fill(mine ? Color.white.opacity(0.7) : Color.vtBlue).frame(width: 2)
                        VStack(alignment: .leading, spacing: 0) { Text(r["name"].str).font(.caption2.bold()); Text(r["text"].str).font(.caption2).lineLimit(1) }.opacity(0.85)
                    }
                }
                if m["deleted"].bool {
                    Text("Сообщение удалено").italic().opacity(0.6)
                } else {
                    if m["file"].exists { Label(m["file"]["name"].str.isEmpty ? "Файл" : m["file"]["name"].str, systemImage: "paperclip").font(.subheadline) }
                    if m["loc"].exists { Label("Геопозиция", systemImage: "mappin.and.ellipse").font(.subheadline) }
                    if m["text"].exists { Text(m["text"].str).textSelection(.enabled) }
                }
                Text(Fmt.hm.string(from: Fmt.ms(m["at"].int))).font(.caption2).opacity(0.6).frame(maxWidth: .infinity, alignment: .trailing)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(mine ? Color.vtBlue : Color(.secondarySystemBackground))
            .foregroundColor(mine ? .white : .primary)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .fixedSize(horizontal: false, vertical: true)
            if !mine { Spacer(minLength: 50) }
        }
    }
}
