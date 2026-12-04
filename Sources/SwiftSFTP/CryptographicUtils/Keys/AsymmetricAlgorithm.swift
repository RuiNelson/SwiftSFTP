// MARK: - Algorithms

/// An asymmetric signature algorithm whose keys SwiftSFTP can generate, import, and export.
///
/// A key's algorithm is one of these types, as ``PrivateKey/algorithm`` and ``PublicKey/algorithm`` report it:
///
/// ```swift
/// if key.algorithm == AsymmetricCryptography.EdDSA.Ed25519.self { … }
/// ```
public protocol AsymmetricAlgorithm: Sendable {
    static var displayName: String { get }
    
    /// Generates a new random key pair.
    static func generateKeyPair() throws -> AsymmetricKeyPair

    /// Returns the key pair for `privateKey`, which must be of this algorithm.
    static func derivePublicKey(from privateKey: PrivateKey) throws -> AsymmetricKeyPair

    /// The OpenSSH key type name (for example `ssh-ed25519`), or `nil` when OpenSSH does not define keys of this
    /// algorithm.
    static var openSSHName: String? { get }

    /// Whether SSH authenticates with keys of this algorithm, as user keys and host keys alike.
    ///
    /// A key of such an algorithm can still be refused, as an RSA key with a small modulus is; see
    /// ``PublicKey/validForSSHAuth``.
    static var canBeUsedForSSHAuth: Bool { get }

    /// Whether the linked OpenSSL can generate and parse keys of this algorithm.
    ///
    /// Every algorithm is available with the OpenSSL SwiftSFTP compiles. ML-DSA (composite ML-DSA-44 + Ed25519
    /// included) and SLH-DSA need OpenSSL 3.5 or later, which a system OpenSSL on Linux may not provide.
    static var isAvailable: Bool { get }
}

public extension AsymmetricAlgorithm {
    static func generateKeyPair() throws -> AsymmetricKeyPair {
        try AsymmetricKeyPair(privateKey: PrivateKey(key: OpenSSLKey.generate(self), algorithm: self))
    }

    static func derivePublicKey(from privateKey: PrivateKey) throws -> AsymmetricKeyPair {
        guard privateKey.algorithm == self else {
            throw AsymmetricCryptographyError.algorithmMismatch(expected: self, actual: privateKey.algorithm)
        }
        return .init(privateKey: privateKey)
    }

    /// `nil`: OpenSSH defines no keys of this algorithm.
    static var openSSHName: String? {
        nil
    }

    /// Whether OpenSSH defines keys of this algorithm, which is when it has an ``openSSHName``.
    static var canBeUsedForSSHAuth: Bool {
        openSSHName != nil
    }

    static var isAvailable: Bool {
        OpenSSLKey.isAvailable(self)
    }
}
