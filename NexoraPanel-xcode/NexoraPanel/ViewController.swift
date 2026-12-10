import UIKit
import WebKit

final class ViewController: UIViewController, WKNavigationDelegate, WKScriptMessageHandler {

    private var webView: WKWebView!
    private let validateURL = URL(string:
        "https://web-production-e60c85ed.up.railway.app/api/keys/validate")!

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
        config.websiteDataStore = WKWebsiteDataStore.default()

        let cc = WKUserContentController()
        cc.add(self, name: "voidx")
        config.userContentController = cc

        webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = self
        webView.scrollView.isScrollEnabled = false
        webView.scrollView.bounces = false
        webView.isOpaque = false
        webView.backgroundColor = .black
        webView.translatesAutoresizingMaskIntoConstraints = false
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
        guard let p = Bundle.main.path(forResource: "index", ofType: "html",
                                       inDirectory: "www") else { return }
        let url = URL(fileURLWithPath: p)
        webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
    }

    func userContentController(_ ucc: WKUserContentController, didReceive msg: WKScriptMessage) {
        guard msg.name == "voidx",
              let body = msg.body as? [String: Any],
              let action = body["action"] as? String else { return }
        switch action {
        case "validate":
            let key = (body["key"] as? String ?? "").trimmingCharacters(in: .whitespaces).uppercased()
            validateKey(key)
        case "attach":
            var rng = SystemRandomNumberGenerator()
            let uid = String((0..<10).map { _ in Character("\(rng.next() % 10)") })
            jsCall("window.voidxOnAttach('\(uid)')")
        default: break
        }
    }

    private func validateKey(_ key: String) {
        let hwid = UIDevice.current.identifierForVendor?.uuidString ?? "unknown"
        var req = URLRequest(url: validateURL)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.timeoutInterval = 12
        req.httpBody = try? JSONSerialization.data(withJSONObject: [
            "key": key, "hwid": hwid, "platform": "IOS"
        ])
        URLSession.shared.dataTask(with: req) { [weak self] data, resp, _ in
            DispatchQueue.main.async {
                guard let self = self else { return }
                var ok = false
                var name = ""
                var msgText = ""
                if let data = data,
                   let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                    ok = (json["valid"] as? Bool) ?? false
                    name = (json["key_name"] as? String) ?? (json["keyName"] as? String) ?? ""
                    msgText = (json["message"] as? String) ?? ""
                } else {
                    msgText = "network error"
                }
                let safeName = self.escapeJS(name)
                let safeMsg  = self.escapeJS(msgText)
                self.jsCall("window.voidxOnValidate(\(ok ? "true" : "false"),'\(safeName)','\(safeMsg)')")
            }
        }.resume()
    }

    private func escapeJS(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\")
         .replacingOccurrences(of: "'",  with: "\\'")
         .replacingOccurrences(of: "\n", with: "\\n")
         .replacingOccurrences(of: "\r", with: "")
    }
    private func jsCall(_ js: String) { webView.evaluateJavaScript(js, completionHandler: nil) }

    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }
}
