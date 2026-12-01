@testable import SwiftSFTP
import Testing

private typealias AC = AsymmetricCryptography

@Suite("Key Validation")
struct KeyValidationTests {
    private typealias Data = KeyValidationTestData

    /// The algorithm of the private key in `string`, or `nil` when it does not parse.
    private static func privateAlgorithm(
        _ string: String,
        passphrase: String? = nil
    ) -> any AsymmetricAlgorithm.Type? {
        try? PrivateKey(string: string, passphrase: passphrase).algorithm
    }

    /// The algorithm of the public key in `string`, or `nil` when it does not parse.
    private static func publicAlgorithm(_ string: String) -> any AsymmetricAlgorithm.Type? {
        try? PublicKey(string: string).algorithm
    }

    // MARK: - Fixtures

    private struct Fixture: CustomTestStringConvertible, Sendable {
        let name: String
        let algorithm: any AsymmetricAlgorithm.Type
        let privateKeys: [String]
        let encryptedPrivateKey: String
        let publicKey: String

        var testDescription: String {
            name
        }
    }

    private static let fixtures = [
        Fixture(
            name: "RSA",
            algorithm: AC.RSA.self,
            privateKeys: [Data.RSA.privateKey, Data.RSA.traditionalPrivateKey, Data.RSA.openSSHPrivateKey],
            encryptedPrivateKey: Data.RSA.encryptedPrivateKey,
            publicKey: Data.RSA.publicKey
        ),
        Fixture(
            name: "P-256",
            algorithm: AC.ECDSA.P256.self,
            privateKeys: [Data.P256.privateKey, Data.P256.traditionalPrivateKey, Data.P256.openSSHPrivateKey],
            encryptedPrivateKey: Data.P256.encryptedPrivateKey,
            publicKey: Data.P256.publicKey
        ),
        Fixture(
            name: "P-384",
            algorithm: AC.ECDSA.P384.self,
            privateKeys: [Data.P384.privateKey, Data.P384.traditionalPrivateKey, Data.P384.openSSHPrivateKey],
            encryptedPrivateKey: Data.P384.encryptedPrivateKey,
            publicKey: Data.P384.publicKey
        ),
        Fixture(
            name: "P-521",
            algorithm: AC.ECDSA.P521.self,
            privateKeys: [Data.P521.privateKey, Data.P521.traditionalPrivateKey, Data.P521.openSSHPrivateKey],
            encryptedPrivateKey: Data.P521.encryptedPrivateKey,
            publicKey: Data.P521.publicKey
        ),
        Fixture(
            name: "Curve25519",
            algorithm: AC.EdDSA.Ed25519.self,
            privateKeys: [Data.Curve25519.privateKey, Data.Curve25519.openSSHPrivateKey],
            encryptedPrivateKey: Data.Curve25519.encryptedPrivateKey,
            publicKey: Data.Curve25519.publicKey
        ),
    ]

    @Test("private keys parse in each format, as their own algorithm only", arguments: fixtures)
    private func privateKeys(fixture: Fixture) throws {
        for key in fixture.privateKeys {
            #expect(try isSameAlgorithm(PrivateKey(string: key).algorithm, fixture.algorithm))
            #expect(Self.publicAlgorithm(key) == nil)
        }
    }

    @Test("encrypted private keys need their passphrase", arguments: fixtures)
    private func encryptedPrivateKeys(fixture: Fixture) throws {
        let key = fixture.encryptedPrivateKey
        #expect(Self.privateAlgorithm(key) == nil)
        #expect(Self.privateAlgorithm(key, passphrase: "") == nil)
        #expect(Self.privateAlgorithm(key, passphrase: "wrongpassword") == nil)
        #expect(isSameAlgorithm(Self.privateAlgorithm(key, passphrase: Data.testPassword), fixture.algorithm))
        #expect(Self.publicAlgorithm(key) == nil)
    }

    @Test("public keys parse as their own algorithm only", arguments: fixtures)
    private func publicKeys(fixture: Fixture) {
        #expect(isSameAlgorithm(Self.publicAlgorithm(fixture.publicKey), fixture.algorithm))
        #expect(Self.privateAlgorithm(fixture.publicKey) == nil)
    }

    @Test("an unencrypted key is accepted with any passphrase")
    func unencryptedKeyIgnoresPassphrase() {
        let clear = Data.RSA.privateKey
        #expect(isSameAlgorithm(Self.privateAlgorithm(clear), AC.RSA.self))
        #expect(isSameAlgorithm(Self.privateAlgorithm(clear, passphrase: nil), AC.RSA.self))
        #expect(isSameAlgorithm(Self.privateAlgorithm(clear, passphrase: ""), AC.RSA.self))
        #expect(isSameAlgorithm(Self.privateAlgorithm(clear, passphrase: Data.testPassword), AC.RSA.self))
    }

    // MARK: - All algorithms

    /// Algorithms the linked OpenSSL provides; a system OpenSSL on Linux older than 3.5 lacks ML-DSA and SLH-DSA.
    ///
    /// A closure, not a key path: `\.isAvailable` through `any AsymmetricAlgorithm.Type` crashes the Swift 6.4
    /// compiler.
    // swiftformat:disable:next preferKeyPath
    private static let availableAlgorithms = AC.allAlgorithms.filter { $0.isAvailable }

