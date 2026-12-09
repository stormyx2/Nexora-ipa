
// VaultKey.swift — local key derivation matching tools/encrypt-assets.py
import Foundation
import CryptoKit

enum VaultKey {
    static func deriveLocal() throws -> Data {
        guard let url = Bundle.main.url(forResource: "voidx_build_key", withExtension: nil),
              let hex = try? String(contentsOf: url).trimmingCharacters(in: .whitespacesAndNewlines),
              let build = Data(hexString: hex) else {
            throw NSError(domain: "VaultKey", code: 1)
        }
        let salt = Data("voidx.vault.v1".utf8)
        let info = Data("build-only".utf8)
        let ikm = build + Data(repeating: 0, count: 32)  // mirror server_key = zeros
        let sk  = HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: ikm),
                                         salt: salt, info: info, outputByteCount: 32)
        return sk.withUnsafeBytes { Data($0) }
    }
}

private extension Data {
    init?(hexString: String) {
        var d = Data(); var i = hexString.startIndex
        while i < hexString.endIndex {
            let n = hexString.index(i, offsetBy: 2, limitedBy: hexString.endIndex) ?? hexString.endIndex
            guard let b = UInt8(hexString[i..<n], radix: 16) else { return nil }
            d.append(b); i = n
        }
        self = d
    }
}
