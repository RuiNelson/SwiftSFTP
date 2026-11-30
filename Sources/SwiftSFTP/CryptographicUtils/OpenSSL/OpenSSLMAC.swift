import Foundation
import OpenSSLCrypto

/// Message authentication codes computed by OpenSSL.
enum OpenSSLMAC {
    /// Byte count of a Poly1305 key.
    static let poly1305KeyLength = 32
    /// Byte count of a Poly1305 tag.
    static let poly1305TagLength = 16

    /// The Poly1305 tag of `message` under the one-time `key` of ``poly1305KeyLength`` bytes.
    static func poly1305(_ message: Data, key: Data) throws -> Data {
        precondition(key.count == poly1305KeyLength, "A Poly1305 key has \(poly1305KeyLength) bytes")
        guard let mac = EVP_MAC_fetch(nil, "POLY1305", nil) else { throw OpenSSLErrorQueue.failure() }
        defer { EVP_MAC_free(mac) }
        guard let context = EVP_MAC_CTX_new(mac) else { throw OpenSSLErrorQueue.failure() }
        defer { EVP_MAC_CTX_free(context) }

        let keyBytes = [UInt8](key)
        let messageBytes = [UInt8](message)
        try OpenSSLErrorQueue.check(EVP_MAC_init(context, keyBytes, keyBytes.count, nil))
        try OpenSSLErrorQueue.check(EVP_MAC_update(context, messageBytes, messageBytes.count))
        var tag = [UInt8](repeating: 0, count: poly1305TagLength)
        var tagLength = 0
        try OpenSSLErrorQueue.check(EVP_MAC_final(context, &tag, &tagLength, tag.count))
        return Data(tag.prefix(tagLength))
    }
}
