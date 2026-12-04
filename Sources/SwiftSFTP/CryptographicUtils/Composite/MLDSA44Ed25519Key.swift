import Foundation

/// An ML-DSA-44 + Ed25519 composite key (RFC 10073 `id-MLDSA44-Ed25519-SHA512`; OpenSSH `ssh-mldsa44-ed25519`).
///
/// OpenSSL has no composite key type, so the key is held as the bytes both formats share: the public key is the
/// ML-DSA-44 public key followed by the Ed25519 public key, and the private key is the 32-byte ML-DSA-44 seed followed
/// by the 32-byte Ed25519 private key. OpenSSL expands the private key into its components, which gives the public key;
/// the private and public halves therefore always belong together.
struct MLDSA44Ed25519Key {
    /// Byte count of an ML-DSA-44 public key.
    static let mlDSAPublicKeyLength = 1312
    /// Byte count of an ML-DSA seed.
    static let mlDSASeedLength = 32
    /// Byte count of an Ed25519 public or private key.
    static let ed25519KeyLength = 32
    /// Byte count of the composite public key.
    static let publicKeyLength = mlDSAPublicKeyLength + ed25519KeyLength
    /// Byte count of the composite private key.
    static let privateKeyLength = mlDSASeedLength + ed25519KeyLength

    /// Contents of the `id-MLDSA44-Ed25519-SHA512` OID, 1.3.6.1.5.5.7.6.39.
    static let oid = Data([0x2B, 0x06, 0x01, 0x05, 0x05, 0x07, 0x06, 0x27])

    /// The ML-DSA-44 public key followed by the Ed25519 public key.
    let publicKey: Data
    /// The ML-DSA-44 seed followed by the Ed25519 private key, or `nil` for a public key.
    let privateKey: Data?

    /// Whether the linked OpenSSL implements both components.
    static var isAvailable: Bool {
        OpenSSLKey.isAvailable(AsymmetricCryptography.MLDSA.MLDSA44.self)
            && OpenSSLKey.isAvailable(AsymmetricCryptography.EdDSA.Ed25519.self)
    }

    /// Creates a public key from its raw bytes, after checking that both components are valid keys.
    init(publicKey: Data) throws {
        let (mlDSA, ed25519) = try Self.publicComponents(publicKey)
        try mlDSA.checkPublicKey()
        try ed25519.checkPublicKey()
        self.publicKey = Data(publicKey)
        privateKey = nil
    }

    /// Creates a private key from its raw bytes, deriving its public key.
    init(privateKey: Data) throws {
        let (mlDSA, ed25519) = try Self.privateComponents(privateKey)
        let mlDSAPublicKey = try mlDSA.rawPublicKey()
        let ed25519PublicKey = try ed25519.rawPublicKey()
        guard mlDSAPublicKey.count == Self.mlDSAPublicKeyLength, ed25519PublicKey.count == Self.ed25519KeyLength else {
            throw AsymmetricCryptographyError.invalidKeyData
        }
        publicKey = mlDSAPublicKey + ed25519PublicKey
        self.privateKey = Data(privateKey)
    }

    /// The key's components as OpenSSL keys: private keys for a private key, public keys otherwise.
    func components() throws -> (mlDSA: OpenSSLKey, ed25519: OpenSSLKey) {
        if let privateKey {
            return try Self.privateComponents(privateKey)
        }
        return try Self.publicComponents(publicKey)
    }

    /// The ML-DSA-44 and Ed25519 public keys a composite public key holds.
    private static func publicComponents(_ publicKey: Data) throws -> (mlDSA: OpenSSLKey, ed25519: OpenSSLKey) {
        guard publicKey.count == publicKeyLength else { throw AsymmetricCryptographyError.invalidKeyData }
        return try (
            OpenSSLKey(
                rawPublicKey: publicKey.prefix(mlDSAPublicKeyLength),
                algorithm: AsymmetricCryptography.MLDSA.MLDSA44.self
            ),
            OpenSSLKey(
                rawPublicKey: publicKey.suffix(ed25519KeyLength),
                algorithm: AsymmetricCryptography.EdDSA.Ed25519.self
            )
        )
    }

    /// The ML-DSA-44 and Ed25519 private keys a composite private key expands into.
    private static func privateComponents(_ privateKey: Data) throws -> (mlDSA: OpenSSLKey, ed25519: OpenSSLKey) {
        guard privateKey.count == privateKeyLength else { throw AsymmetricCryptographyError.invalidKeyData }
        return try (
            OpenSSLKey(
                mlDSASeed: privateKey.prefix(mlDSASeedLength),
                algorithm: AsymmetricCryptography.MLDSA.MLDSA44.self
            ),
            OpenSSLKey(
                rawPrivateKey: privateKey.suffix(ed25519KeyLength),
                algorithm: AsymmetricCryptography.EdDSA.Ed25519.self
            )
        )
    }

