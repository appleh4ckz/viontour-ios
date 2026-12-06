import Foundation
import Security

struct APIError: LocalizedError {
    let status: Int
    let message: String
    var errorDescription: String? { message }
}

/// Хранит токен в Keychain (не в UserDefaults): только на этом iPhone, недоступен из резервной копии.
enum Keychain {
    static let service = "uz.viontour.crm.token"
    static func get(_ account: String) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: account, kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }
    static func set(_ account: String, _ value: String?) {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
        SecItemDelete(q as CFDictionary)
        guard let v = value, !v.isEmpty else { return }
        var add = q
        add[kSecValueData as String] = Data(v.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
    }
}

final class API {
    static let shared = API()
    var host: String = ""
    var token: String = ""
    var onUnauthorized: (@MainActor () -> Void)?

    private lazy var session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 25
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.urlCache = nil // персональные данные клиентов не кешируем на диске
        c.httpAdditionalHeaders = ["X-VT-Web": "1", "X-VT-App": "ios-native"]
        return URLSession(configuration: c)
    }()

    var base: String { host.hasPrefix("http") ? host : "https://" + host }
    func url(_ path: String) -> URL? { URL(string: base + path) }

    func fileURL(_ id: String, download: Bool = false) -> URL? {
        let enc = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
        return url("/api/files/" + enc + "?t=" + (token.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "") + (download ? "&dl=1" : ""))
    }

    @discardableResult
    func call(_ method: String, _ path: String, body: J? = nil, headers: [String: String] = [:], timeout: TimeInterval = 25) async throws -> J {
        guard let u = url(path) else { throw APIError(status: 0, message: "Неверный адрес CRM") }
        var req = URLRequest(url: u)
        req.httpMethod = method
        req.timeoutInterval = timeout
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !token.isEmpty { req.setValue(token, forHTTPHeaderField: "X-Token") }
        if method == "POST" { req.setValue(UUID().uuidString.lowercased(), forHTTPHeaderField: "Idempotency-Key") }
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        if let b = body { req.httpBody = b.data() }
        let tries = method == "GET" ? 3 : 1
        var wait: UInt64 = 400_000_000
        var lastErr: Error = APIError(status: 0, message: "Нет связи с сервером")
        for attempt in 0..<tries {
            do {
                let (data, resp) = try await session.data(for: req)
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                let j = data.isEmpty ? J.null : J.from(data)
                if code == 401 && !path.hasPrefix("/api/login") {
                    await MainActor.run { self.onUnauthorized?() }
                    throw APIError(status: 401, message: "Сессия закончилась — войдите снова")
                }
                if code >= 400 {
                    let msg = j["error"].str
                    throw APIError(status: code, message: msg.isEmpty ? "Ошибка сервера (\(code))" : msg)
                }
                return j
            } catch let e as APIError {
                throw e
            } catch {
                let ns = error as NSError
                lastErr = APIError(status: 0, message: ns.code == NSURLErrorTimedOut ? "Сервер не отвечает — проверьте интернет" : "Нет связи с сервером")
                if attempt + 1 < tries {
                    try? await Task.sleep(nanoseconds: wait)
                    wait *= 2
                }
            }
        }
        throw lastErr
    }

    func get(_ path: String) async throws -> J { try await call("GET", path) }

    /// Загрузка файла (паспорт, документ): тело — сами байты, имя в X-Name.
    func upload(_ data: Data, name: String, mime: String) async throws -> J {
        guard let u = url("/api/files") else { throw APIError(status: 0, message: "Неверный адрес") }
        var req = URLRequest(url: u)
        req.httpMethod = "POST"
        req.setValue(token, forHTTPHeaderField: "X-Token")
        req.setValue(name.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "file", forHTTPHeaderField: "X-Name")
        req.setValue(mime, forHTTPHeaderField: "Content-Type")
        req.timeoutInterval = 120
        let (d, resp) = try await session.upload(for: req, from: data)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let j = J.from(d)
        if code >= 400 { throw APIError(status: code, message: j["error"].str.isEmpty ? "Не загрузилось" : j["error"].str) }
        return j
    }

    /// Проверка адреса CRM: /api/ver отвечает {"v":"16.8"}
    static func probe(_ host: String) async -> String? {
        guard let u = URL(string: (host.hasPrefix("http") ? host : "https://" + host) + "/api/ver") else { return nil }
        var req = URLRequest(url: u)
        req.timeoutInterval = 12
        guard let (d, r) = try? await URLSession.shared.data(for: req), (r as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        let v = J.from(d)["v"].str
        return v.isEmpty ? nil : v
    }
}
