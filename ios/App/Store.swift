import SwiftUI
import UIKit

@MainActor
final class Store: ObservableObject {
    static let demoHost = "demo.app.viontour.uz"

    @Published var host: String = UserDefaults.standard.string(forKey: "vt-host") ?? ""
    @Published var token: String = ""
    @Published var me: J = .null
    @Published var clients: [Client] = []
    @Published var groups: [J] = []
    @Published var contracts: [J] = []
    @Published var agency: J = .null
    @Published var staff: [String] = []
    @Published var users: [J] = []
    @Published var biz: String = "tour"
    @Published var kpi: Int = 4
    @Published var chatUnread: Int = 0
    @Published var loaded = false
    @Published var loadError: String?
    @Published var toast: String?
    @Published var demo: J = .null   // {next, reg} когда открыт демо-режим

    private var rev: Int64 = 0
    private var pollTask: Task<Void, Never>?

    var isDemo: Bool { host.hasPrefix("demo.") }
    var meName: String { me["name"].str }
    var isAdmin: Bool { me["role"].str == "admin" }
    var loggedIn: Bool { !token.isEmpty && !me.isNull }

    init() {
        // Фото паспортов и документов не сохраняем на диске телефона — только в памяти
        URLCache.shared = URLCache(memoryCapacity: 30 * 1024 * 1024, diskCapacity: 0)
        API.shared.host = host
        if !host.isEmpty, let t = Keychain.get(host) { token = t; API.shared.token = t }
        API.shared.onUnauthorized = { [weak self] in self?.sessionExpired() }
    }

    func say(_ s: String) {
        toast = s
        let cur = s
        Task { try? await Task.sleep(nanoseconds: 2_600_000_000); if self.toast == cur { self.toast = nil } }
    }
    func haptic(_ ok: Bool = true) {
        UINotificationFeedbackGenerator().notificationOccurred(ok ? .success : .error)
    }

    // MARK: Адрес CRM и вход

    func setHost(_ h: String) {
        stopPolling()
        host = h
        UserDefaults.standard.set(h, forKey: "vt-host")
        API.shared.host = h
        token = Keychain.get(h) ?? ""
        API.shared.token = token
        me = .null; clients = []; groups = []; contracts = []; loaded = false; demo = .null
    }
    func resetHost() {
        stopPolling()
        host = ""
        UserDefaults.standard.removeObject(forKey: "vt-host")
        token = ""; me = .null; loaded = false; demo = .null
    }

    func login(name: String, password: String) async throws {
        let r = try await API.shared.call("POST", "/api/login", body: ["name": .s(name), "password": .s(password)])
        adopt(token: r["token"].str, user: r["user"])
    }
    /// Демо: вход без пароля (только на demo.app.viontour.uz), as = director | agent
    func demoLogin(as role: String = "director") async throws {
        let r = try await API.shared.get("/api/demo/session?as=" + role)
        demo = r
        token = r["token"].str
        API.shared.token = token
        // демо отдаёт только имя — полные данные пользователя берём из /api/me
        me = try await API.shared.get("/api/me")
    }
    private func adopt(token t: String, user: J) {
        token = t
        API.shared.token = t
        if !isDemo { Keychain.set(host, t) }
        if case .o = user { me = user } else { me = .null }
    }
    func logout() async {
        _ = try? await API.shared.call("POST", "/api/logout")
        Keychain.set(host, nil)
        stopPolling()
        token = ""; API.shared.token = ""; me = .null; clients = []; loaded = false
    }
    func sessionExpired() {
        guard !token.isEmpty else { return }
        if isDemo { Task { try? await demoLogin(as: me["role"].str == "admin" ? "director" : "agent"); await reloadAll() }; return }
        Keychain.set(host, nil)
        token = ""; API.shared.token = ""; me = .null; loaded = false
        stopPolling()
    }

    // MARK: Загрузка

    func boot() async {
        if isDemo && token.isEmpty { try? await demoLogin() }
        guard !token.isEmpty else { return }
        do {
            if me.isNull { me = try await API.shared.get("/api/me") }
            await reloadAll()
            startPolling()
        } catch let e as APIError where e.status == 401 {
            sessionExpired()
        } catch {
            loadError = error.localizedDescription
        }
    }