    /// Generates a new random key.
    static func generate() throws -> MLDSA44Ed25519Key {
        guard isAvailable else {
            throw AsymmetricCryptographyError.unsupportedAlgorithm(
                AsymmetricCryptography.Composite.MLDSA44Ed25519.displayName
            )
        }
        var generator = SystemRandomNumberGenerator()
        var bytes = (0 ..< privateKeyLength).map { _ in UInt8.random(in: .min ... .max, using: &generator) }
        defer { OpenSSLSecureMemory.clear(&bytes) }
        return try MLDSA44Ed25519Key(privateKey: Data(bytes))
    }
}

// MARK: - DER

extension MLDSA44Ed25519Key {
    /// The AlgorithmIdentifier of composite keys, whose parameters RFC 10073 requires to be absent.
    private static var algorithmIdentifier: Data {
        DERWriter.element(tag: DERTag.sequence, DERWriter.element(tag: DERTag.objectIdentifier, oid))
    }

    /// Context-specific tag of the optional `attributes` field of PKCS#8 (`[0] IMPLICIT`, constructed).
    private static let attributesTag: UInt8 = 0xA0
    /// Context-specific tag of the optional `publicKey` field of OneAsymmetricKey (`[1] IMPLICIT BIT STRING`).
    private static let publicKeyTag: UInt8 = 0x81

    /// Parses DER-encoded SubjectPublicKeyInfo.
    init(publicKeyDER der: Data) throws {
        var outer = DERReader(der)
        guard let info = outer.read(tag: DERTag.sequence), outer.isAtEnd else {
            throw AsymmetricCryptographyError.invalidKeyData
        }
        var reader = DERReader(info)
        guard let algorithm = reader.read(tag: DERTag.sequence), Self.isAlgorithmIdentifier(algorithm),
              let bits = reader.read(tag: DERTag.bitString), reader.isAtEnd,
              bits.first == 0 else { throw AsymmetricCryptographyError.invalidKeyData }
        try self.init(publicKey: bits.dropFirst())
    }

    /// Parses unencrypted DER-encoded PKCS#8 (OneAsymmetricKey version 1 or 2).
    ///
    /// A public key the encoding carries must be the one the private key gives.
    init(privateKeyDER der: Data) throws {
        var outer = DERReader(der)
        guard let info = outer.read(tag: DERTag.sequence), outer.isAtEnd else {
            throw AsymmetricCryptographyError.invalidKeyData
        }
        var reader = DERReader(info)
        guard let version = reader.read(tag: DERTag.integer), version == Data([0]) || version == Data([1]),
              let algorithm = reader.read(tag: DERTag.sequence), Self.isAlgorithmIdentifier(algorithm),
              let privateKey = reader.read(tag: DERTag.octetString) else {
            throw AsymmetricCryptographyError.invalidKeyData
        }
        if reader.nextTag == Self.attributesTag {
            _ = reader.read(tag: Self.attributesTag)
        }
        var publicKey: Data?
        if reader.nextTag == Self.publicKeyTag {
            // Only version 2 carries a public key.
            guard version == Data([1]), let bits = reader.read(tag: Self.publicKeyTag), bits.first == 0 else {
                throw AsymmetricCryptographyError.invalidKeyData
            }
            publicKey = bits.dropFirst()
        }
        guard reader.isAtEnd else { throw AsymmetricCryptographyError.invalidKeyData }

        try self.init(privateKey: privateKey)
        if let publicKey, publicKey != self.publicKey {
            throw AsymmetricCryptographyError.invalidKeyData
        }
    }

    /// The key as DER-encoded SubjectPublicKeyInfo.
    func publicKeyDER() -> Data {
        let bits = DERWriter.element(tag: DERTag.bitString, Data([0]) + publicKey)
        return DERWriter.element(tag: DERTag.sequence, Self.algorithmIdentifier + bits)
    }

    /// The private key as unencrypted DER-encoded PKCS#8 (version 1, without the public key).
    func privateKeyDER() throws -> Data {
        guard let privateKey else { throw AsymmetricCryptographyError.invalidKeyData }
        let version = DERWriter.element(tag: DERTag.integer, Data([0]))
        let key = DERWriter.element(tag: DERTag.octetString, privateKey)
        return DERWriter.element(tag: DERTag.sequence, version + Self.algorithmIdentifier + key)
    }

    /// Whether `algorithmIdentifier` names composite keys, with no parameters.
    private static func isAlgorithmIdentifier(_ algorithmIdentifier: Data) -> Bool {
        var reader = DERReader(algorithmIdentifier)
        return reader.read(tag: DERTag.objectIdentifier) == oid && reader.isAtEnd
    }
}
