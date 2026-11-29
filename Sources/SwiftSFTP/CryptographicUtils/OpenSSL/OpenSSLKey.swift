import Foundation
import OpenSSLCrypto

/// An owned OpenSSL `EVP_PKEY`, freed with the wrapper.
///
/// Instances are short-lived and never shared: ``PublicKey`` and ``PrivateKey`` keep keys as DER and rebuild an
/// `OpenSSLKey` per operation, so mutating calls (such as choosing the EC point format) cannot leak between callers.
///
/// Encoding lives in `OpenSSLKey+Encoding.swift`, and the key components OpenSSH formats need in
/// `OpenSSLKey+Components.swift`.
final class OpenSSLKey {
    let pointer: OpaquePointer

    init(taking pointer: OpaquePointer) {
        self.pointer = pointer
    }

    deinit {
        EVP_PKEY_free(pointer)
    }
}

// MARK: - OpenSSL names

private typealias Algorithms = AsymmetricCryptography

extension AsymmetricAlgorithm {
    /// The OpenSSL key management name for keys of this algorithm, or `nil` for an algorithm defined outside SwiftSFTP.
    static var openSSLName: String? {
        switch self {
        case is Algorithms.EdDSA.Ed25519.Type: "ED25519"
        case is Algorithms.EdDSA.Ed448.Type: "ED448"
        case is any ECDSAAlgorithm.Type: "EC"
        case is Algorithms.RSA.Type: "RSA"
        case is Algorithms.MLDSA.MLDSA44.Type: "ML-DSA-44"
        case is Algorithms.MLDSA.MLDSA65.Type: "ML-DSA-65"
        case is Algorithms.MLDSA.MLDSA87.Type: "ML-DSA-87"
        case is Algorithms.SLHDSA.SHA2_128s.Type: "SLH-DSA-SHA2-128s"
        case is Algorithms.SLHDSA.SHA2_128f.Type: "SLH-DSA-SHA2-128f"
        case is Algorithms.SLHDSA.SHA2_192s.Type: "SLH-DSA-SHA2-192s"
        case is Algorithms.SLHDSA.SHA2_192f.Type: "SLH-DSA-SHA2-192f"
        case is Algorithms.SLHDSA.SHA2_256s.Type: "SLH-DSA-SHA2-256s"
        case is Algorithms.SLHDSA.SHA2_256f.Type: "SLH-DSA-SHA2-256f"
        case is Algorithms.SLHDSA.SHAKE_128s.Type: "SLH-DSA-SHAKE-128s"
        case is Algorithms.SLHDSA.SHAKE_128f.Type: "SLH-DSA-SHAKE-128f"
        case is Algorithms.SLHDSA.SHAKE_192s.Type: "SLH-DSA-SHAKE-192s"
        case is Algorithms.SLHDSA.SHAKE_192f.Type: "SLH-DSA-SHAKE-192f"
        case is Algorithms.SLHDSA.SHAKE_256s.Type: "SLH-DSA-SHAKE-256s"
        case is Algorithms.SLHDSA.SHAKE_256f.Type: "SLH-DSA-SHAKE-256f"
        default: nil
        }
    }

    /// ``openSSLName``, or ``AsymmetricCryptographyError/unsupportedAlgorithm(_:)`` for an algorithm defined outside
    /// SwiftSFTP.
    static func requireOpenSSLName() throws -> String {
        guard let openSSLName else { throw AsymmetricCryptographyError.unsupportedAlgorithm(displayName) }
        return openSSLName
    }
}

extension AsymmetricCryptography.ECDSA.P256 {
    static let openSSLGroupName = "P-256"
}

extension AsymmetricCryptography.ECDSA.P384 {
    static let openSSLGroupName = "P-384"
}

extension AsymmetricCryptography.ECDSA.P521 {
    static let openSSLGroupName = "P-521"
}

extension ECDSAAlgorithm {
    /// The curve's OpenSSL NID.
    static var curveNID: Int32 {
        EC_curve_nist2nid(openSSLGroupName)
    }
}

// MARK: - Generation

extension OpenSSLKey {
    /// Generates a new key of `algorithm`; `rsaBits` sets the RSA modulus size and is ignored for other algorithms.
    static func generate(
        _ algorithm: any AsymmetricAlgorithm.Type,
        rsaBits: Int = AsymmetricCryptography.RSA.defaultBits
    ) throws -> OpenSSLKey {
        guard let context = keyGenerationContext(for: algorithm) else {
            throw AsymmetricCryptographyError.unsupportedAlgorithm(algorithm.openSSLName ?? algorithm.displayName)
        }
        defer { EVP_PKEY_CTX_free(context) }

        if let curve = algorithm as? any ECDSAAlgorithm.Type {
            try OpenSSLErrorQueue.check(EVP_PKEY_CTX_set_group_name(context, curve.openSSLGroupName))
        }
        if algorithm == AsymmetricCryptography.RSA.self {
            try OpenSSLErrorQueue.check(EVP_PKEY_CTX_set_rsa_keygen_bits(context, Int32(rsaBits)))
        }

        var key: OpaquePointer?
        guard EVP_PKEY_generate(context, &key) == 1, let key else { throw OpenSSLErrorQueue.failure() }
        return .init(taking: key)
    }

    /// Whether the linked OpenSSL implements key generation for `algorithm`.
    static func isAvailable(_ algorithm: any AsymmetricAlgorithm.Type) -> Bool {
        guard let context = keyGenerationContext(for: algorithm) else { return false }
        EVP_PKEY_CTX_free(context)
        return true
    }

