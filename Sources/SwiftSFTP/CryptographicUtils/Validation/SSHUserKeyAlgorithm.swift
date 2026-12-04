import Foundation

/// User authentication private-key algorithm families supported by SwiftSFTP.
///
/// Values map to SSH public-key / signature algorithm names as they appear in
/// `server-sig-algs` and OpenSSH key type strings.
public enum SSHUserKeyAlgorithm: String, Sendable, Equatable, CaseIterable, Codable {
    case rsa
    case ecdsaP256
    case ecdsaP384
    case ecdsaP521
    case ed25519
    case mldsa44Ed25519

    /// Signature algorithm names this key material can produce (as listed in `server-sig-algs`).
    ///
    /// Order reflects typical client preference within the family (stronger / newer first).
    public var signatureAlgorithms: [String] {
        switch self {
        case .rsa:
            ["rsa-sha2-512", "rsa-sha2-256", "ssh-rsa"]
        case .ecdsaP256:
            ["ecdsa-sha2-nistp256"]
        case .ecdsaP384:
            ["ecdsa-sha2-nistp384"]
        case .ecdsaP521:
            ["ecdsa-sha2-nistp521"]
        case .ed25519:
            ["ssh-ed25519"]
        case .mldsa44Ed25519:
            ["ssh-mldsa44-ed25519"]
        }
    }

    /// Default client preference when the server does not advertise `server-sig-algs`.
    ///
    /// The post-quantum ML-DSA-44 + Ed25519 composite first, then modern OpenSSH's defaults: Ed25519, ECDSA by curve
    /// size, and RSA-SHA2.
    public static let defaultSignaturePreference: [String] = [
        "ssh-mldsa44-ed25519",
        "ssh-ed25519",
        "ecdsa-sha2-nistp256",
        "ecdsa-sha2-nistp384",
        "ecdsa-sha2-nistp521",
        "rsa-sha2-512",
        "rsa-sha2-256",
        "ssh-rsa",
    ]

    /// Detects the algorithm family of a private key SSH can authenticate with.
    ///
    /// - Parameters:
    ///   - representation: OpenSSH, PKCS#8, or algorithm-specific PEM private key text.
    ///   - passphrase: Passphrase for encrypted keys, or `nil` when the key is unencrypted.
    /// - Returns: The algorithm family, or `nil` when the key cannot be parsed (invalid material or wrong passphrase)
    /// or OpenSSH would not use it (an algorithm SSH does not define, or an RSA modulus outside 1024…16384 bits; see
    /// ``PublicKey/validForSSHAuth``).
    public static func detect(from representation: String, passphrase: String? = nil) -> SSHUserKeyAlgorithm? {
        guard let key = try? PrivateKey(string: representation, passphrase: passphrase) else { return nil }
        return SSHUserKeyAlgorithm(privateKey: key)
    }

    /// The algorithm family of `privateKey`, or `nil` when OpenSSH would not use it (an algorithm SSH does not define,
    /// or an RSA modulus outside 1024…16384 bits; see ``PublicKey/validForSSHAuth``).
    public init?(privateKey: PrivateKey) {
        guard privateKey.validForSSHAuth else { return nil }
        self.init(algorithm: privateKey.algorithm)
    }

    /// The SSH user key family of `algorithm`, or `nil` when SSH user authentication does not support it.
    init?(algorithm: any AsymmetricAlgorithm.Type) {
        guard let family = Self.allCases.first(where: { $0.algorithm == algorithm }) else { return nil }
        self = family
    }

    /// The algorithm of the keys in this family.
    var algorithm: any AsymmetricAlgorithm.Type {
        switch self {
        case .rsa: AsymmetricCryptography.RSA.self
        case .ecdsaP256: AsymmetricCryptography.ECDSA.P256.self
        case .ecdsaP384: AsymmetricCryptography.ECDSA.P384.self
        case .ecdsaP521: AsymmetricCryptography.ECDSA.P521.self
        case .ed25519: AsymmetricCryptography.EdDSA.Ed25519.self
        case .mldsa44Ed25519: AsymmetricCryptography.Composite.MLDSA44Ed25519.self
        }
    }

    /// Best (lowest) index in `preference` that this algorithm can satisfy, or `nil` if none.
    public func preferenceIndex(in preference: [String]) -> Int? {
        var best: Int?
        for name in signatureAlgorithms {
            if let index = preference.firstIndex(of: name) {
                best = best.map { min($0, index) } ?? index
            }
        }
        return best
    }
}
