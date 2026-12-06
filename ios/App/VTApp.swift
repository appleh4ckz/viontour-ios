import SwiftUI
import LocalAuthentication

@main
struct VTApp: App {
    @StateObject private var store = Store()
    @StateObject private var lock = AppLock()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .environmentObject(lock)
                .onChange(of: phase) { p in lock.phase(p, enabled: store.loggedIn && !store.isDemo) }
        }
    }
}

/// Блокировка по Face ID: данные клиентов скрыты, пока владелец не подтвердит себя.
@MainActor
final class AppLock: ObservableObject {
    @Published var locked = false
    @Published var covered = false
    private var bgAt: Date?
    var enabled: Bool { UserDefaults.standard.bool(forKey: "faceid") }

    func phase(_ p: ScenePhase, enabled loggedIn: Bool) {
        switch p {
        case .background:
            bgAt = Date()
            covered = loggedIn && enabled
        case .inactive:
            covered = loggedIn && enabled
        case .active:
            if loggedIn && enabled, let t = bgAt, Date().timeIntervalSince(t) > 60 { locked = true; unlock() }
            covered = false
            bgAt = nil
        @unknown default: break
        }
    }
    func lockOnLaunch() { if enabled { locked = true; unlock() } }
    func unlock() {
        let ctx = LAContext()
        var err: NSError?
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &err) else { locked = false; return }
        ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Откройте CRM") { ok, _ in
            Task { @MainActor in if ok { self.locked = false } }
        }
    }
    static var biometryName: String {
        let c = LAContext()
        _ = c.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        return c.biometryType == .touchID ? "Touch ID" : "Face ID"
    }
}

struct RootView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var lock: AppLock
    @State private var booted = false

    var body: some View {
        ZStack(alignment: .bottom) {
            Group {
                if store.host.isEmpty {
                    ServerPickView()
                } else if !store.loggedIn {
                    if store.isDemo { ProgressView("Открываю демо…").task { await store.boot() } }
                    else { LoginView() }
                } else if !store.loaded {
                    VStack(spacing: 14) {
                        ProgressView()
                        Text(store.loadError ?? "Загружаю CRM…").foregroundColor(.secondary).multilineTextAlignment(.center).padding(.horizontal)
                        if store.loadError != nil {
                            Button("Повторить") { Task { await store.boot() } }.buttonStyle(.borderedProminent)
                            Button("Сменить CRM") { store.resetHost() }
                        }
                    }
                    .task { await store.boot() }
                } else {
                    MainTabs()
                }
            }
            if let t = store.toast { ToastView(text: t).zIndex(5) }
            if lock.covered || lock.locked { LockCover().zIndex(10) }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: store.toast)
        .tint(.vtBlue)
        .environment(\.locale, Locale(identifier: "ru_RU"))
        .onAppear {
            guard !booted else { return }
            booted = true
            if UserDefaults.standard.bool(forKey: "reset_host") {
                UserDefaults.standard.set(false, forKey: "reset_host")
                store.resetHost()
            } else if !UserDefaults.standard.bool(forKey: "demoShown") && store.host.isEmpty {
                // Первый запуск: сразу показываем демо-CRM с вымышленными данными
                UserDefaults.standard.set(true, forKey: "demoShown")
                store.setHost(Store.demoHost)
            }
            if store.loggedIn && !store.isDemo { lock.lockOnLaunch() }
        }
    }
}

