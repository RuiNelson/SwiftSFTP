import Foundation

/// Errors thrown by ``AsymmetricCryptography`` key generation, import, and export.
public enum AsymmetricCryptographyError: Error, Equatable, Sendable, CustomStringConvertible {
    /// The key's algorithm is not one of ``AsymmetricCryptography/allAlgorithms``, or the linked OpenSSL lacks it;
    /// carries the algorithm's OpenSSL or OpenSSH name (for example `X25519` or `ssh-dss`).
    case unsupportedAlgorithm(String)
    /// Keys of the algorithm cannot be encoded as this private key format.
    case unsupportedPrivateKeyFormat(PrivateKeyFormat, any AsymmetricAlgorithm.Type)
    /// Keys of the algorithm cannot be encoded as this public key format.
    case unsupportedPublicKeyFormat(PublicKeyFormat, any AsymmetricAlgorithm.Type)
    /// The key is not of the algorithm the operation requires.
    case algorithmMismatch(expected: any AsymmetricAlgorithm.Type, actual: any AsymmetricAlgorithm.Type)
    /// The requested key size is out of range.
    case invalidKeySize(Int)
    /// The input is not a well-formed, valid key.
    case invalidKeyData
    /// The key is encrypted and no passphrase was given.
    case passphraseRequired
    /// The key could not be decrypted with the given passphrase.
    case incorrectPassphrase
    /// The OpenSSH key is encrypted with a cipher or KDF SwiftSFTP does not support, or asks for more bcrypt rounds
    /// than the 1024 SwiftSFTP runs; carries a description.
    case unsupportedEncryption(String)
    /// The ML-DSA private key holds only its expanded form, without the seed a composite key needs.
    case seedUnavailable
    /// OpenSSL failed unexpectedly; carries its error queue.
    case openSSLFailure(String)

    public var description: String {
        switch self {
        case let .unsupportedAlgorithm(name):
            "Unsupported key algorithm: \(name)"
        case let .unsupportedPrivateKeyFormat(format, algorithm):
            "\(algorithm.displayName) private keys cannot be encoded as \(format)"
        case let .unsupportedPublicKeyFormat(format, algorithm):
            "\(algorithm.displayName) public keys cannot be encoded as \(format)"
        case let .algorithmMismatch(expected, actual):
            "Expected algorithm \(expected.displayName), got \(actual.displayName)"
        case let .invalidKeySize(bits):
            "Invalid key size: \(bits) bits"
        case .invalidKeyData:
            "Invalid key data"
        case .passphraseRequired:
            "The key is encrypted; a passphrase is required"
        case .incorrectPassphrase:
            "Incorrect passphrase"
        case let .unsupportedEncryption(name):
            "Unsupported key encryption: \(name)"
        case .seedUnavailable:
            "The ML-DSA private key does not include its seed"
        case let .openSSLFailure(message):
            "OpenSSL failure: \(message)"
        }
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        switch (lhs, rhs) {
        case let (.unsupportedAlgorithm(lhs), .unsupportedAlgorithm(rhs)):
            lhs == rhs
        case let (
            .unsupportedPrivateKeyFormat(lhsFormat, lhsAlgorithm),
            .unsupportedPrivateKeyFormat(rhsFormat, rhsAlgorithm)
        ):
            lhsFormat == rhsFormat && lhsAlgorithm == rhsAlgorithm
        case let (
            .unsupportedPublicKeyFormat(lhsFormat, lhsAlgorithm),
            .unsupportedPublicKeyFormat(rhsFormat, rhsAlgorithm)
        ):
            lhsFormat == rhsFormat && lhsAlgorithm == rhsAlgorithm
        case let (.algorithmMismatch(lhsExpected, lhsActual), .algorithmMismatch(rhsExpected, rhsActual)):
            lhsExpected == rhsExpected && lhsActual == rhsActual
        case let (.invalidKeySize(lhs), .invalidKeySize(rhs)):
            lhs == rhs
        case (.invalidKeyData, .invalidKeyData), (.passphraseRequired, .passphraseRequired),
             (.incorrectPassphrase, .incorrectPassphrase), (.seedUnavailable, .seedUnavailable):
            true
        case let (.unsupportedEncryption(lhs), .unsupportedEncryption(rhs)):
            lhs == rhs
        case let (.openSSLFailure(lhs), .openSSLFailure(rhs)):
            lhs == rhs
        default:
            false
        }
    }
}
