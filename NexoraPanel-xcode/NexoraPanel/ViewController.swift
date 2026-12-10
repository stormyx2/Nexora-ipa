import UIKit
import WebKit

final class ViewController: UIViewController, WKNavigationDelegate, WKScriptMessageHandler {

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
        guard let htmlPath = Bundle.main.path(forResource: "index", ofType: "html",
                                              inDirectory: "www") else { return }
        let fileURL = URL(fileURLWithPath: htmlPath)
        webView.loadFileURL(fileURL, allowingReadAccessTo: fileURL.deletingLastPathComponent())
    }

    func userContentController(_ ucc: WKUserContentController, didReceive msg: WKScriptMessage) {
        guard msg.name == "voidx",
              let body = msg.body as? [String: Any],
              let action = body["action"] as? String else { return }
        switch action {
        case "validate":
            let key = (body["key"] as? String ?? "").uppercased()
            let ok  = key == "SKY-999" || key.hasPrefix("IOS-") || key.hasPrefix("VOID-") || key == "SKY" || key == "999"
            webView.evaluateJavaScript("window.voidxOnValidate(\(ok ? "true" : "false"))")
        case "attach":
            var rng = SystemRandomNumberGenerator()
            let uid = String((0..<10).map { _ in Character("\(rng.next() % 10)") })
            webView.evaluateJavaScript("window.voidxOnAttach('\(uid)')")
        default: break
        }
    }

    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }
}