struct LockCover: View {
    @EnvironmentObject var lock: AppLock
    var body: some View {
        ZStack {
            Rectangle().fill(.ultraThinMaterial).ignoresSafeArea()
            VStack(spacing: 16) {
                Image("CrmIcon").resizable().frame(width: 84, height: 84).clipShape(RoundedRectangle(cornerRadius: 20))
                Text("VION CRM").font(.title2.bold())
                if lock.locked {
                    Button { lock.unlock() } label: {
                        Label("Открыть по \(AppLock.biometryName)", systemImage: "faceid").font(.headline).padding(.horizontal, 22).padding(.vertical, 12)
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        }
    }
}

// MARK: - Выбор CRM

struct ServerPickView: View {
    @EnvironmentObject var store: Store
    @State private var addr = ""
    @State private var busy = false
    @State private var err: String?
    @State private var recent: [String] = UserDefaults.standard.stringArray(forKey: "vt-recent") ?? []

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(hex: 0x02275C), Color(hex: 0x0B4DA8)], startPoint: .top, endPoint: .bottom).ignoresSafeArea()
            ScrollView {
                VStack(spacing: 18) {
                    Image("CrmIcon").resizable().frame(width: 96, height: 96).clipShape(RoundedRectangle(cornerRadius: 24)).shadow(radius: 12).padding(.top, 50)
                    Text("VION CRM").font(.largeTitle.bold()).foregroundColor(.white)
                    Text("CRM для турагентств: клиенты, визы, туры, договоры и зарплата").foregroundColor(.white.opacity(0.8)).multilineTextAlignment(.center)
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Адрес вашей CRM").font(.subheadline.weight(.semibold))
                        TextField("agentstvo.app.viontour.uz", text: $addr)
                            .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                            .padding(12).background(Color(.tertiarySystemFill)).clipShape(RoundedRectangle(cornerRadius: 12))
                            .onSubmit { connect(addr) }
                        Text("Можно ввести только имя агентства — например, sunny").font(.caption).foregroundColor(.secondary)
                        if let e = err { Text(e).font(.footnote).foregroundColor(.vtRed) }
                        Button { connect(addr) } label: {
                            HStack { if busy { ProgressView().tint(.white) }; Text("Подключиться").bold() }.frame(maxWidth: .infinity).padding(.vertical, 6)
                        }
                        .buttonStyle(.borderedProminent).disabled(busy || addr.trimmingCharacters(in: .whitespaces).isEmpty)
                        ForEach(recent, id: \.self) { h in
                            Button { connect(h) } label: { Label(h, systemImage: "clock.arrow.circlepath").font(.subheadline) }
                        }
                    }
                    .cardStyle()
                    Button { store.setHost(Store.demoHost) } label: {
                        Label("Посмотреть демо CRM — без регистрации", systemImage: "eye.fill").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 8)
                    }
                    .buttonStyle(.bordered).tint(.white)
                    Link("Зарегистрировать своё агентство →", destination: URL(string: "https://app.viontour.uz/#reg")!)
                        .foregroundColor(.white).font(.subheadline.weight(.semibold))
                }
                .padding(20)
            }
        }
    }

    func normalize(_ s: String) -> String {
        var h = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for p in ["https://", "http://"] where h.hasPrefix(p) { h = String(h.dropFirst(p.count)) }
        if let i = h.firstIndex(of: "/") { h = String(h[..<i]) }
        if !h.contains(".") && !h.isEmpty { h += ".app.viontour.uz" }
        return h
    }
    func connect(_ raw: String) {
        let h = normalize(raw)
        guard !h.isEmpty else { return }
        busy = true; err = nil
        Task {
            let v = await API.probe(h)
            busy = false
            if v == nil { err = "Не удалось открыть \(h). Проверьте адрес и интернет"; return }
            var r = recent.filter { $0 != h }; r.insert(h, at: 0)
            UserDefaults.standard.set(Array(r.prefix(4)), forKey: "vt-recent")
            store.setHost(h)
        }
    }
}

// MARK: - Вход

