import Foundation

/// An asymmetric public key of any supported algorithm.
///
/// Parsing checks that the key is valid for its algorithm, for example that an EC point lies on its curve and is not
/// the point at infinity. It applies no acceptance policy, such as OpenSSH's minimum RSA modulus size: use
/// ``validForSSHAuth`` for that.
///
/// Two keys are equal when their DER representations are, which determine their algorithm.
public struct PublicKey: Sendable, Hashable, Codable {
    /// The key as DER-encoded SubjectPublicKeyInfo.
    public let derRepresentation: Data
    /// The key's algorithm, one of ``AsymmetricCryptography/allAlgorithms``.
    public let algorithm: any AsymmetricAlgorithm.Type

    /// RSA modulus sizes OpenSSH accepts, in bits (its `SSH_RSA_MINIMUM_MODULUS_SIZE` and `SSHBUF_MAX_BIGNUM`).
    private static let sshRSAModulusBits = 1024 ... 16384

    /// Whether OpenSSH accepts the key, for user authentication and host keys alike: an algorithm SSH defines (Ed25519,
    /// ECDSA over P-256 / P-384 / P-521, RSA, or ML-DSA-44 + Ed25519; see ``AsymmetricAlgorithm/canBeUsedForSSHAuth``),
    /// and, for RSA, a modulus of 1024 to 16384 bits and a public exponent above 1.
    public var validForSSHAuth: Bool {
        guard algorithm == AsymmetricCryptography.RSA.self else { return algorithm.canBeUsedForSSHAuth }
        guard let key = try? openSSLKey(), let exponent = try? key.rsaPublicComponents().publicExponent else {
            return false
        }
        // The exponent is big-endian without leading zeros, so it is above 1 unless it is empty, 0 or 1.
        return Self.sshRSAModulusBits.contains(key.bits) && (exponent.count > 1 || (exponent.first ?? 0) > 1)
    }

    /// Creates a public key from DER-encoded SubjectPublicKeyInfo.
    public init(derRepresentation: Data) throws {
        try self.init(importing: KeyMaterial(publicKeyDER: derRepresentation))
    }

    /// Parses a PEM `PUBLIC KEY` or a one-line OpenSSH public key (`type base64 [comment]`, without the options an
    /// `authorized_keys` line may start with).
    public init(string: String) throws {
        if string.contains("-----BEGIN") {
            try self.init(importing: KeyMaterial(publicKeyPEM: string))
        }
        else {
            try self.init(importing: OpenSSHKeyCodec.decodePublicKey(string))
        }
    }

    /// Reads a PEM `PUBLIC KEY` or one-line OpenSSH public key file, such as an `id_ed25519.pub`.
    public init(file: URL) throws {
        precondition(file.isFileURL, "Not a file URL")
        let data = try Data(contentsOf: file, options: [.uncached])
        let string =
            String(data: data, encoding: .ascii) ??
            String(data: data, encoding: .utf8) ??
            String(data: data, encoding: .utf16) ??
            ""

        try self.init(string: string)
    }

    /// Reads a DER-encoded SubjectPublicKeyInfo file.
    public init(derFile: URL) throws {
        precondition(derFile.isFileURL, "Not a file URL")
        let data = try Data(contentsOf: derFile, options: [.uncached])

        try self.init(derRepresentation: data)
    }

    /// Wraps a public key read from outside SwiftSFTP, after checking that it is a valid key of a supported type.
    init(importing key: KeyMaterial) throws {
        let algorithm = try key.algorithm()
        switch key {
        case let .openSSL(openSSLKey):
            // OpenSSL's RSA check enforces SP 800-56B, which rejects the small public exponents (such as 3 or 35) that
            // valid older keys use, so RSA keys are only checked for structure, which importing them already did.
            if algorithm != AsymmetricCryptography.RSA.self {
                try openSSLKey.checkPublicKey()
            }
        case .mlDSA44Ed25519:
            // Creating it checked both components.
            break
        }
        try self.init(key: key, algorithm: algorithm)
    }

    /// Wraps the public half of `key`, which is already known to be a valid key of `algorithm`.
    init(key: KeyMaterial, algorithm: any AsymmetricAlgorithm.Type) throws {
        self.algorithm = algorithm
        derRepresentation = try key.publicKeyDER()
    }

    /// Encodes the key as text in `format`.
    public func encode(format: PublicKeyFormat) throws -> String {
        let key = try KeyMaterial(publicKeyDER: derRepresentation)
        switch format {
        case .openSSH:
            return try OpenSSHKeyCodec.encodePublicKey(key, algorithm: algorithm)
        case .pem:
            return try key.publicKeyPEM()
        }
    }

    /// A fresh OpenSSL copy of the key, for operations that need one; composite keys have none.
    func openSSLKey() throws -> OpenSSLKey {
        try OpenSSLKey(publicKeyDER: derRepresentation)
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

    public static func == (lhs: PublicKey, rhs: PublicKey) -> Bool {
        lhs.derRepresentation == rhs.derRepresentation
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(derRepresentation)
    }
}

extension PublicKey: LosslessStringConvertible {
    /// Parses `description` as ``init(string:)`` does, or returns `nil` when it is not a valid public key.
    public init?(_ description: String) {
        try? self.init(string: description)
    }

    /// The key as a one-line OpenSSH public key, or as PEM for algorithms OpenSSH does not define.
    public var description: String {
        if let openSSH = try? self.encode(format: .openSSH) {
            return openSSH
        }
        else {
            for format in PublicKeyFormat.allCases {
                if let anotherFormat = try? self.encode(format: format) {
                    return anotherFormat
                }
            }

            fatalError("Public key invalid: could not be encoded in any format.")
        }
    }
}
