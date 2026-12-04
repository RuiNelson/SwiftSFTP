import Foundation

/// The key behind a ``PublicKey`` or ``PrivateKey`` while SwiftSFTP works on it: an OpenSSL key, or a composite key,
/// which OpenSSL has no type for.
///
/// Like ``OpenSSLKey``, values are short-lived: the public types keep keys as DER and rebuild one per operation.
enum KeyMaterial {
    case openSSL(OpenSSLKey)
    case mlDSA44Ed25519(MLDSA44Ed25519Key)

    // MARK: Reading

    /// Parses DER-encoded SubjectPublicKeyInfo.
    init(publicKeyDER der: Data) throws {
        if DERKeyAlgorithm.oid(ofPublicKeyDER: der) == MLDSA44Ed25519Key.oid {
            self = try .mlDSA44Ed25519(MLDSA44Ed25519Key(publicKeyDER: der))
        }
        else {
            self = try .openSSL(OpenSSLKey(publicKeyDER: der))
        }
    }

    /// Parses unencrypted DER-encoded PKCS#8, PKCS#1 RSA, or SEC 1 EC private key.
    init(privateKeyDER der: Data) throws {
        if DERKeyAlgorithm.oid(ofPrivateKeyDER: der) == MLDSA44Ed25519Key.oid {
            self = try .mlDSA44Ed25519(MLDSA44Ed25519Key(privateKeyDER: der))
        }
        else {
            self = try .openSSL(OpenSSLKey(privateKeyDER: der))
        }
    }

    /// Parses a PEM `PUBLIC KEY`.
    init(publicKeyPEM pem: String) throws {
        if let der = OpenSSLPEM.decode(label: OpenSSLPEM.publicKeyLabel, from: pem),
           DERKeyAlgorithm.oid(ofPublicKeyDER: der) == MLDSA44Ed25519Key.oid {
            self = try .mlDSA44Ed25519(MLDSA44Ed25519Key(publicKeyDER: der))
        }
        else {
            self = try .openSSL(OpenSSLKey(publicKeyPEM: pem))
        }
    }

    /// Parses a PEM private key (PKCS#8, encrypted PKCS#8, or algorithm-specific, possibly legacy-encrypted),
    /// decrypting it with `passphrase`.
    init(privateKeyPEM pem: String, passphrase: String?) throws {
        if OpenSSLPEM.contains(label: OpenSSLPEM.encryptedPrivateKeyLabel, in: pem),
           let der = try? OpenSSLPEM.decryptPKCS8(pem, passphrase: passphrase) {
            // OpenSSL decrypts PKCS#8 whatever its algorithm, so this reads every encrypted PKCS#8 key; when it fails,
            // reading the PEM with OpenSSL below reports why.
            self = try KeyMaterial(privateKeyDER: der)
        }
        else if let der = OpenSSLPEM.decode(label: OpenSSLPEM.privateKeyLabel, from: pem),
                DERKeyAlgorithm.oid(ofPrivateKeyDER: der) == MLDSA44Ed25519Key.oid {
            self = try .mlDSA44Ed25519(MLDSA44Ed25519Key(privateKeyDER: der))
        }
        else {
            self = try .openSSL(OpenSSLKey(privateKeyPEM: pem, passphrase: passphrase))
        }
    }

    // MARK: Properties

    /// The supported algorithm of this key, or ``AsymmetricCryptographyError/unsupportedAlgorithm(_:)``.
    func algorithm() throws -> any AsymmetricAlgorithm.Type {
        switch self {
        case let .openSSL(key): try key.algorithm()
        case .mlDSA44Ed25519: AsymmetricCryptography.Composite.MLDSA44Ed25519.self
        }
    }

    // MARK: Writing

    /// The public key as DER-encoded SubjectPublicKeyInfo.
    func publicKeyDER() throws -> Data {
        switch self {
        case let .openSSL(key): try key.publicKeyDER()
        case let .mlDSA44Ed25519(key): key.publicKeyDER()
        }
    }

    /// The private key as unencrypted DER-encoded PKCS#8.
    func privateKeyDER() throws -> Data {
        switch self {
        case let .openSSL(key): try key.privateKeyDER()
        case let .mlDSA44Ed25519(key): try key.privateKeyDER()
        }
    }

    /// The public key as PEM-encoded SubjectPublicKeyInfo.
    func publicKeyPEM() throws -> String {
        switch self {
        case let .openSSL(key): try key.publicKeyPEM()
        case let .mlDSA44Ed25519(key): try OpenSSLPEM.encode(key.publicKeyDER(), label: OpenSSLPEM.publicKeyLabel)
        }
    }

    /// The private key as PEM-encoded PKCS#8, encrypted with PBES2 and AES-256-CBC when `passphrase` is set.
    func pkcs8PrivateKeyPEM(passphrase: String?) throws -> String {
        switch self {
        case let .openSSL(key):
            return try key.pkcs8PrivateKeyPEM(passphrase: passphrase)
        case let .mlDSA44Ed25519(key):
            let der = try key.privateKeyDER()
            if let passphrase {
                return try OpenSSLPEM.encryptedPKCS8(privateKeyDER: der, passphrase: passphrase)
            }
            return try OpenSSLPEM.encode(der, label: OpenSSLPEM.privateKeyLabel)
        }
    }
}