    @Test("keys of every algorithm parse in each of their formats", arguments: availableAlgorithms)
    func allAlgorithms(algorithm: any AsymmetricAlgorithm.Type) async throws {
        let password = Data.testPassword
        let pair = try await TestKeyPairs.shared(algorithm)

        var privateKeys = try [pair.privateKey.encode(format: .pkcs8)]
        var encryptedKeys = try [pair.privateKey.encode(format: .pkcs8, passphrase: password)]
        var publicKeys = try [pair.publicKey.encode(format: .pem)]
        if algorithm.openSSHName != nil {
            try privateKeys.append(pair.privateKey.encode(format: .openSSH))
            try encryptedKeys.append(pair.privateKey.encode(format: .openSSH, passphrase: password))
            try publicKeys.append(pair.publicKey.encode(format: .openSSH))
        }

        for key in privateKeys {
            #expect(isSameAlgorithm(Self.privateAlgorithm(key), algorithm))
            #expect(isSameAlgorithm(Self.privateAlgorithm(key, passphrase: password), algorithm))
            #expect(Self.publicAlgorithm(key) == nil)
        }
        for key in encryptedKeys {
            #expect(Self.privateAlgorithm(key) == nil)
            #expect(isSameAlgorithm(Self.privateAlgorithm(key, passphrase: password), algorithm))
            #expect(Self.privateAlgorithm(key, passphrase: "wrongpassword") == nil)
        }
        for key in publicKeys {
            #expect(isSameAlgorithm(Self.publicAlgorithm(key), algorithm))
            #expect(Self.privateAlgorithm(key) == nil)
        }
    }

    @Test("validForSSHAuth is true exactly for the algorithms OpenSSH defines", arguments: availableAlgorithms)
    func validForSSHAuth(algorithm: any AsymmetricAlgorithm.Type) async throws {
        let pair = try await TestKeyPairs.shared(algorithm)
        let isSSHAlgorithm = algorithm.canBeUsedForSSHAuth

        #expect(pair.privateKey.validForSSHAuth == isSSHAlgorithm)
        #expect(pair.publicKey.validForSSHAuth == isSSHAlgorithm)
        #expect(pair.privateKey.validForSSHAuth == pair.publicKey.validForSSHAuth)
    }

    @Test("passphrase-protected ssh-keygen keys parse with their passphrase", arguments: [
        (OpenSSHEncryptedTestData.Ed25519AES256CTR.privateKey, SSHUserKeyAlgorithm.ed25519),
        (OpenSSHEncryptedTestData.P384AES256CBC.privateKey, .ecdsaP384),
        (OpenSSHEncryptedTestData.RsaAES256GCM.privateKey, .rsa),
        (OpenSSHEncryptedTestData.P256AES128CTR.privateKey, .ecdsaP256),
        (OpenSSHEncryptedTestData.Ed25519ChaCha20Poly1305.privateKey, .ed25519),
        (OpenSSHEncryptedTestData.RsaChaCha20Poly1305.privateKey, .rsa),
        (OpenSSHEncryptedTestData.P521TripleDESCBC.privateKey, .ecdsaP521),
    ])
    func encryptedOpenSSH(key: String, family: SSHUserKeyAlgorithm) {
        let password = Data.testPassword
        #expect(Self.privateAlgorithm(key) == nil)
        #expect(Self.privateAlgorithm(key, passphrase: "wrongpassword") == nil)
        #expect(isSameAlgorithm(Self.privateAlgorithm(key, passphrase: password), family.algorithm))
        #expect(SSHUserKeyAlgorithm.detect(from: key, passphrase: password) == family)
        #expect(SSHUserKeyAlgorithm.detect(from: key) == nil)
    }

    @Test("OpenSSH public keys may carry a comment, as in authorized_keys")
    func openSSHPublicKeyComment() {
        let key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIIMQcpIxd7XrCEeqjqair0YJgbOJzhna+0ZqQKFp/w1s"
        #expect(isSameAlgorithm(Self.publicAlgorithm(key + " user@example.com"), AC.EdDSA.Ed25519.self))
    }

    @Test("SSH user key detection ignores algorithms SSH cannot authenticate with")
    func detectNonSSHKeyTypes() async throws {
        let algorithms: [any AsymmetricAlgorithm.Type] = [
            AC.EdDSA.Ed448.self,
            AC.MLDSA.MLDSA65.self,
            AC.SLHDSA.SHA2_128f.self,
        ]
        for algorithm in algorithms where algorithm.isAvailable {
            let key = try await TestKeyPairs.shared(algorithm).privateKey
            #expect(!key.validForSSHAuth)
            #expect(try SSHUserKeyAlgorithm.detect(from: key.encode(format: .pkcs8)) == nil)
        }
    }

    @Test("keys of algorithms outside AsymmetricCryptography.allAlgorithms are rejected")
    func unsupportedAlgorithm() {
        let x25519 = "-----BEGIN PRIVATE KEY-----\nMC4CAQAwBQYDK2VuBCIEIJBnXO0IVpixz1NANiecSZqO33LPr1TZsbEeUas+ctRD\n-----END PRIVATE KEY-----"
        #expect(throws: (any Error).self) { try PrivateKey(string: x25519) }
    }

    // MARK: - Invalid inputs

    @Test("Invalid strings are rejected")
    func invalidStrings() {
        for garbage in ["not a key at all", ""] {
            #expect(Self.privateAlgorithm(garbage) == nil)
            #expect(Self.publicAlgorithm(garbage) == nil)
            #expect(PrivateKey(garbage) == nil)
            #expect(PublicKey(garbage) == nil)
        }
    }
}
