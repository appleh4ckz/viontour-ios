import Foundation

/// Гибкое JSON-значение: сервер хранит клиентов как свободные объекты (числа иногда строками).
enum J: Codable, Hashable {
    case s(String), i(Int64), d(Double), b(Bool), a([J]), o([String: J]), null

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null; return }
        if let v = try? c.decode(Bool.self) { self = .b(v); return }
        if let v = try? c.decode(Int64.self) { self = .i(v); return }
        if let v = try? c.decode(Double.self) { self = .d(v); return }
        if let v = try? c.decode(String.self) { self = .s(v); return }
        if let v = try? c.decode([J].self) { self = .a(v); return }
        if let v = try? c.decode([String: J].self) { self = .o(v); return }
        self = .null
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .s(let v): try c.encode(v)
        case .i(let v): try c.encode(v)
        case .d(let v): try c.encode(v)
        case .b(let v): try c.encode(v)
        case .a(let v): try c.encode(v)
        case .o(let v): try c.encode(v)
        case .null: try c.encodeNil()
        }
    }

    subscript(_ k: String) -> J {
        get { if case .o(let m) = self { return m[k] ?? .null }; return .null }
        set { if case .o(var m) = self { m[k] = newValue; self = .o(m) } }
    }
    subscript(_ i: Int) -> J {
        if case .a(let l) = self, i >= 0, i < l.count { return l[i] }
        return .null
    }

    var str: String {
        switch self {
        case .s(let v): return v
        case .i(let v): return String(v)
        case .d(let v): return v == v.rounded() && abs(v) < 1e15 ? String(Int64(v)) : String(v)
        case .b(let v): return v ? "true" : "false"
        default: return ""
        }
    }
    var num: Double {
        switch self {
        case .i(let v): return Double(v)
        case .d(let v): return v
        case .s(let v):
            let t = v.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "\u{00a0}", with: "")
                .replacingOccurrences(of: ",", with: ".").replacingOccurrences(of: "$", with: "")
            return Double(t) ?? 0
        case .b(let v): return v ? 1 : 0
        default: return 0
        }
    }
    var int: Int64 { Int64(num) }
    var bool: Bool {
        switch self {
        case .b(let v): return v
        case .i(let v): return v != 0
        case .s(let v): return v == "true" || v == "1"
        default: return false
        }
    }
    var arr: [J] { if case .a(let l) = self { return l }; return [] }
    var obj: [String: J] { if case .o(let m) = self { return m }; return [:] }
    var isNull: Bool { if case .null = self { return true }; return false }
    var exists: Bool {
        switch self {
        case .null: return false
        case .s(let v): return !v.isEmpty
        case .b(let v): return v
        case .a(let l): return !l.isEmpty
        case .o(let m): return !m.isEmpty
        default: return true
        }
    }

    static func from(_ data: Data) -> J {
        (try? JSONDecoder().decode(J.self, from: data)) ?? .null
    }
    func data() -> Data { (try? JSONEncoder().encode(self)) ?? Data("{}".utf8) }
}

extension J: ExpressibleByStringLiteral, ExpressibleByIntegerLiteral, ExpressibleByBooleanLiteral, ExpressibleByDictionaryLiteral, ExpressibleByArrayLiteral, ExpressibleByFloatLiteral {
    init(stringLiteral v: String) { self = .s(v) }
    init(integerLiteral v: Int64) { self = .i(v) }
    init(booleanLiteral v: Bool) { self = .b(v) }
    init(floatLiteral v: Double) { self = .d(v) }
    init(dictionaryLiteral els: (String, J)...) { var m = [String: J](); for (k, v) in els { m[k] = v }; self = .o(m) }
    init(arrayLiteral els: J...) { self = .a(els) }
}
