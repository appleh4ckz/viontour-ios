import SwiftUI

struct Avatar: View {
    let name: String
    var icon: String? = nil
    var size: CGFloat = 42
    var body: some View {
        ZStack {
            Circle().fill(icon != nil ? LinearGradient(colors: [Color(hex: 0x7B3FE4), Color(hex: 0xE23E86)], startPoint: .topLeading, endPoint: .bottomTrailing)
                          : LinearGradient(colors: [nameColor(name), nameColor(name).opacity(0.75)], startPoint: .topLeading, endPoint: .bottomTrailing))
            if let i = icon {
                Image(systemName: i).font(.system(size: size * 0.45, weight: .semibold)).foregroundColor(.white)
            } else {
                Text(initials(name)).font(.system(size: size * 0.36, weight: .bold)).foregroundColor(.white)
            }
        }
        .frame(width: size, height: size)
    }
}

struct MeAvatar: View {
    let me: J
    var size: CGFloat = 44
    var body: some View {
        if me["avatar"].str == "vion" {
            Image("CrmIcon").resizable().scaledToFill().frame(width: size, height: size).clipShape(Circle())
        } else {
            Avatar(name: me["name"].str, size: size)
        }
    }
}

struct Pill: View {
    let text: String
    let color: Color
    var body: some View {
        Text(text).font(.caption.weight(.bold)).padding(.horizontal, 9).padding(.vertical, 4)
            .background(color.opacity(0.14)).foregroundColor(color).clipShape(Capsule())
    }
}

struct Card<Content: View>: View {
    var padding: CGFloat = 14
    @ViewBuilder var content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 10, content: content)
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .shadow(color: .black.opacity(0.04), radius: 8, y: 2)
    }
}

struct KV: View {
    let k: String
    let v: String
    var color: Color? = nil
    var body: some View {
        if !v.isEmpty {
            HStack(alignment: .firstTextBaseline) {
                Text(k).foregroundColor(.secondary)
                Spacer(minLength: 12)
                Text(v).fontWeight(.semibold).multilineTextAlignment(.trailing).foregroundColor(color ?? .primary)
            }
            .font(.subheadline)
        }
    }
}

struct EmptyState: View {
    let icon: String
    let title: String
    var text: String = ""
    var body: some View {
        VStack(spacing: 8) {
            Text(icon).font(.system(size: 40))
            Text(title).font(.headline)
            if !text.isEmpty { Text(text).font(.subheadline).foregroundColor(.secondary).multilineTextAlignment(.center) }
        }
        .frame(maxWidth: .infinity).padding(.vertical, 36)
    }
}

struct ToastView: View {
    let text: String
    var body: some View {
        Text(text).font(.subheadline.weight(.semibold)).foregroundColor(.white)
            .padding(.horizontal, 16).padding(.vertical, 11)
            .background(Color.black.opacity(0.82)).clipShape(Capsule())
            .shadow(radius: 10).padding(.bottom, 70).padding(.horizontal, 20)
            .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}

/// Строка клиента в списке
struct ClientRow: View {
    @EnvironmentObject var store: Store
    let c: Client
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Avatar(name: c.name, icon: c.sourceIcon)
            VStack(alignment: .leading, spacing: 3) {
                Text(c.name).font(.body.weight(.semibold)).lineLimit(1)
                if !c.phone.isEmpty || !c.tg.isEmpty {
                    Text(c.phone + (c.tg.isEmpty ? "" : " · @" + c.tg)).font(.footnote).foregroundColor(.secondary).lineLimit(1)
                }
                let sub = c.status == "bought" && !c.j["tour"].str.isEmpty ? "✈ " + c.j["tour"].str + (c.j["from"].exists ? " · " + Fmt.d(c.j["from"].str) : "") : c.j["wish"].str
                if !sub.isEmpty { Text(sub).font(.footnote).foregroundColor(.secondary).lineLimit(1) }
                HStack(spacing: 6) {
                    if c.isLead && c.remind >= Fmt.today() {
                        Text("✍️ ответить до " + Fmt.sh(c.remind)).font(.caption.weight(.semibold)).foregroundColor(.vtPink)
                    } else if c.status == "new" && !c.remind.isEmpty {
                        let t = Fmt.today()
                        if c.remind < t { Text("⏰ просрочено " + Fmt.d(c.remind)).font(.caption.weight(.semibold)).foregroundColor(.vtRed) }
                        else if c.remind == t { Text("⏰ сегодня").font(.caption.weight(.semibold)).foregroundColor(.vtRed) }
                        else { Text("🔔 " + Fmt.sh(c.remind)).font(.caption).foregroundColor(.secondary) }
                    }
                    if c.isVisa && c.j["vstage"].exists { Text(vstLabel(c.j["vstage"].str)).font(.caption).foregroundColor(.vtViolet) }
                    ForEach(c.tags.prefix(2), id: \.self) { t in
                        Text(t).font(.caption2.weight(.semibold)).padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Color.vtBlue.opacity(0.1)).foregroundColor(.vtBlue).clipShape(Capsule())
                    }
                }
                .lineLimit(1).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            let st = c.statusLabel
            Pill(text: st.0, color: st.1)
        }
        .padding(.vertical, 4)
    }
}

struct SectionTitle: View {
    let text: String
    var count: Int? = nil
    var body: some View {
        HStack(spacing: 6) {
            Text(text).font(.headline)
            if let n = count { Text("\(n)").font(.caption.weight(.bold)).padding(.horizontal, 7).padding(.vertical, 2).background(Color.secondary.opacity(0.15)).clipShape(Capsule()) }
            Spacer()
        }
        .padding(.top, 8)
    }
}

extension View {
    func cardStyle() -> some View {
        self.padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}