    /// A key generation context for `algorithm`, or `nil` when the linked OpenSSL lacks the algorithm; the caller owns
    /// it.
    private static func keyGenerationContext(for algorithm: any AsymmetricAlgorithm.Type) -> OpaquePointer? {
        guard let name = algorithm.openSSLName else { return nil }
        guard let context = EVP_PKEY_CTX_new_from_name(nil, name, nil) else {
            ERR_clear_error()
            return nil
        }
        guard EVP_PKEY_keygen_init(context) == 1 else {
            EVP_PKEY_CTX_free(context)
            ERR_clear_error()
            return nil
        }
        return context
    }
}

// MARK: - Classification

extension OpenSSLKey {
    /// The supported algorithm of this key, or ``AsymmetricCryptographyError/unsupportedAlgorithm(_:)``.
    func algorithm() throws -> any AsymmetricAlgorithm.Type {
        if EVP_PKEY_is_a(pointer, "EC") == 1 {
            let nid = curveNID()
            if let algorithm = AsymmetricCryptography.allAlgorithms.first(where: {
                ($0 as? any ECDSAAlgorithm.Type)?.curveNID == nid
            }) {
                return algorithm
            }
            throw AsymmetricCryptographyError.unsupportedAlgorithm("EC (\(curveName() ?? "unknown curve"))")
        }
        // EC keys returned above, so the ECDSA algorithms, which OpenSSL names "EC", match nothing here.
        if let algorithm = AsymmetricCryptography.allAlgorithms.first(where: { algorithm in
            guard let name = algorithm.openSSLName else { return false }
            return EVP_PKEY_is_a(pointer, name) == 1
        }) {
            return algorithm
        }
        let name = EVP_PKEY_get0_type_name(pointer).map { String(cString: $0) } ?? "unknown"
        throw AsymmetricCryptographyError.unsupportedAlgorithm(name)
    }

    /// The key's size in bits, as OpenSSL defines it (the modulus size for RSA).
    var bits: Int {
        Int(EVP_PKEY_get_bits(pointer))
    }

    /// The OpenSSL group name of an EC key (for example `prime256v1`).
    private func curveName() -> String? {
        var buffer = [CChar](repeating: 0, count: 80)
        var length = 0
        guard EVP_PKEY_get_utf8_string_param(pointer, OSSL_PKEY_PARAM_GROUP_NAME, &buffer, buffer.count, &length) == 1 else {
            ERR_clear_error()
            return nil
        }
        return String(decoding: buffer.prefix(length).map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    /// The NID of an EC key's named curve, or `NID_undef`.
    private func curveNID() -> Int32 {
        guard let name = curveName() else { return NID_undef }
        let nid = OBJ_sn2nid(name)
        return nid != NID_undef ? nid : EC_curve_nist2nid(name)
    }
}

// MARK: - Checks

extension OpenSSLKey {
    /// Throws ``AsymmetricCryptographyError/invalidKeyData`` unless OpenSSL accepts the public key, for example an EC
    /// point on its curve and not at infinity, or a DSA public value in its subgroup.
    func checkPublicKey() throws {
        try runCheck(EVP_PKEY_public_check)
    }

    /// Throws ``AsymmetricCryptographyError/invalidKeyData`` unless OpenSSL accepts the whole key: a valid public key,
    /// a private key in range, and halves that belong together.
    func checkKey() throws {
        try runCheck(EVP_PKEY_check)
    }

    /// Throws ``AsymmetricCryptographyError/invalidKeyData`` unless the RSA private key belongs to its public key: n =
    /// p·q, and e·d ≡ 1 modulo both p − 1 and q − 1.
    ///
    /// This is OpenSSL's RSA key check without its primality tests, which take about 100 ms for a 4096-bit key, and
    /// without its SP 800-56B public key policy, which rejects valid keys with small public exponents. Keys with more
    /// than two primes fall back to OpenSSL's pairwise check.
    func checkRSAKeyPair() throws {
        if (try? bigNumber(RSAParameterName.factor3)) != nil {
            return try runCheck(EVP_PKEY_pairwise_check)
        }
        do {
            let n = try bigNumber(OSSL_PKEY_PARAM_RSA_N)
            let e = try bigNumber(OSSL_PKEY_PARAM_RSA_E)
            let d = try bigNumber(OSSL_PKEY_PARAM_RSA_D)
            let p = try bigNumber(RSAParameterName.factor1)
            let q = try bigNumber(RSAParameterName.factor2)
            guard try p.multiplied(by: q) == n else { throw AsymmetricCryptographyError.invalidKeyData }
            let ed = try e.multiplied(by: d)
            for prime in [p, q] {
                guard try ed.remainder(dividingBy: prime.decremented()).isOne else {
                    throw AsymmetricCryptographyError.invalidKeyData
                }
            }
        }
        catch {
            ERR_clear_error()
            throw AsymmetricCryptographyError.invalidKeyData
        }
    }

    /// Runs an `EVP_PKEY_*_check` function on the key.
    private func runCheck(_ check: (OpaquePointer?) -> Int32) throws {
        guard let context = EVP_PKEY_CTX_new_from_pkey(nil, pointer, nil) else { throw OpenSSLErrorQueue.failure() }
        defer { EVP_PKEY_CTX_free(context) }
        guard check(context) == 1 else { throw OpenSSLErrorQueue.invalidKeyData() }
    }

    /// An integer parameter of the key (for example `OSSL_PKEY_PARAM_RSA_N`).
    func bigNumber(_ name: String) throws -> BigNumber {
        var number: OpaquePointer?
        guard EVP_PKEY_get_bn_param(pointer, name, &number) == 1, let number else {
            throw OpenSSLErrorQueue.failure()
        }
        return .init(taking: number)
    }
}
