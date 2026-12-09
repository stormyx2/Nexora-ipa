// SessionKey.swift
//
// Fetches the vault decryption key from the backend. The server only hands
// it out to a device whose HWID + license key are currently valid. Without
// network OR with an invalid license, the vault stays encrypted and the
// app never has anything to show — no fallback, no cached key on disk.
//
// For offline grace, the key is kept in iOS Keychain with a short TTL
// (default 24h). Longer offline sessions require a fresh handshake.

import Foundation
import CryptoKit
import Security

enum SessionKeyError: Error {
    case network
    case unauthorized
    case malformed
}

struct SessionKeyResult {
    let key:     SymmetricKey
    let expires: Date
}

final class SessionKeyClient {
    private let base = URL(string: "https://web-production-e60c85ed.up.railway.app")!
    private let keychainAccount = "com.voidx.panel.sessionkey"

    /// Read a cached key if one is still valid; otherwise fetch from backend.
    func acquire(license: String, hwid: String,
                 completion: @escaping (Result<SessionKeyResult, SessionKeyError>) -> Void) {
        if let cached = readKeychain() {
            completion(.success(cached))
            return
        }
        var req = URLRequest(url: base.appendingPathComponent("/api/attest"))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.timeoutInterval = 8
        let body: [String: Any] = [
            "license":  license,
            "hwid":     hwid,
            "platform": "IOS",
            "app_ver":  (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0",
        ]
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        URLSession.shared.dataTask(with: req) { [weak self] data, resp, _ in
            guard let http = resp as? HTTPURLResponse else {
                completion(.failure(.network)); return
            }
            if http.statusCode == 401 { completion(.failure(.unauthorized)); return }
            guard http.statusCode == 200,
                  let data = data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let keyB64 = json["key"] as? String,
                  let keyData = Data(base64Encoded: keyB64),
                  keyData.count == 32,
                  let ttl = json["ttl_seconds"] as? Int else {
                completion(.failure(.malformed)); return
            }
            let result = SessionKeyResult(
                key:     SymmetricKey(data: keyData),
                expires: Date().addingTimeInterval(TimeInterval(ttl)))
            self?.writeKeychain(result)
            completion(.success(result))
        }.resume()
    }

    // MARK: - Keychain (short-lived cache)

    private func writeKeychain(_ r: SessionKeyResult) {
        let payload: [String: Any] = [
            "k":   r.key.withUnsafeBytes { Data($0).base64EncodedString() },
            "exp": r.expires.timeIntervalSince1970,
        ]
        guard let bytes = try? JSONSerialization.data(withJSONObject: payload) else { return }
        let q: [String: Any] = [
            kSecClass as String:       kSecClassGenericPassword,
            kSecAttrAccount as String: keychainAccount,
        ]
        SecItemDelete(q as CFDictionary)
        var add = q
        add[kSecValueData as String] = bytes
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
    }

    private func readKeychain() -> SessionKeyResult? {
        let q: [String: Any] = [
            kSecClass as String:       kSecClassGenericPassword,
            kSecAttrAccount as String: keychainAccount,
            kSecReturnData as String:  true,
            kSecMatchLimit as String:  kSecMatchLimitOne,
        ]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess,
              let data = out as? Data,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let b64 = json["k"] as? String,
              let keyData = Data(base64Encoded: b64), keyData.count == 32,
              let exp = json["exp"] as? TimeInterval else { return nil }
        let expires = Date(timeIntervalSince1970: exp)
        guard expires > Date() else { return nil }
        return SessionKeyResult(key: SymmetricKey(data: keyData), expires: expires)
    }
}
