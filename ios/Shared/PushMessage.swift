import CryptoKit
import Foundation

/// What iPush seals inside each push.
struct PushMessage: Decodable {
    let id: Int
    let appid: Int
    let title: String
    let message: String

    /// `sealed` is base64 of a 12 byte nonce, the ciphertext and a 16 byte tag, which is CryptoKit's own layout.
    init(sealed: String, key: Data) throws {
        guard let data = Data(base64Encoded: sealed) else { throw CocoaError(.coderReadCorrupt) }
        let clear = try AES.GCM.open(AES.GCM.SealedBox(combined: data), using: SymmetricKey(data: key))
        self = try JSONDecoder().decode(PushMessage.self, from: clear)
    }
}