    func reloadAll() async {
        async let a: Void = loadClients()
        async let b: Void = loadGroups()
        async let c: Void = loadMeta()
        _ = await (a, b, c)
        loaded = true
    }

    func loadClients() async {
        do {
            let d = try await API.shared.get("/api/clients")
            clients = d["clients"].arr.map { Client(j: $0) }
            kpi = max(1, Int(d["kpi"].num == 0 ? 4 : d["kpi"].num))
            rev = d["rev"].int
            loadError = nil
        } catch { loadError = error.localizedDescription }
    }
    func loadGroups() async {
        if let d = try? await API.shared.get("/api/groups") { groups = d["groups"].arr }
    }
    func loadContracts() async {
        if let d = try? await API.shared.get("/api/contracts") { contracts = d["list"].arr; agency = d["agency"] }
    }
    func loadMeta() async {
        if let b = try? await API.shared.get("/api/biz") { biz = b["biz"].str.isEmpty ? "tour" : b["biz"].str }
        if let u = try? await API.shared.get("/api/users-public") { staff = u.arr.map { $0.str } }
        if isAdmin, let u = try? await API.shared.get("/api/users") { users = u.arr }
        if let c = try? await API.shared.get("/api/chat/unread") { chatUnread = Int(c["unread"].num) }
        if let m = try? await API.shared.get("/api/me") , !m.isNull { me = m }
    }

    // Живое обновление: раз в 12 секунд сверяем номер версии данных
    func startPolling() {
        stopPolling()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 12_000_000_000)
                guard let self = self, !Task.isCancelled else { return }
                if UIApplication.shared.applicationState != .active { continue }
                if let r = try? await API.shared.get("/api/rev"), r["rev"].int != 0, r["rev"].int != self.rev {
                    await self.loadClients()
                    await self.loadGroups()
                }
                if let c = try? await API.shared.get("/api/chat/unread") { self.chatUnread = Int(c["unread"].num) }
            }
        }
    }
    func stopPolling() { pollTask?.cancel(); pollTask = nil }

    // MARK: Клиенты

    func client(_ id: String) -> Client? { clients.first { $0.id == id } }

    @discardableResult
    func save(_ c: J) async throws -> Client {
        let id = c["id"].str
        let r: J
        if id.isEmpty {
            r = try await API.shared.call("POST", "/api/clients", body: c)
        } else {
            var h: [String: String] = [:]
            if c["updated"].int > 0 { h["X-Base-Updated"] = c["updated"].str }
            do {
                r = try await API.shared.call("PUT", "/api/clients/" + id, body: c, headers: h)
            } catch let e as APIError where e.status == 409 {
                await loadClients()
                throw e
            }
        }
        let saved = Client(j: r["client"].isNull ? c : r["client"])
        if let i = clients.firstIndex(where: { $0.id == saved.id }) { clients[i] = saved } else { clients.insert(saved, at: 0) }
        return saved
    }
    func delete(_ id: String) async throws {
        try await API.shared.call("DELETE", "/api/clients/" + id)
        clients.removeAll { $0.id == id }
    }
    func patch(_ c: Client, _ f: (inout J) -> Void) async throws {
        var j = (client(c.id) ?? c).j
        f(&j)
        try await save(j)
    }

    // MARK: Групповые туры
    func putGroup(_ g: J) async throws {
        let r = try await API.shared.call("PUT", "/api/groups/" + g["id"].str, body: g)
        let ng = r["group"].isNull ? g : r["group"]
        if let i = groups.firstIndex(where: { $0["id"].str == ng["id"].str }) { groups[i] = ng }
    }

    func call(_ phone: String) {
        let d = phoneDigits(phone)
        guard !d.isEmpty, let u = URL(string: "tel://+" + (d.hasPrefix("998") || d.count > 9 ? d : "998" + d)) else { say("Нет телефона"); return }
        UIApplication.shared.open(u)
    }
    func openTelegram(_ nick: String) {
        let n = nick.replacingOccurrences(of: "@", with: "")
        guard !n.isEmpty, let u = URL(string: "https://t.me/" + n) else { say("Telegram не указан"); return }
        UIApplication.shared.open(u)
    }
}
