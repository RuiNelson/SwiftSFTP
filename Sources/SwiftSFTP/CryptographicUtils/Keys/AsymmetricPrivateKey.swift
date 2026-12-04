import Foundation

/// An asymmetric private key of any supported algorithm, with its public key.
///
/// Parsing checks that the key is consistent: that its private and public halves belong together, so ``publicKey`` is
/// the key that verifies its signatures. It applies no acceptance policy; for OpenSSH's, use ``validForSSHAuth``.
///
/// Two keys are equal when their DER representations are, which determine their algorithm and public key.
public struct PrivateKey: Sendable, Hashable, Codable {
    /// The key as unencrypted DER-encoded PKCS#8.
    public let derRepresentation: Data
    /// The key's algorithm, one of ``AsymmetricCryptography/allAlgorithms``.
    public let algorithm: any AsymmetricAlgorithm.Type
    /// The public key matching this private key.
    public let publicKey: PublicKey

    /// Whether OpenSSH accepts the key: see ``PublicKey/validForSSHAuth``, which this forwards to.
    public var validForSSHAuth: Bool {
        publicKey.validForSSHAuth
    }

    /// Creates a private key from unencrypted DER-encoded PKCS#8, or from an algorithm-specific DER key (PKCS#1 RSA,
    /// SEC 1 EC).
    public init(derRepresentation: Data) throws {
        try self.init(importing: KeyMaterial(privateKeyDER: derRepresentation))
    }

    /// Parses an OpenSSH, PKCS#8, or algorithm-specific PEM private key, decrypting it with `passphrase` when it is
    /// encrypted. A `nil` or empty passphrase only accepts unencrypted keys.
    ///
    /// Text before and after the key's `BEGIN` and `END` lines, such as a file name or comment, is ignored. An
    /// encrypted OpenSSH key may use any cipher `ssh-keygen -Z` writes: aes128/192/256-ctr, aes128/192/256-cbc,
    /// aes128/256-gcm@openssh.com, chacha20-poly1305@openssh.com, or 3des-cbc. OpenSSH keys whose bcrypt KDF asks for
    /// more than 1024 rounds are rejected with ``AsymmetricCryptographyError/unsupportedEncryption(_:)``, so a crafted
    /// file cannot stall decryption.
    public init(string: String, passphrase: String? = nil) throws {
        let passphrase = passphrase.flatMap { $0.isEmpty ? nil : $0 }
        let key: KeyMaterial = if string.contains(OpenSSHKeyCodec.privateKeyHeader) {
            try OpenSSHKeyCodec.decodePrivateKey(string, passphrase: passphrase)
        }
        else {
            try KeyMaterial(privateKeyPEM: string, passphrase: passphrase)
        }
        try self.init(importing: key)
    }

    public init(file: URL, passphrase: String? = nil) throws {
        precondition(file.isFileURL, "Not a file URL")
        let data = try Data(contentsOf: file, options: [.uncached])
        let string =
            String(data: data, encoding: .ascii) ??
            String(data: data, encoding: .utf8) ??
            String(data: data, encoding: .utf16) ??
            ""
        
        try self.init(string: string, passphrase: passphrase)
    }
    
    public init(derFile: URL) throws {
        precondition(derFile.isFileURL, "Not a file URL")
        let data = try Data(contentsOf: derFile, options: [.uncached])
        
        try self.init(derRepresentation: data)
    }

    /// Wraps a private key read from outside SwiftSFTP, after checking that it is a consistent key of a supported type.
    init(importing key: KeyMaterial) throws {
        let algorithm = try key.algorithm()
        switch key {
        case let .openSSL(openSSLKey):
            if algorithm == AsymmetricCryptography.RSA.self {
                // OpenSSL's full check also tests the primes for primality, which takes about 100 ms for a 4096-bit
                // key.
                try openSSLKey.checkRSAKeyPair()
            }
            else {
                try openSSLKey.checkKey()
            }
        case .mlDSA44Ed25519:
            // Its public key is derived from its private key, so the halves always belong together.
            break
        }
        try self.init(key: key, algorithm: algorithm)
    }

    /// Wraps `key`, which is already known to be a consistent key of `algorithm`, such as a freshly generated one.
    init(key: KeyMaterial, algorithm: any AsymmetricAlgorithm.Type) throws {
        self.algorithm = algorithm
        derRepresentation = try key.privateKeyDER()
        publicKey = try PublicKey(key: key, algorithm: algorithm)
    }

    /// Wraps `key`, which is already known to be a consistent key of `algorithm`, such as a freshly generated one.
    init(key: OpenSSLKey, algorithm: any AsymmetricAlgorithm.Type) throws {
        try self.init(key: .openSSL(key), algorithm: algorithm)
    }

    /// Encodes the key as text in `format`, encrypted with `passphrase` unless it is `nil` or empty.
    public func encode(format: PrivateKeyFormat, passphrase: String? = nil) throws -> String {
        let key = try KeyMaterial(privateKeyDER: derRepresentation)
        let passphrase = passphrase.flatMap { $0.isEmpty ? nil : $0 }
        switch format {
        case .openSSH:
            return try OpenSSHKeyCodec.encodePrivateKey(key, algorithm: algorithm, passphrase: passphrase)
        case .pem:
            guard algorithm == AsymmetricCryptography.RSA.self || algorithm is any ECDSAAlgorithm.Type,
                  case let .openSSL(openSSLKey) = key else {
                throw AsymmetricCryptographyError.unsupportedPrivateKeyFormat(format, algorithm)
            }
            return try openSSLKey.traditionalPrivateKeyPEM(passphrase: passphrase)
        case .pkcs8:
            return try key.pkcs8PrivateKeyPEM(passphrase: passphrase)
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        do {
            try self.init(derRepresentation: container.decode(Data.self))
        }
        catch let error as AsymmetricCryptographyError {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "\(error)")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(derRepresentation)
    }

    public static func == (lhs: PrivateKey, rhs: PrivateKey) -> Bool {
        lhs.derRepresentation == rhs.derRepresentation
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(derRepresentation)
    }
}

extension PrivateKey: LosslessStringConvertible {
    public init?(_ description: String) {
        try? self.init(string: description)
    }

    public var description: String {
        if let pkcs8 = try? self.encode(format: .pkcs8) {
            return pkcs8
        }
        else {
            for format in PrivateKeyFormat.allCases {
                if let anotherFormat = try? self.encode(format: format) {
                    return anotherFormat
                }
            }
            
            fatalError("Private key invalid: could not be encoded in any format.")
        }
    }
}
