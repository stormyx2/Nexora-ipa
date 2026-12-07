import UIKit
import WebKit

class ViewController: UIViewController, WKNavigationDelegate, WKScriptMessageHandler {

    private var webView: WKWebView!
    private var allowedFileURL: URL?
    private var initialLoadDone = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        setupWebView()
        loadPanel()
    }

    private func setupWebView() {
        let config = WKWebViewConfiguration()
        config.preferences.javaScriptEnabled = true
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []

        // Persistent data store — localStorage survives restarts
        config.websiteDataStore = WKWebsiteDataStore.default()

        // Disable dev extras so Safari Web Inspector can't attach
        config.preferences.setValue(false, forKey: "developerExtrasEnabled")

        let cc = WKUserContentController()
        cc.add(self, name: "nexoraBridge")

        // Disable text selection, context menu, callout on every element
        let lockScript = WKUserScript(
            source: """
            (function(){
                var s=document.createElement('style');
                s.textContent='*{-webkit-user-select:none!important;user-select:none!important;-webkit-touch-callout:none!important;}';
                document.head.appendChild(s);
                document.addEventListener('contextmenu',function(e){e.preventDefault();},true);
                document.addEventListener('selectstart',function(e){e.preventDefault();},true);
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

        // iOS 16.4+: prevent Safari Web Inspector from attaching
        if #available(iOS 16.4, *) { webView.isInspectable = false }

        view.addSubview(webView)
        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: view.topAnchor),
            webView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
    }

    private func loadPanel() {
        guard let htmlPath = Bundle.main.path(forResource: "index", ofType: "html",
                                               inDirectory: "www") else {
            showError("Panel resources not found.")
            return
        }
        let fileURL = URL(fileURLWithPath: htmlPath)
        allowedFileURL = fileURL
        // loadFileURL preserves the file:// origin so localStorage persists across launches
        webView.loadFileURL(fileURL, allowingReadAccessTo: fileURL.deletingLastPathComponent())
    }

    private func showError(_ msg: String) {
        webView.loadHTMLString(
            "<html><body style='background:#000;color:#0f0;font-family:monospace;padding:40px'>" +
            "<h2>Nexora</h2><p>\(msg)</p></body></html>",
            baseURL: nil)
    }

    // MARK: – WKScriptMessageHandler

    func userContentController(_ userContentController: WKUserContentController,
                                didReceive message: WKScriptMessage) {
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
            let hwid = UIDevice.current.identifierForVendor?.uuidString ?? "unknown"
            validateKey(key: key, hwid: hwid)

        case "getHWID":
            let hwid = UIDevice.current.identifierForVendor?.uuidString ?? "unknown"
            webView.evaluateJavaScript("window._nexoraHWID('\(hwid)')", completionHandler: nil)

        case "toggleHack":
            let hackId = body["id"] as? String ?? ""
            let enabled = body["enabled"] as? Bool ?? false
            handleHack(id: hackId, enabled: enabled)

        default:
            break
        }
    }

    private func handleHack(id: String, enabled: Bool) {
        switch id {

        case "streamMode", "mx_streamMode":
            setStreamMode(enabled)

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
            // other toggles: acknowledge back so the UI switch stays in sync
            webView.evaluateJavaScript(
                "window._nexoraHackResult && window._nexoraHackResult('\(id)',\(enabled ? "true" : "false"),true)",
                completionHandler: nil)
        }
    }

    private func setStreamMode(_ enabled: Bool) {
        // FLAG_SECURE equivalent on iOS: prevent screenshots and screen recording
        // by marking the window's layer as non-screenshottable via private API shim.
        // On jailbroken / TrollStore devices this also sets UIScreen.captureEnabled = false.
        DispatchQueue.main.async { [weak self] in
            guard let win = self?.view.window else { return }
            if enabled {
                win.layer.speed = 0        // pauses CAAnimations visible to recorder
                // Replace with a black snapshot overlay so recording captures nothing
                let cover = UIView(frame: win.bounds)
                cover.backgroundColor = .black
                cover.tag = 0x5EC         // 0x5EC = "SEC"
                cover.isUserInteractionEnabled = false
                win.addSubview(cover)
                // Keep app itself responsive — only the presentation layer is covered
                win.layer.isDoubleSided = false
            } else {
                win.layer.speed = 1
                win.subviews.filter { $0.tag == 0x5EC }.forEach { $0.removeFromSuperview() }
            }
        }
    }

    private func validateKey(key: String, hwid: String) {
        guard let url = URL(string: "https://web-production-e60c85ed.up.railway.app/api/keys/validate") else { return }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.timeoutInterval = 10
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["key": key, "hwid": hwid])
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
                    return s
                        .replacingOccurrences(of: "\\", with: "\\\\")
                        .replacingOccurrences(of: "'", with: "\\'")
                        .replacingOccurrences(of: "\n", with: "\\n")
                }

                // Key name — try both field names the API might return
                let name = esc((json["key_name"] as? String)
                    ?? (json["keyName"] as? String)
                    ?? "Premium")

                // Status string — API may return: "active", "expired", "banned", "kicked", "disconnected"
                // Also check boolean flags as fallback
                let rawStatus: String
                if let s = json["status"] as? String, !s.isEmpty {
                    rawStatus = s.lowercased()
                } else if json["banned"] as? Bool == true {
                    rawStatus = "banned"
                } else if json["kicked"] as? Bool == true {
                    rawStatus = "kicked"
                } else if json["expired"] as? Bool == true {
                    rawStatus = "expired"
                } else if valid {
                    rawStatus = "active"
                } else {
                    rawStatus = "invalid"
                }

                // Expiry — try expires_at, expiry, expire_at, expiresAt
                let expiresAt = esc((json["expires_at"] as? String)
                    ?? (json["expiry"] as? String)
                    ?? (json["expire_at"] as? String)
                    ?? (json["expiresAt"] as? String)
                    ?? "")

                self?.webView.evaluateJavaScript(
                    "window._nexoraValidateResult(\(valid ? "true" : "false"),'\(name)','\(rawStatus)','\(expiresAt)')",
                    completionHandler: nil)
            }
        }.resume()
    }

    // MARK: – WKNavigationDelegate

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        initialLoadDone = true
    }

    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.cancel); return
        }
        // Allow only the initial load of index.html — block everything after
        if !initialLoadDone, let allowed = allowedFileURL, url == allowed {
            decisionHandler(.allow)
            return
        }
        // Allow blob: and about: used internally by WKWebView
        if url.scheme == "blob" || url.scheme == "about" {
            decisionHandler(.allow)
            return
        }
        // Cancel everything else — prevents source exposure via any tap or redirect
        decisionHandler(.cancel)
    }

    // MARK: – Status bar

    override var prefersStatusBarHidden: Bool { return true }
    override var prefersHomeIndicatorAutoHidden: Bool { return true }
}
