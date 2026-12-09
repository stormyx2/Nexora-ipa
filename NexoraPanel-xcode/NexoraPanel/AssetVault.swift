// AssetVault.swift
//
// The panel's HTML/CSS/JS ships encrypted as `assets.vault` in the app bundle.
// At launch the Swift side fetches a per-session key from the backend (keyed
// by a hardware fingerprint + the user's license key), decrypts the vault
// entirely in memory, and hands individual files to a WKURLSchemeHandler.
// The decrypted bytes NEVER touch disk, so a buyer can't just unzip the .ipa
// and read index.html.
//
// Vault format (big-endian):
//   magic:  "VXV1"               4 bytes
//   nonce:  12 bytes             (AES-GCM nonce)
//   count:  uint32               number of entries
//   for each entry:
//       pathLen: uint16
//       path:    pathLen bytes   (utf8, e.g. "index.html")
//       dataLen: uint32
//       data:    dataLen bytes   (aes-gcm ciphertext, one tag at end)
//
// Build-time: `tools/encrypt-assets.py` reads every file under www/,
// writes a vault, strips the raw www/ from the .app bundle. The Xcode
// Build Phase script does this during the archive step.
//
// Runtime key source: the server returns 32 bytes keyed by HWID + license,
// so only an attested device with a live license can even start the app.

import Foundation
import CryptoKit

enum VaultError: Error {
    case badMagic
    case truncated
    case wrongKey
    case notFound(String)
}

final class AssetVault {

    /// Map of served-path (e.g. "index.html", "js/main.js") → decrypted bytes.
    private(set) var files: [String: Data] = [:]

    /// Load the encrypted bundle, decrypt in memory with the supplied key.
    /// Call once at launch after the backend handed us a session key.
    func load(bundleURL: URL, sessionKey: SymmetricKey) throws {
        let raw = try Data(contentsOf: bundleURL)
        try unpack(raw: raw, sessionKey: sessionKey)
    }

    func data(for path: String) throws -> Data {
        guard let d = files[path] else { throw VaultError.notFound(path) }
        return d
    }

    // MARK: - Internal

    private func unpack(raw: Data, sessionKey: SymmetricKey) throws {
        guard raw.count >= 20 else { throw VaultError.truncated }
        let magic = raw.subdata(in: 0..<4)
        guard magic == "VXV1".data(using: .utf8) else { throw VaultError.badMagic }

        let nonce = try AES.GCM.Nonce(data: raw.subdata(in: 4..<16))
        var cursor = 16

        func readU32() throws -> UInt32 {
            guard cursor + 4 <= raw.count else { throw VaultError.truncated }
            let v = raw.subdata(in: cursor..<cursor+4)
                .withUnsafeBytes { $0.load(as: UInt32.self) }
            cursor += 4
            return v.bigEndian
        }
        func readU16() throws -> UInt16 {
            guard cursor + 2 <= raw.count else { throw VaultError.truncated }
            let v = raw.subdata(in: cursor..<cursor+2)
                .withUnsafeBytes { $0.load(as: UInt16.self) }
            cursor += 2
            return v.bigEndian
        }
        func readBytes(_ n: Int) throws -> Data {
            guard cursor + n <= raw.count else { throw VaultError.truncated }
            let d = raw.subdata(in: cursor..<cursor+n)
            cursor += n
            return d
        }

        let count = try readU32()
        for _ in 0..<count {
            let pathLen = Int(try readU16())
            let path = String(data: try readBytes(pathLen), encoding: .utf8) ?? ""
            let dataLen = Int(try readU32())
            let cipher  = try readBytes(dataLen)
            // Each file has its own 16-byte GCM tag appended to ciphertext.
            // The nonce is shared (per-vault), authenticated data is the path.
            let tagStart = cipher.count - 16
            let ct = cipher.subdata(in: 0..<tagStart)
            let tag = cipher.subdata(in: tagStart..<cipher.count)
            let box = try AES.GCM.SealedBox(nonce: nonce, ciphertext: ct, tag: tag)
            do {
                let pt = try AES.GCM.open(box, using: sessionKey,
                                          authenticating: path.data(using: .utf8) ?? Data())
                files[path] = pt
            } catch {
                throw VaultError.wrongKey
            }
        }
    }
}

// Minimal MIME map so WKURLSchemeHandler returns the right Content-Type.
enum MIME {
    static func of(_ path: String) -> String {
        if path.hasSuffix(".html")  { return "text/html; charset=utf-8" }
        if path.hasSuffix(".css")   { return "text/css; charset=utf-8" }
        if path.hasSuffix(".js")    { return "application/javascript; charset=utf-8" }
        if path.hasSuffix(".svg")   { return "image/svg+xml" }
        if path.hasSuffix(".png")   { return "image/png" }
        if path.hasSuffix(".jpg") || path.hasSuffix(".jpeg") { return "image/jpeg" }
        if path.hasSuffix(".gif")   { return "image/gif" }
        if path.hasSuffix(".webp")  { return "image/webp" }
        if path.hasSuffix(".mp3")   { return "audio/mpeg" }
        if path.hasSuffix(".mp4")   { return "video/mp4" }
        if path.hasSuffix(".woff2") { return "font/woff2" }
        if path.hasSuffix(".ttf")   { return "font/ttf" }
        if path.hasSuffix(".json")  { return "application/json; charset=utf-8" }
        return "application/octet-stream"
    }
}
