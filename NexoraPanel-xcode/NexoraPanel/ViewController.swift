import UIKit
import WebKit

class ViewController: UIViewController, WKNavigationDelegate, WKScriptMessageHandler {

    private var webView: WKWebView!
    // Tracks whether the initial load has completed — blocks all subsequent navigation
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

        // Persistent data store so localStorage survives app restarts
        config.websiteDataStore = WKWebsiteDataStore.default()

        // Harden: disable developer extras so Web Inspector can't attach
        config.preferences.setValue(false, forKey: "developerExtrasEnabled")

        // JS → Swift bridge
        let cc = WKUserContentController()
        cc.add(self, name: "nexoraBridge")

        // Lock-down script: disable text selection, context menu, drag, magnifier
        let lockCSS = """
        (function(){
            var s=document.createElement('style');
            s.textContent='*{-webkit-user-select:none!important;user-select:none!important;-webkit-touch-callout:none!important;}';
            document.head.appendChild(s);
            document.addEventListener('contextmenu',function(e){e.preventDefault();},true);
            document.addEventListener('selectstart',function(e){e.preventDefault();},true);
        })();
        """
        let lockScript = WKUserScript(source: lockCSS,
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

        // iOS 16.4+: fully disable Safari Web Inspector attach
        if #available(iOS 16.4, *) {
            webView.isInspectable = false
        }

        view.addSubview(webView)
        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: view.topAnchor),
            webView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
    }

    private func loadPanel() {
        // Load as string — no file:// URL is ever set as the WebView's URL.
        // This is the key difference vs loadFileURL: source cannot be accessed
        // via navigation, long-press, Web Inspector, or any URL-based method.
        guard let htmlPath = Bundle.main.path(forResource: "index", ofType: "html",
                                               inDirectory: "www"),
              let html = try? String(contentsOfFile: htmlPath, encoding: .utf8) else {
            showError("Panel resources not found.")
            return
        }
        // Use the www bundle directory as baseURL so relative paths (css, js, images) resolve
        let baseURL = Bundle.main.bundleURL.appendingPathComponent("www")
        webView.loadHTMLString(html, baseURL: baseURL)
    }

    private func showError(_ msg: String) {
        let html = "<html><body style='background:#000;color:#0f0;font-family:monospace;padding:40px'>" +
                   "<h2>Nexora</h2><p>\(msg)</p></body></html>"
        webView.loadHTMLString(html, baseURL: nil)
    }

    // MARK: – WKScriptMessageHandler
    func userContentController(_ userContentController: WKUserContentController,
                                didReceive message: WKScriptMessage) {
        guard message.name == "nexoraBridge",
              let body = message.body as? [String: Any] else { return }
        let action = body["action"] as? String ?? ""
        switch action {
        case "vibrate":
            let generator = UIImpactFeedbackGenerator(style: .medium)
            generator.impactOccurred()
        case "validateKey":
            guard let key = body["key"] as? String else { return }
            let hwid = UIDevice.current.identifierForVendor?.uuidString ?? "unknown"
            validateKey(key: key, hwid: hwid)
        case "getHWID":
            let hwid = UIDevice.current.identifierForVendor?.uuidString ?? "unknown"
            webView.evaluateJavaScript("window._nexoraHWID('\(hwid)')", completionHandler: nil)
        default:
            break
        }
    }

    private func validateKey(key: String, hwid: String) {
        guard let url = URL(string: "https://web-production-e60c85ed.up.railway.app/api/keys/validate") else { return }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 10
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["key": key, "hwid": hwid])
        URLSession.shared.dataTask(with: request) { [weak self] data, _, _ in
            DispatchQueue.main.async {
                guard let data = data,
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let valid = json["valid"] as? Bool, valid else {
                    self?.webView.evaluateJavaScript("window._nexoraValidateResult(false,null)", completionHandler: nil)
                    return
                }
                let name = ((json["key_name"] as? String) ?? (json["keyName"] as? String) ?? "Premium")
                    .replacingOccurrences(of: "\\", with: "\\\\")
                    .replacingOccurrences(of: "'", with: "\\'")
                self?.webView.evaluateJavaScript("window._nexoraValidateResult(true,'\(name)')", completionHandler: nil)
            }
        }.resume()
    }

    // MARK: – WKNavigationDelegate
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        initialLoadDone = true
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        // After the initial HTML string load, block EVERY navigation attempt.
        // This prevents any link, redirect, or tap from navigating away or
        // exposing a file:// URL with readable source.
        if initialLoadDone {
            decisionHandler(.cancel)
            return
        }
        // During the initial load: allow only the about:blank → HTML string sequence
        decisionHandler(.allow)
    }

    // MARK: – Status bar / home indicator
    override var prefersStatusBarHidden: Bool { return true }
    override var prefersHomeIndicatorAutoHidden: Bool { return true }
}
