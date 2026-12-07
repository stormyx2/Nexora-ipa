import UIKit
import WebKit

class ViewController: UIViewController, WKNavigationDelegate, WKScriptMessageHandler {

    private var webView: WKWebView!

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

        // Allow localStorage (file:// origin needs this)
        let dataStore = WKWebsiteDataStore.default()
        config.websiteDataStore = dataStore

        // Bridge: JS → Swift for any native calls (expandable)
        let contentController = WKUserContentController()
        contentController.add(self, name: "nexoraBridge")
        config.userContentController = contentController

        webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = self
        webView.scrollView.isScrollEnabled = false
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.translatesAutoresizingMaskIntoConstraints = false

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
            showError("Panel HTML not found in bundle.")
            return
        }
        let fileURL = URL(fileURLWithPath: htmlPath)
        // Load with bundle base URL so relative assets resolve correctly
        webView.loadFileURL(fileURL, allowingReadAccessTo: fileURL.deletingLastPathComponent())
    }

    private func showError(_ msg: String) {
        let html = "<html><body style='background:#000;color:#0f0;font-family:monospace;padding:40px'>" +
                   "<h2>Nexora</h2><p>\(msg)</p></body></html>"
        webView.loadHTMLString(html, baseURL: nil)
    }

    // MARK: – WKScriptMessageHandler (JS → native bridge)
    func userContentController(_ userContentController: WKUserContentController,
                                didReceive message: WKScriptMessage) {
        guard message.name == "nexoraBridge",
              let body = message.body as? [String: Any] else { return }
        // Extendable: handle {"action":"vibrate"} etc.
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
        URLSession.shared.dataTask(with: request) { [weak self] data, _, error in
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
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        // Allow local file loads; block external navigation to keep app self-contained
        if let url = navigationAction.request.url, url.isFileURL {
            decisionHandler(.allow)
        } else {
            decisionHandler(.cancel)
        }
    }

    // MARK: – Status bar: hide for full immersion
    override var prefersStatusBarHidden: Bool { return true }
    override var prefersHomeIndicatorAutoHidden: Bool { return true }
}
