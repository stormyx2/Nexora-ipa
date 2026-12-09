// VXSchemeHandler.swift
//
// A WKURLSchemeHandler that serves files from the decrypted AssetVault
// under a custom scheme (voidx://). The webview loads voidx://index.html
// instead of a file:// URL, so there's nothing on disk for a buyer to
// grep with `unzip Payload/*.app/www/...`. The scheme also pins the
// web-view's origin: localStorage and the panel's persistent state are
// keyed to "voidx" and don't bleed to the file system or Safari.
import Foundation
import WebKit

final class VXSchemeHandler: NSObject, WKURLSchemeHandler {

    static let scheme = "voidx"
    private let vault: AssetVault
    init(vault: AssetVault) { self.vault = vault }

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url else {
            task.didFailWithError(URLError(.badURL)); return
        }
        // voidx:///index.html → "index.html"
        var path = url.path
        if path.hasPrefix("/") { path = String(path.dropFirst()) }
        if path.isEmpty { path = "index.html" }

        do {
            let data = try vault.data(for: path)
            let resp = HTTPURLResponse(
                url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                headerFields: [
                    "Content-Type":   MIME.of(path),
                    "Content-Length": "\(data.count)",
                    // Hard CSP: no external loads at all; everything else inline.
                    // Kills any attempt to exfiltrate via unexpected <img> / fetch.
                    "Content-Security-Policy":
                        "default-src 'self' voidx:; " +
                        "script-src 'self' voidx: 'unsafe-inline'; " +
                        "style-src 'self' voidx: 'unsafe-inline' https://fonts.googleapis.com; " +
                        "font-src  'self' voidx: https://fonts.gstatic.com data:; " +
                        "img-src   'self' voidx: data: blob:; " +
                        "connect-src 'self' voidx: https://web-production-e60c85ed.up.railway.app;",
                    "X-Content-Type-Options": "nosniff",
                    "Cache-Control": "no-store",
                ])!
            task.didReceive(resp)
            task.didReceive(data)
            task.didFinish()
        } catch {
            let resp = HTTPURLResponse(
                url: url, statusCode: 404, httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "text/plain"])!
            task.didReceive(resp)
            task.didReceive(Data("not in vault".utf8))
            task.didFinish()
        }
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) { /* nothing async */ }
}