struct LoginView: View {
    @EnvironmentObject var store: Store
    @State private var name = ""
    @State private var pass = ""
    @State private var busy = false
    @State private var err: String?
    @FocusState private var focus: Int?

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(hex: 0x02275C), Color(hex: 0x0B4DA8)], startPoint: .top, endPoint: .bottom).ignoresSafeArea()
            ScrollView {
                VStack(spacing: 18) {
                    Image("CrmIcon").resizable().frame(width: 84, height: 84).clipShape(RoundedRectangle(cornerRadius: 20)).padding(.top, 50)
                    Text("Вход в CRM").font(.largeTitle.bold()).foregroundColor(.white)
                    Text(store.host).font(.subheadline).foregroundColor(.white.opacity(0.75))
                    VStack(spacing: 12) {
                        TextField("Имя сотрудника", text: $name)
                            .textContentType(.username).autocorrectionDisabled().focused($focus, equals: 0).submitLabel(.next)
                            .onSubmit { focus = 1 }
                            .padding(12).background(Color(.tertiarySystemFill)).clipShape(RoundedRectangle(cornerRadius: 12))
                        SecureField("Пароль", text: $pass)
                            .textContentType(.password).focused($focus, equals: 1).submitLabel(.go).onSubmit(go)
                            .padding(12).background(Color(.tertiarySystemFill)).clipShape(RoundedRectangle(cornerRadius: 12))
                        if let e = err { Text(e).font(.footnote).foregroundColor(.vtRed) }
                        Button(action: go) {
                            HStack { if busy { ProgressView().tint(.white) }; Text("Войти").bold() }.frame(maxWidth: .infinity).padding(.vertical, 6)
                        }
                        .buttonStyle(.borderedProminent).disabled(busy || name.isEmpty || pass.isEmpty)
                    }
                    .cardStyle()
                    Button("Другая CRM") { store.resetHost() }.foregroundColor(.white)
                }
                .padding(20)
            }
        }
    }
    func go() {
        busy = true; err = nil
        Task {
            do {
                try await store.login(name: name.trimmingCharacters(in: .whitespaces), password: pass)
                pass = ""
            } catch { err = error.localizedDescription; store.haptic(false) }
            busy = false
        }
    }
}

// MARK: - Демо-полоса

struct DemoBar: View {
    @EnvironmentObject var store: Store
    @State private var now = Date()
    let timer = Timer.publish(every: 30, on: .main, in: .common).autoconnect()
    var body: some View {
        let next = store.demo["next"].int
        let mins = next > 0 ? max(0, Int((Double(next) / 1000 - now.timeIntervalSince1970) / 60)) : 0
        HStack(spacing: 8) {
            Text("ДЕМО").font(.caption2.weight(.heavy)).padding(.horizontal, 7).padding(.vertical, 3).background(Color.white.opacity(0.25)).clipShape(Capsule())
            Text("Вымышленные данные" + (next > 0 ? " · сброс \(mins) мин" : "")).font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
            Spacer(minLength: 4)
            Menu {
                Button("Смотреть как директор") { switchRole("director") }
                Button("Смотреть как агент") { switchRole("agent") }
                Divider()
                Link("Зарегистрировать свою CRM", destination: URL(string: store.demo["reg"].str.isEmpty ? "https://app.viontour.uz/?from=demo#reg" : store.demo["reg"].str)!)
                Button("Войти в свою CRM") { store.resetHost() }
            } label: {
                Text("Своя CRM →").font(.caption.weight(.bold)).padding(.horizontal, 10).padding(.vertical, 5).background(Color.white).foregroundColor(Color(hex: 0xE8590C)).clipShape(Capsule())
            }
        }
        .foregroundColor(.white).padding(.horizontal, 12).padding(.vertical, 7)
        .background(LinearGradient(colors: [Color(hex: 0xFF8A00), Color(hex: 0xE8590C)], startPoint: .leading, endPoint: .trailing))
        .onReceive(timer) { t in
            now = t
            if next > 0 && Double(next) / 1000 < t.timeIntervalSince1970 - 20 {
                store.demo = .null
                Task { try? await Task.sleep(nanoseconds: 8_000_000_000); try? await store.demoLogin(as: store.isAdmin ? "director" : "agent"); await store.reloadAll() }
            }
        }
    }
    func switchRole(_ r: String) {
        Task { try? await store.demoLogin(as: r); await store.reloadAll(); store.say(r == "agent" ? "Теперь вы — агент" : "Теперь вы — директор") }
    }
}
