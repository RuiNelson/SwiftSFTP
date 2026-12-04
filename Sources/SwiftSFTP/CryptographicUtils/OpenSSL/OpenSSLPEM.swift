import Foundation
import OpenSSLCrypto

/// PEM armour and PKCS#8 encryption for DER that OpenSSL holds no `EVP_PKEY` for, such as composite keys.
///
/// ``OpenSSLKey`` reads and writes PEM for the keys OpenSSL implements; these helpers move the DER itself, so SwiftSFTP
/// can armour, encrypt, and decrypt keys whose algorithm OpenSSL does not know.
enum OpenSSLPEM {
    /// PEM label of SubjectPublicKeyInfo.
    static let publicKeyLabel = "PUBLIC KEY"
    /// PEM label of unencrypted PKCS#8.
    static let privateKeyLabel = "PRIVATE KEY"
    /// PEM label of encrypted PKCS#8.
    static let encryptedPrivateKeyLabel = "ENCRYPTED PRIVATE KEY"

    /// Whether `text` holds a PEM block labelled `label`.
    static func contains(label: String, in text: String) -> Bool {
        text.contains("-----BEGIN \(label)-----")
    }

    /// Wraps `der` in PEM armour labelled `label`.
    static func encode(_ der: Data, label: String) throws -> String {
        try OpenSSLBIO.writing { bio in
            der.withUnsafeBytes { buffer in
                // PEM_write_bio returns the number of bytes written. Its length is a C `long`, 32-bit on Windows.
                PEM_write_bio(
                    bio,
                    label,
                    "",
                    buffer.baseAddress?.assumingMemoryBound(to: UInt8.self),
                    CLong(clamping: buffer.count)
                ) > 0 ? 1 : 0
            }
        }
    }

    /// The DER in the first PEM block labelled `label` in `text`, or `nil` when there is none.
    static func decode(label: String, from text: String) -> Data? {
        let der = OpenSSLBIO.reading(text) { bio -> Data? in
            var bytes: UnsafeMutablePointer<UInt8>?
            var length: CLong = 0
            let read = OpenSSLPassphrase.withUserData(nil) {
                // The callback refuses, so a legacy-encrypted block fails instead of prompting on the terminal.
                PEM_bytes_read_bio(&bytes, &length, nil, label, bio, openSSLPassphraseCallback, $0)
            }
            guard read == 1, let bytes else { return nil }
            defer { CRYPTO_free(bytes, nil, 0) }
            return Data(bytes: bytes, count: Int(length))
        }
        if der == nil {
            ERR_clear_error()
        }
        return der
    }

    /// Encrypts the unencrypted PKCS#8 `der` with PBES2 and AES-256-CBC, as PEM `ENCRYPTED PRIVATE KEY`.
    static func encryptedPKCS8(privateKeyDER der: Data, passphrase: String) throws -> String {
        let info = der.withUnsafeBytes { buffer -> OpaquePointer? in
            guard let base = buffer.baseAddress else { return nil }
            var bytes: UnsafePointer<UInt8>? = base.assumingMemoryBound(to: UInt8.self)
            return d2i_PKCS8_PRIV_KEY_INFO(nil, &bytes, CLong(clamping: buffer.count))
        }
        guard let info else { throw OpenSSLErrorQueue.invalidKeyData() }
        defer { PKCS8_PRIV_KEY_INFO_free(info) }

        let encrypted = OpenSSLPassphrase.withBytes(passphrase) { bytes, count in
            // -1: PBES2 with the given cipher; 0 iterations: OpenSSL's default.
            PKCS8_encrypt_ex(
                -1,
                EVP_aes_256_cbc(),
                bytes.map { UnsafeRawPointer($0).assumingMemoryBound(to: CChar.self) },
                count,
                nil,
                0,
                0,
                info,
                nil,
                nil
            )
        }
        guard let encrypted else { throw OpenSSLErrorQueue.failure() }
        defer { X509_SIG_free(encrypted) }
        return try OpenSSLBIO.writing { PEM_write_bio_PKCS8($0, encrypted) }
    }

    /// Decrypts the PEM `ENCRYPTED PRIVATE KEY` in `text` with `passphrase`, returning unencrypted PKCS#8 DER.
    static func decryptPKCS8(_ text: String, passphrase: String?) throws -> Data {
        let encrypted = OpenSSLBIO.reading(text) { bio in
            OpenSSLPassphrase.withUserData(nil) { PEM_read_bio_PKCS8(bio, nil, openSSLPassphraseCallback, $0) }
        }
        guard let encrypted else { throw OpenSSLErrorQueue.invalidKeyData() }
        defer { X509_SIG_free(encrypted) }
        guard let passphrase else { throw AsymmetricCryptographyError.passphraseRequired }

        let info = OpenSSLPassphrase.withBytes(passphrase) { bytes, count in
            PKCS8_decrypt_ex(
                encrypted,
                bytes.map { UnsafeRawPointer($0).assumingMemoryBound(to: CChar.self) },
                count,
                nil,
                nil
            )
        }
        guard let info else {
            ERR_clear_error()
            // A wrong passphrase fails the padding check or yields bytes that are not PKCS#8.
            throw AsymmetricCryptographyError.incorrectPassphrase
        }
        defer { PKCS8_PRIV_KEY_INFO_free(info) }
        return try OpenSSLKey.der { i2d_PKCS8_PRIV_KEY_INFO(info, $0) }
    }
}
