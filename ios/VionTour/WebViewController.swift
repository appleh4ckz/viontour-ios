import UIKit
import WebKit
import QuickLook
import SafariServices
import LocalAuthentication

/// VionTour CRM для iPhone.
/// Первый экран — выбор CRM (адрес сервера или название агентства), дальше — мобильная версия CRM (/m).
final class WebViewController: UIViewController, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler,
    WKDownloadDelegate, QLPreviewControllerDataSource {

    private var web: WKWebView!
    private let progress = UIProgressView(progressViewStyle: .bar)
    private var progressObs: NSKeyValueObservation?
    private let defaults = UserDefaults.standard
    private let navy = UIColor(red: 2 / 255, green: 39 / 255, blue: 92 / 255, alpha: 1)

    private var host: String {
        get { defaults.string(forKey: "host") ?? "" }
        set { defaults.set(newValue, forKey: "host") }
    }
    private var triedCache = false
    private var darkPage = true
    private var downloads: [ObjectIdentifier: URL] = [:]
    private var previewURL: URL?

    // Face ID
    private var lockOn: Bool { defaults.bool(forKey: "faceid") }
    private var unlocked = false
    private var needPrompt = true
    private var authBusy = false
    private var backgroundAt: Date?
    private var cover: UIView?
    private var coverPanel: UIView?

    private static var webDir: URL { Bundle.main.resourceURL!.appendingPathComponent("Web", isDirectory: true) }

    // MARK: - Жизненный цикл

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = navy

        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .default()          // вход и офлайн-данные сохраняются
        cfg.allowsInlineMediaPlayback = true
        cfg.mediaTypesRequiringUserActionForPlayback = []
        cfg.applicationNameForUserAgent = "Mobile/15E148 VionTourApp/1.0"
        cfg.userContentController.add(WeakHandler(self), name: "vt")

        web = WKWebView(frame: view.bounds, configuration: cfg)
        web.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        web.scrollView.contentInsetAdjustmentBehavior = .never   // страница сама учитывает «чёлку» (env(safe-area-inset))
        web.isOpaque = false
        web.backgroundColor = navy
        web.scrollView.backgroundColor = navy
        web.allowsLinkPreview = false
        web.navigationDelegate = self
        web.uiDelegate = self
        view.addSubview(web)

        progress.translatesAutoresizingMaskIntoConstraints = false
        progress.progressTintColor = UIColor(red: 31 / 255, green: 162 / 255, blue: 240 / 255, alpha: 1)
        progress.trackTintColor = .clear
        progress.isHidden = true
        view.addSubview(progress)
        NSLayoutConstraint.activate([
            progress.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            progress.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            progress.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            progress.heightAnchor.constraint(equalToConstant: 2.5),
        ])
        progressObs = web.observe(\.estimatedProgress, options: [.new]) { [weak self] w, _ in
            guard let self = self else { return }
            self.progress.setProgress(Float(w.estimatedProgress), animated: true)
            self.progress.isHidden = w.estimatedProgress >= 1
        }

        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(willResign), name: UIApplication.willResignActiveNotification, object: nil)
        nc.addObserver(self, selector: #selector(didEnterBackground), name: UIApplication.didEnterBackgroundNotification, object: nil)
        nc.addObserver(self, selector: #selector(didBecomeActive), name: UIApplication.didBecomeActiveNotification, object: nil)

        if defaults.bool(forKey: "reset_host") { defaults.set(false, forKey: "reset_host"); host = "" }
        unlocked = !lockOn
        if lockOn { showCover(locked: true) }
        loadHome()
    }

    override var preferredStatusBarStyle: UIStatusBarStyle { darkPage ? .lightContent : .darkContent }

    // MARK: - Загрузка

    private func installScripts() {
        let uc = web.configuration.userContentController
        uc.removeAllUserScripts()
        let recent = defaults.stringArray(forKey: "recent") ?? []
        let data = (try? JSONSerialization.data(withJSONObject: recent)) ?? Data("[]".utf8)
        let rj = String(data: data, encoding: .utf8) ?? "[]"
        uc.addUserScript(WKUserScript(source: "window.__vtRecent=\(Self.jsQuote(rj));" + Self.bootJS,
                                      injectionTime: .atDocumentStart, forMainFrameOnly: true))
        uc.addUserScript(WKUserScript(source: Self.downloadJS, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
    }

    private func loadHome() {
        installScripts()
        triedCache = false
        if host.isEmpty && !defaults.bool(forKey: "demoShown") {
            defaults.set(true, forKey: "demoShown")   // первый запуск — сразу демо-CRM, без логина и пароля
            host = Self.demoHost
        }
        if host.isEmpty {
            setDark(true)
            web.loadFileURL(Self.webDir.appendingPathComponent("start.html"), allowingReadAccessTo: Self.webDir)
        } else if let u = URL(string: host + "/m") {
            web.load(URLRequest(url: u))
        }
    }

    private func loadOffline() {
        setDark(true)
        web.loadFileURL(Self.webDir.appendingPathComponent("offline.html"), allowingReadAccessTo: Self.webDir)
    }

    private func setDark(_ d: Bool) {
        guard d != darkPage else { return }
        darkPage = d
        setNeedsStatusBarAppearanceUpdate()
    }

    // MARK: - Ссылки

    private static let demoHost = "https://demo.app.viontour.uz"

    private func isOwn(_ u: URL) -> Bool {
        guard u.scheme == "https", let uh = u.host?.lowercased() else { return false }
        // регистрация агентства и CRM агентств VionTour открываются внутри приложения
        if uh == "app.viontour.uz" || uh.hasSuffix(".app.viontour.uz") { return true }
        guard let h = URL(string: host), let hh = h.host else { return false }
        return hh.caseInsensitiveCompare(uh) == .orderedSame && h.port == u.port
    }

    /// после регистрации из демо открылась своя CRM агентства — запоминаем её, демо больше не показываем
    private func adoptHost(_ u: URL) {
        guard let uh = u.host?.lowercased(), uh.hasSuffix(".app.viontour.uz"), uh != "demo.app.viontour.uz",
              u.path == "/app" || u.path == "/m" else { return }
        let base = "https://" + uh
        guard base != host else { return }
        host = base
        var r = (defaults.stringArray(forKey: "recent") ?? []).filter { $0 != base && $0 != Self.demoHost }
        r.insert(base, at: 0)
        defaults.set(Array(r.prefix(6)), forKey: "recent")
    }

    /// файлы CRM (паспорта, договоры, Excel) — открываем в просмотре, а не вместо приложения
    private func isFile(_ u: URL) -> Bool { u.path.hasPrefix("/api/") }

    private func openExternal(_ u: URL) {
        UIApplication.shared.open(u, options: [:]) { ok in
            if !ok { self.toast("Не удалось открыть ссылку") }
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let u = action.request.url, let scheme = u.scheme?.lowercased() else { return decisionHandler(.cancel) }
        if u.isFileURL || scheme == "about" || scheme == "blob" || scheme == "data" { return decisionHandler(.allow) }
        if isOwn(u) {
            if action.shouldPerformDownload || (action.targetFrame?.isMainFrame ?? true) && isFile(u) {
                return decisionHandler(.download)
            }
            return decisionHandler(.allow)
        }
        // встроенные фреймы других сайтов (карты, видео) — внутри страницы
        if let tf = action.targetFrame, !tf.isMainFrame, scheme == "https" { return decisionHandler(.allow) }
        openExternal(u)   // Telegram, звонок, WhatsApp, сайты туроператоров
        decisionHandler(.cancel)
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        if let h = response.response as? HTTPURLResponse,
           let cd = h.value(forHTTPHeaderField: "Content-Disposition"), cd.lowercased().hasPrefix("attachment") {
            return decisionHandler(.download)
        }
        if response.isForMainFrame && !response.canShowMIMEType { return decisionHandler(.download) }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = self
    }

    // window.open(...)
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        guard let u = action.request.url else { return nil }
        if isOwn(u) {
            if isFile(u) { web.load(URLRequest(url: u)) }   // станет загрузкой → просмотр
            else { present(SFSafariViewController(url: u), animated: true) }
        } else if u.scheme != "about" {
            openExternal(u)
        }
        return nil
    }

    // MARK: - Ошибки сети

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        handleFail(error)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        let e = error as NSError
        if e.domain == NSURLErrorDomain && e.code == NSURLErrorCancelled { return }
        progress.isHidden = true
    }

    private func handleFail(_ error: Error) {
        let e = error as NSError
        if e.domain == NSURLErrorDomain && e.code == NSURLErrorCancelled { return }
        if e.domain == WKError.errorDomain && e.code == 102 { return }   // загрузка файла прервала переход — это нормально
        progress.isHidden = true
        // нет интернета — открываем сохранённую копию CRM (клиенты берутся из офлайн-кэша на телефоне)
        if !host.isEmpty, !triedCache, let u = URL(string: host + "/m") {
            triedCache = true
            web.load(URLRequest(url: u, cachePolicy: .returnCacheDataDontLoad))
            return
        }
        loadOffline()
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        webView.reload()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if webView.url?.isFileURL == true { setDark(true) }
        if let u = webView.url { adoptHost(u) }
        if !host.hasPrefix(Self.demoHost) { offerFaceID() }
    }

    // MARK: - Окна alert / confirm / prompt

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        let a = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler() })
        presentAlert(a) { completionHandler() }
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let a = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "Отмена", style: .cancel) { _ in completionHandler(false) })
        a.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler(true) })
        presentAlert(a) { completionHandler(false) }
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
        let a = UIAlertController(title: nil, message: prompt, preferredStyle: .alert)
        a.addTextField { $0.text = defaultText }
        a.addAction(UIAlertAction(title: "Отмена", style: .cancel) { _ in completionHandler(nil) })
        a.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler(a.textFields?.first?.text) })
        presentAlert(a) { completionHandler(nil) }
    }

    private func presentAlert(_ a: UIAlertController, fallback: () -> Void) {
        if presentedViewController == nil { present(a, animated: true) } else { fallback() }
    }

    // камера / микрофон для страницы CRM
    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
                 decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        let own = URL(string: host)?.host?.caseInsensitiveCompare(origin.host) == .orderedSame
        decisionHandler(own ? .grant : .deny)
    }

    // MARK: - Мост JS → iPhone (VTApp)

    func userContentController(_ uc: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame,
              let d = message.body as? [String: Any], let a = d["a"] as? String else { return }
        let v = d["v"] as? String ?? ""
        let fromStart = message.frameInfo.request.url?.isFileURL ?? false
        let fromCRM = message.frameInfo.request.url.map(isOwn) ?? false
        guard fromStart || fromCRM else { return }
        switch a {
        case "check": if fromStart { checkHost(v) }
        case "retry": loadHome()
        case "changeCrm": host = ""; loadHome()
        case "save": saveBlob(v)
        case "theme": setDark(v == "dark")
        case "hap": haptic(v)
        default: break
        }
    }

    private func haptic(_ p: String) {
        if p.hasPrefix("[12") { UINotificationFeedbackGenerator().notificationOccurred(.success) }
        else if p.hasPrefix("[30") { UINotificationFeedbackGenerator().notificationOccurred(.error) }
        else if p == "5" { UISelectionFeedbackGenerator().selectionChanged() }
        else { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    }

    // MARK: - Выбор CRM

    static func normalize(_ input: String) -> String? {
        var s = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if s.hasPrefix("https://") { s.removeFirst(8) } else if s.hasPrefix("http://") { s.removeFirst(7) }
        if let i = s.firstIndex(of: "/") { s = String(s[..<i]) }
        if s.isEmpty { return nil }
        if !s.contains(".") {
            guard s.range(of: "^[a-z0-9][a-z0-9-]{1,40}$", options: .regularExpression) != nil else { return nil }
            s += ".app.viontour.uz"
        }
        guard s.range(of: "^[a-z0-9.-]+(:[0-9]+)?$", options: .regularExpression) != nil else { return nil }
        return "https://" + s
    }

    private func checkHost(_ input: String) {
        guard let base = Self.normalize(input), let u = URL(string: base + "/m") else { return replyCheck("bad") }
        let rq = URLRequest(url: u, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        URLSession.shared.dataTask(with: rq) { _, resp, _ in
            var err: String?
            if let h = resp as? HTTPURLResponse {
                // 402 — лицензия агентства истекла: CRM откроется и покажет страницу оплаты
                if h.statusCode != 200 && h.statusCode != 402 {
                    err = (h.statusCode == 404 || h.statusCode == 502) ? "nf" : "http|\(h.statusCode)"
                }
            } else {
                let hn = URL(string: base)?.host ?? ""
                err = hn.hasSuffix(".app.viontour.uz")
                    ? "agency|" + hn.replacingOccurrences(of: ".app.viontour.uz", with: "")
                    : "noconn|" + hn
            }
            DispatchQueue.main.async {
                if let err = err { self.replyCheck(err); return }
                self.host = base
                var r = (self.defaults.stringArray(forKey: "recent") ?? []).filter { $0 != base }
                r.insert(base, at: 0)
                self.defaults.set(Array(r.prefix(6)), forKey: "recent")
                self.loadHome()
            }
        }.resume()
    }

    private func replyCheck(_ code: String) {
        web.evaluateJavaScript("vtChecked(false,\(Self.jsQuote(code)))", completionHandler: nil)
    }

    // MARK: - Файлы

    private func tempURL(_ name: String) -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var n = name.components(separatedBy: CharacterSet(charactersIn: "/\\:*?\"<>|")).joined(separator: "_")
        if n.isEmpty { n = "file" }
        return dir.appendingPathComponent(n)
    }

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String,
                  completionHandler: @escaping (URL?) -> Void) {
        var name = suggestedFilename
        if let u = response.url,
           let n = URLComponents(url: u, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "n" })?.value,
           !n.isEmpty {
            name = n
        }
        let dest = tempURL(name)
        downloads[ObjectIdentifier(download)] = dest
        completionHandler(dest)
    }

    func downloadDidFinish(_ download: WKDownload) {
        if let u = downloads.removeValue(forKey: ObjectIdentifier(download)) { preview(u) }
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        downloads.removeValue(forKey: ObjectIdentifier(download))
        toast("Файл не загрузился")
    }

    /// файлы, созданные на странице (Excel, резервная копия) — приходят как base64
    private func saveBlob(_ json: String) {
        guard let jd = json.data(using: .utf8),
              let j = (try? JSONSerialization.jsonObject(with: jd)) as? [String: Any],
              let b = j["b"] as? String, let data = Data(base64Encoded: b) else { return }
        let u = tempURL((j["n"] as? String) ?? "file")
        do { try data.write(to: u); preview(u) } catch { toast("Не удалось сохранить файл") }
    }

    /// просмотр файла: фото, PDF, Excel; кнопка «Поделиться» → «Сохранить в Файлы», Telegram и т. д.
    private func preview(_ u: URL) {
        previewURL = u
        let q = QLPreviewController()
        q.dataSource = self
        if let p = presentedViewController { p.dismiss(animated: false) }
        present(q, animated: true)
    }

    func numberOfPreviewItems(in controller: QLPreviewController) -> Int { previewURL == nil ? 0 : 1 }

    func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem {
        (previewURL ?? URL(fileURLWithPath: "/")) as NSURL
    }

    // MARK: - Face ID

    @objc private func willResign() {
        // в списке открытых приложений данные клиентов не видны
        showCover(locked: !unlocked)
    }

    @objc private func didEnterBackground() { backgroundAt = Date() }

    @objc private func didBecomeActive() {
        if defaults.bool(forKey: "reset_host") {
            defaults.set(false, forKey: "reset_host")
            host = ""
            loadHome()
        }
        if let t = backgroundAt, Date().timeIntervalSince(t) > 60, lockOn {
            unlocked = false
            needPrompt = true
        }
        backgroundAt = nil
        if !lockOn { unlocked = true }
        if unlocked { hideCover(); return }
        showCover(locked: true)
        if needPrompt && !authBusy {
            needPrompt = false
            authenticate()
        }
    }

    private func authenticate() {
        let ctx = LAContext()
        ctx.localizedFallbackTitle = "Код-пароль"
        var err: NSError?
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &err) else {
            // на телефоне не задан код-пароль — защиту включить нельзя
            unlocked = true
            hideCover()
            return
        }
        authBusy = true
        ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Открыть VionTour CRM") { ok, _ in
            DispatchQueue.main.async {
                self.authBusy = false
                if ok { self.unlocked = true; self.hideCover() }
            }
        }
    }

    @objc private func unlockTapped() { if !authBusy { authenticate() } }

    private func showCover(locked: Bool) {
        if cover == nil {
            let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemThickMaterialDark))
            blur.frame = view.bounds
            blur.autoresizingMask = [.flexibleWidth, .flexibleHeight]

            let logo = UIImageView(image: UIImage(named: "LaunchLogo"))
            logo.contentMode = .scaleAspectFit
            let title = UILabel()
            title.text = "CRM защищена"
            title.font = .systemFont(ofSize: 20, weight: .bold)
            title.textColor = .white
            let btn = UIButton(type: .system)
            btn.setTitle("  Открыть по Face ID  ", for: .normal)
            btn.setImage(UIImage(systemName: "faceid"), for: .normal)
            btn.tintColor = .white
            btn.titleLabel?.font = .systemFont(ofSize: 17, weight: .semibold)
            btn.backgroundColor = UIColor(red: 7 / 255, green: 84 / 255, blue: 216 / 255, alpha: 1)
            btn.layer.cornerRadius = 14
            btn.contentEdgeInsets = UIEdgeInsets(top: 14, left: 22, bottom: 14, right: 22)
            btn.addTarget(self, action: #selector(unlockTapped), for: .touchUpInside)

            let stack = UIStackView(arrangedSubviews: [logo, title, btn])
            stack.axis = .vertical
            stack.alignment = .center
            stack.spacing = 22
            stack.translatesAutoresizingMaskIntoConstraints = false
            blur.contentView.addSubview(stack)
            NSLayoutConstraint.activate([
                stack.centerXAnchor.constraint(equalTo: blur.contentView.centerXAnchor),
                stack.centerYAnchor.constraint(equalTo: blur.contentView.centerYAnchor),
                logo.widthAnchor.constraint(equalToConstant: 180),
                logo.heightAnchor.constraint(equalToConstant: 77),
            ])
            cover = blur
            coverPanel = stack
        }
        guard let c = cover else { return }
        coverPanel?.isHidden = !locked
        if c.superview == nil { view.addSubview(c) }
        c.alpha = 1
        view.bringSubviewToFront(c)
    }

    private func hideCover() {
        guard let c = cover, c.superview != nil else { return }
        UIView.animate(withDuration: 0.2, animations: { c.alpha = 0 }) { _ in
            if self.unlocked || !self.lockOn { c.removeFromSuperview() }
            c.alpha = 1
        }
    }

    /// один раз после входа в CRM предлагаем включить Face ID (выключить — Настройки iPhone → VION CRM)
    private func offerFaceID() {
        guard !defaults.bool(forKey: "faceidAsked"), !lockOn, let u = web.url, isOwn(u) else { return }
        let ctx = LAContext()
        var err: NSError?
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &err) else { return }
        let kind = ctx.biometryType == .touchID ? "Touch ID" : "Face ID"
        web.evaluateJavaScript("!!localStorage.getItem('vt-token')") { [weak self] r, _ in
            guard let self = self, (r as? Bool) == true, self.presentedViewController == nil else { return }
            self.defaults.set(true, forKey: "faceidAsked")
            let a = UIAlertController(title: "Защитить CRM с \(kind)?",
                                      message: "Данные клиентов откроются только после \(kind). Выключить можно в Настройках iPhone → VION CRM.",
                                      preferredStyle: .alert)
            a.addAction(UIAlertAction(title: "Не сейчас", style: .cancel))
            a.addAction(UIAlertAction(title: "Включить", style: .default) { _ in
                ctx.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: "Включить вход по \(kind)") { ok, _ in
                    DispatchQueue.main.async {
                        if ok {
                            self.defaults.set(true, forKey: "faceid")
                            self.unlocked = true
                            self.toast("\(kind) включён")
                        }
                    }
                }
            })
            self.present(a, animated: true)
        }
    }

    // MARK: - Мелочи

    private func toast(_ text: String) {
        let l = PaddedLabel()
        l.text = text
        l.textColor = .white
        l.font = .systemFont(ofSize: 14, weight: .semibold)
        l.backgroundColor = UIColor(white: 0.12, alpha: 0.92)
        l.layer.cornerRadius = 12
        l.clipsToBounds = true
        l.numberOfLines = 0
        l.textAlignment = .center
        l.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(l)
        NSLayoutConstraint.activate([
            l.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            l.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -90),
            l.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, constant: -48),
        ])
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
            UIView.animate(withDuration: 0.25, animations: { l.alpha = 0 }) { _ in l.removeFromSuperview() }
        }
    }

    static func jsQuote(_ s: String) -> String {
        guard let d = try? JSONSerialization.data(withJSONObject: [s]), var t = String(data: d, encoding: .utf8) else { return "\"\"" }
        t.removeFirst()
        t.removeLast()
        return t
    }

    /// Встраивается в каждую страницу: мост VTApp, режим «приложения», вибро-отклик, тема.
    private static let bootJS = """
    (function(){
     var post=function(a,v){try{window.webkit.messageHandlers.vt.postMessage({a:a,v:v==null?'':String(v)})}catch(e){}};
     try{Object.defineProperty(navigator,'standalone',{get:function(){return true},configurable:true})}catch(e){}
     try{window.PublicKeyCredential=undefined}catch(e){}
     try{navigator.vibrate=function(p){post('hap',JSON.stringify(p));return true}}catch(e){}
     window.VTApp={isIOS:true,
      check:function(v){post('check',v)},
      recent:function(){return window.__vtRecent||'[]'},
      retry:function(){post('retry')},
      changeCrm:function(){post('changeCrm')},
      saveFile:function(n,m,b){post('save',JSON.stringify({n:n,m:m,b:b}))}};
     var th=function(){if(location.protocol==='file:')return post('theme','dark');
      post('theme',document.documentElement.getAttribute('data-theme')==='midnight'?'dark':'light')};
     document.addEventListener('DOMContentLoaded',function(){th();
      try{new MutationObserver(th).observe(document.documentElement,{attributes:true,attributeFilter:['data-theme']})}catch(e){}});
    })();
    """

    /// Файлы, созданные страницей (Excel/CSV, резервная копия): blob:/data: ссылки с download.
    private static let downloadJS = """
    (function(){if(window.__vtdl)return;window.__vtdl=1;
     function grab(a){var h=a.href||'';if(h.indexOf('blob:')!==0&&h.indexOf('data:')!==0)return false;
      fetch(h).then(function(r){return r.blob()}).then(function(b){var fr=new FileReader();fr.onload=function(){
       VTApp.saveFile(a.download||'file',b.type||'application/octet-stream',String(fr.result).split(',')[1]||'')};fr.readAsDataURL(b)});return true}
     var oc=HTMLAnchorElement.prototype.click;HTMLAnchorElement.prototype.click=function(){if(this.hasAttribute('download')&&grab(this))return;return oc.apply(this,arguments)};
     document.addEventListener('click',function(e){var a=e.target.closest&&e.target.closest('a[download]');if(a&&grab(a))e.preventDefault()},true);
    })();
    """
}

/// WKUserContentController держит обработчик сильной ссылкой — разрываем цикл.
private final class WeakHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    init(_ t: WKScriptMessageHandler) { target = t }
    func userContentController(_ uc: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(uc, didReceive: message)
    }
}

private final class PaddedLabel: UILabel {
    override func drawText(in rect: CGRect) { super.drawText(in: rect.inset(by: UIEdgeInsets(top: 10, left: 16, bottom: 10, right: 16))) }
    override var intrinsicContentSize: CGSize {
        let s = super.intrinsicContentSize
        return CGSize(width: s.width + 32, height: s.height + 20)
    }
}
