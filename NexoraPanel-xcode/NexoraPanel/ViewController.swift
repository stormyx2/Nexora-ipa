import UIKit
import WebKit

final class ViewController: UIViewController, WKNavigationDelegate, WKScriptMessageHandler {

    private var webView: WKWebView!
    private var vault:   AssetVault!
    private var handler: VXSchemeHandler!
    private var initialLoadDone = false

    // Persisted license to replay at launch. Keychain-stored by the login step.
    private let licenseAccount = "com.voidx.panel.license"

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        // One more guard in case the AppDelegate's check was patched out.
        IntegrityGuard.lockDown()
        bootstrapVault()
    }

    // MARK: - Vault bootstrap

    private func bootstrapVault() {
        // Vault file ships in the bundle; raw www/ has been removed by the
        // encrypt-assets build phase.
        guard let vaultURL = Bundle.main.url(forResource: "assets", withExtension: "vault") else {
            showPlain("assets.vault missing"); return
        }

        let license = readLicense() ?? ""
        let hwid    = UIDevice.current.identifierForVendor?.uuidString ?? "unknown"

        SessionKeyClient().acquire(license: license, hwid: hwid) { [weak self] result in
            DispatchQueue.main.async {
                guard let self = self else { return }
                switch result {
                case .failure(.unauthorized):
                    self.showPlain("license refused by server")
                case .failure:
                    self.showPlain("cannot reach vault server")
                case .success(let r):
                    do {
                        let v = AssetVault()
                        try v.load(bundleURL: vaultURL, sessionKey: r.key)
                        self.vault   = v
                        self.handler = VXSchemeHandler(vault: v)
                        self.setupWebView()
                        self.loadPanel()
                    } catch {
                        self.showPlain("vault refused this key")
                    }
                }
            }
        }
    }

    // MARK: - WebView

    private func setupWebView() {
        let config = WKWebViewConfiguration()
        config.preferences.javaScriptEnabled = true
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.websiteDataStore = WKWebsiteDataStore.default()

        // Disable Safari Web Inspector (iOS <16.4 path) + modern path below.
        config.preferences.setValue(false, forKey: "developerExtrasEnabled")

        // Register our custom scheme so WKWebView fetches voidx:// through the vault.
        config.setURLSchemeHandler(handler, forURLScheme: VXSchemeHandler.scheme)

        let cc = WKUserContentController()
        cc.add(self, name: "nexoraBridge")

        // Lock down selection, callout, context menu, drag — zero affordances
        // that could leak source to clipboard or a UIActivityViewController.
        let lockScript = WKUserScript(
            source: """
            (function(){
                var s=document.createElement('style');
                s.textContent='*{-webkit-user-select:none!important;user-select:none!important;' +
                    '-webkit-touch-callout:none!important;-webkit-user-drag:none!important;}';
                document.head.appendChild(s);
                document.addEventListener('contextmenu',function(e){e.preventDefault();},true);
                document.addEventListener('selectstart',function(e){e.preventDefault();},true);
                document.addEventListener('dragstart',function(e){e.preventDefault();},true);
                document.addEventListener('copy',function(e){e.preventDefault();},true);
            })();
            """,
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: false)
        cc.addUserScript(lockScript)
        config.userContentController = cc

        webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = self
        webView.scrollView.isScrollEnabled = false
        webView.scrollView.bounces = false
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.allowsLinkPreview = false
        webView.allowsBackForwardNavigationGestures = false
        webView.translatesAutoresizingMaskIntoConstraints = false

        if #available(iOS 16.4, *) { webView.isInspectable = false }

        view.addSubview(webView)
        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: view.topAnchor),
            webView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])

        // Anti-screenshot overlay: whenever the app is backgrounded, cover
        // the UI with a plain black view so the task-switcher card can't
        // leak a screenshot of the panel.
        NotificationCenter.default.addObserver(
            self, selector: #selector(hideOnBackground),
            name: UIApplication.willResignActiveNotification, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(revealOnForeground),
            name: UIApplication.didBecomeActiveNotification, object: nil)
    }

    private func loadPanel() {
        guard let url = URL(string: "\(VXSchemeHandler.scheme)://vault/index.html") else { return }
        webView.load(URLRequest(url: url))
    }

    private func showPlain(_ msg: String) {
        let l = UILabel(frame: view.bounds)
        l.textAlignment = .center
        l.textColor = .white
        l.font = .systemFont(ofSize: 15, weight: .medium)
        l.text = msg
        l.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(l)
    }

    // MARK: - Anti-screenshot

    private var coverView: UIView?
    @objc private func hideOnBackground() {
        guard coverView == nil else { return }
        let c = UIView(frame: view.bounds)
        c.backgroundColor = .black
        c.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(c)
        coverView = c
    }
    @objc private func revealOnForeground() {
        coverView?.removeFromSuperview()
        coverView = nil
    }

    // MARK: - License storage

    private func readLicense() -> String? {
        let q: [String: Any] = [
            kSecClass as String:       kSecClassGenericPassword,
            kSecAttrAccount as String: licenseAccount,
            kSecReturnData as String:  true,
            kSecMatchLimit as String:  kSecMatchLimitOne,
        ]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess,
              let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
    private func writeLicense(_ k: String) {
        let q: [String: Any] = [
            kSecClass as String:       kSecClassGenericPassword,
            kSecAttrAccount as String: licenseAccount,
        ]
        SecItemDelete(q as CFDictionary)
        var add = q
        add[kSecValueData as String]      = k.data(using: .utf8) ?? Data()
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
    }

    // MARK: - Bridge

    func userContentController(_ ucc: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == "nexoraBridge",
              let body = message.body as? [String: Any] else { return }
        let action = body["action"] as? String ?? ""
        switch action {

        case "vibrate":
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()

        case "heavyVibrate":
            UIImpactFeedbackGenerator(style: .heavy).impactOccurred()

        case "validateKey":
            guard let key = body["key"] as? String else { return }
            writeLicense(key)   // persists for the next launch's vault handshake
            let hwid = UIDevice.current.identifierForVendor?.uuidString ?? "unknown"
            validateKey(key: key, hwid: hwid)

        case "getHWID":
            let hwid = UIDevice.current.identifierForVendor?.uuidString ?? "unknown"
            webView.evaluateJavaScript("window._nexoraHWID('\(hwid)')", completionHandler: nil)

        case "toggleHack":
            let id = body["id"] as? String ?? ""
            let enabled = body["enabled"] as? Bool ?? false
            handleHack(id: id, enabled: enabled)

        default:
            break
        }
    }

    private func handleHack(id: String, enabled: Bool) {
        switch id {
        case "chams", "mx_chams":
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let ok = enabled ? ChamsEngine.enable() : ChamsEngine.disable()
                DispatchQueue.main.async {
                    self?.webView.evaluateJavaScript(
                        "window._nexoraHackResult && window._nexoraHackResult('\(id)',\(enabled ? "true" : "false"),\(ok ? "true" : "false"))",
                        completionHandler: nil)
                }
            }
        default:
            webView.evaluateJavaScript(
                "window._nexoraHackResult && window._nexoraHackResult('\(id)',\(enabled ? "true" : "false"),true)",
                completionHandler: nil)
        }
    }

    private func validateKey(key: String, hwid: String) {
        guard let url = URL(string: "https://web-production-e60c85ed.up.railway.app/api/keys/validate") else { return }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.timeoutInterval = 10
        req.httpBody = try? JSONSerialization.data(
            withJSONObject: ["key": key, "hwid": hwid, "platform": "IOS"])
        URLSession.shared.dataTask(with: req) { [weak self] data, response, error in
            DispatchQueue.main.async {
                guard let data = data,
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    self?.webView.evaluateJavaScript(
                        "window._nexoraValidateResult(false,null,'network_error',null)",
                        completionHandler: nil)
                    return
                }

                let valid = json["valid"] as? Bool ?? false
                func esc(_ s: String) -> String {
                    s.replacingOccurrences(of: "\\", with: "\\\\")
                     .replacingOccurrences(of: "'", with: "\\'")
                     .replacingOccurrences(of: "\n", with: "\\n")
                }
                let name = esc((json["key_name"] as? String) ?? "VOID X")
                let status: String
                if valid { status = "active" }
                else if let m = json["message"] as? String { status = esc(m.lowercased()) }
                else { status = "invalid" }
                let expiresAt = esc((json["expires_at"] as? String) ?? "")
                self?.webView.evaluateJavaScript(
                    "window._nexoraValidateResult(\(valid ? "true" : "false"),'\(name)','\(status)','\(expiresAt)')",
                    completionHandler: nil)
            }
        }.resume()
    }

    // MARK: - WKNavigationDelegate

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        initialLoadDone = true
    }

    func webView(_ webView: WKWebView,
                 decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url else { decisionHandler(.cancel); return }
        // Only our scheme — any file://, http://, https:// is denied inside the webview.
        // Outbound https (API calls) uses URLSession directly, not the webview.
        if url.scheme == VXSchemeHandler.scheme || url.scheme == "about" || url.scheme == "blob" {
            decisionHandler(.allow); return
        }
        decisionHandler(.cancel)
    }

    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }
}
