import SwiftUI
import PhotosUI
import QuickLook
import UniformTypeIdentifiers

/// Документы клиента: просмотр (QuickLook) и загрузка фото/файлов.
struct DocsSection: View {
    @EnvironmentObject var store: Store
    let c: Client
    @State private var pick: [PhotosPickerItem] = []
    @State private var fileImport = false
    @State private var busy = false
    @State private var previewURL: URL?

    var docs: [J] { c.j["docs"].arr + c.j["shots"].arr }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(text: "Документы", count: docs.count)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 8)], spacing: 8) {
                ForEach(Array(docs.enumerated()), id: \.offset) { _, d in
                    Button { open(d) } label: { DocTile(d: d) }.buttonStyle(.plain)
                }
                Menu {
                    PhotosPicker(selection: $pick, maxSelectionCount: 10, matching: .images) { Label("Фото", systemImage: "photo") }
                    Button { fileImport = true } label: { Label("Файл (PDF, Word…)", systemImage: "doc") }
                } label: {
                    VStack(spacing: 6) {
                        if busy { ProgressView() } else { Image(systemName: "paperclip").font(.title3) }
                        Text("Добавить").font(.caption.weight(.semibold))
                    }
                    .frame(maxWidth: .infinity, minHeight: 96).background(Color.vtBlue.opacity(0.08)).foregroundColor(.vtBlue).clipShape(RoundedRectangle(cornerRadius: 14))
                }
                .disabled(busy)
            }
            .cardStyle()
        }
        .onChange(of: pick) { items in
            guard !items.isEmpty else { return }
            Task {
                var files: [(Data, String, String)] = []
                for (i, it) in items.enumerated() {
                    if let d = try? await it.loadTransferable(type: Data.self) {
                        let jpg = UIImage(data: d)?.jpegData(compressionQuality: 0.82) ?? d
                        files.append((jpg, "photo-\(Int(Date().timeIntervalSince1970))-\(i).jpg", "image/jpeg"))
                    }
                }
                pick = []
                await upload(files)
            }
        }
        .fileImporter(isPresented: $fileImport, allowedContentTypes: [.pdf, .image, .data], allowsMultipleSelection: true) { r in
            guard case .success(let urls) = r else { return }
            var files: [(Data, String, String)] = []
            for u in urls {
                let ok = u.startAccessingSecurityScopedResource()
                defer { if ok { u.stopAccessingSecurityScopedResource() } }
                if let d = try? Data(contentsOf: u) {
                    let mime = UTType(filenameExtension: u.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
                    files.append((d, u.lastPathComponent, mime))
                }
            }
            Task { await upload(files) }
        }
        .quickLookPreview($previewURL)
    }

    func upload(_ files: [(Data, String, String)]) async {
        guard !files.isEmpty else { return }
        busy = true
        defer { busy = false }
        store.say("Загружаю…")
        do {
            var add: [J] = []
            for f in files {
                let r = try await API.shared.upload(f.0, name: f.1, mime: f.2)
                add.append(["id": r["id"], "name": .s(f.1), "size": .i(Int64(f.0.count)), "by": .s(store.meName), "at": .i(Int64(Date().timeIntervalSince1970 * 1000))])
            }
            try await store.patch(c) { $0["docs"] = .a($0["docs"].arr + add) }
            store.haptic(); store.say("Документы добавлены")
        } catch { store.haptic(false); store.say(error.localizedDescription) }
    }

    func open(_ d: J) {
        let id = d["id"].str
        guard let u = API.shared.fileURL(id) else { return }
        store.say("Открываю…")
        Task {
            do {
                var req = URLRequest(url: u)
                req.setValue(API.shared.token, forHTTPHeaderField: "X-Token")
                let (data, resp) = try await URLSession.shared.data(for: req)
                guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw APIError(status: 0, message: "Файл не открылся") }
                // Временная папка: файл удаляется системой, в «Файлы» не попадает
                let dir = FileManager.default.temporaryDirectory.appendingPathComponent("vt-preview", isDirectory: true)
                try? FileManager.default.removeItem(at: dir)
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                var name = d["name"].str.isEmpty ? id : d["name"].str
                if (name as NSString).pathExtension.isEmpty { name += "." + (id as NSString).pathExtension }
                let f = dir.appendingPathComponent(name.replacingOccurrences(of: "/", with: "_"))
                try data.write(to: f, options: .completeFileProtection)
                previewURL = f
            } catch { store.say(error.localizedDescription) }
        }
    }
}

struct DocTile: View {
    let d: J
    var isImg: Bool { ["png", "jpg", "jpeg", "webp", "gif", "heic"].contains((d["id"].str as NSString).pathExtension.lowercased()) }
    var body: some View {
        ZStack {
            if isImg, let u = API.shared.fileURL(d["id"].str) {
                AsyncImage(url: u) { img in img.resizable().scaledToFill() } placeholder: { Color(.tertiarySystemFill) }
            } else {
                VStack(spacing: 4) {
                    Text((d["id"].str as NSString).pathExtension.uppercased()).font(.caption.weight(.heavy)).foregroundColor(.vtBlue)
                    Text(d["name"].str).font(.caption2).lineLimit(2).multilineTextAlignment(.center).foregroundColor(.secondary)
                }
                .padding(6)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 96, maxHeight: 96).background(Color(.tertiarySystemFill)).clipShape(RoundedRectangle(cornerRadius: 14))
    }
}
