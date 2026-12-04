@testable import SwiftSFTP
import Foundation
import Testing

private typealias AC = AsymmetricCryptography

@Suite("Asymmetric keys")
struct AsymmetricTests {
    private static let passphrase = KeyValidationTestData.testPassword

    private static let openSSHAlgorithms: [any AsymmetricAlgorithm.Type] = [
        AC.EdDSA.Ed25519.self,
        AC.ECDSA.P256.self,
        AC.ECDSA.P384.self,
        AC.ECDSA.P521.self,
        AC.RSA.self,
        AC.Composite.MLDSA44Ed25519.self,
    ]

    /// Algorithms every supported OpenSSL (3.0 or later) provides.
    private static let classicAlgorithms: [any AsymmetricAlgorithm.Type] = [
        AC.EdDSA.Ed448.self,
        AC.EdDSA.Ed25519.self,
        AC.ECDSA.P256.self,
        AC.ECDSA.P384.self,
        AC.ECDSA.P521.self,
        AC.RSA.self,
    ]

    /// Algorithms the linked OpenSSL provides: all of them with the bundled OpenSSL, but not ML-DSA (composite
    /// ML-DSA-44 + Ed25519 included) or SLH-DSA with a system OpenSSL on Linux older than 3.5.
    ///
    /// A closure, not a key path: `\.isAvailable` through `any AsymmetricAlgorithm.Type` crashes the Swift 6.4
    /// compiler.
    // swiftformat:disable:next preferKeyPath
    private static let availableAlgorithms = AC.allAlgorithms.filter { $0.isAvailable }

    /// The OpenSSH algorithms the linked OpenSSL provides.
    // swiftformat:disable:next preferKeyPath
    private static let availableOpenSSHAlgorithms = openSSHAlgorithms.filter { $0.isAvailable }

    /// Whether the tests link the OpenSSL bundled with SwiftSFTP rather than the system's, as on Linux.
    private static let usesBundledOpenSSL: Bool = {
        #if os(Linux)
            false
        #else
            true
        #endif
    }()

    private static let traditionalPEMAlgorithms: [any AsymmetricAlgorithm.Type] = [
        AC.ECDSA.P256.self,
        AC.ECDSA.P384.self,
        AC.ECDSA.P521.self,
        AC.RSA.self,
    ]

    // MARK: - Algorithms

    @Test("allAlgorithms lists each algorithm once, and only the OpenSSH ones have an OpenSSH name")
    func allAlgorithms() {
        #expect(Set(AC.allAlgorithms.map(ObjectIdentifier.init)).count == 22)
        // swiftformat:disable:next preferKeyPath
        #expect(AC.allAlgorithms.filter { $0.canBeUsedForSSHAuth }.map(ObjectIdentifier.init)
            == Self.openSSHAlgorithms.map(ObjectIdentifier.init))
        // swiftformat:disable:next preferKeyPath
        #expect(Self.openSSHAlgorithms.map { $0.openSSHName } == [
            "ssh-ed25519",
            "ecdsa-sha2-nistp256",
            "ecdsa-sha2-nistp384",
            "ecdsa-sha2-nistp521",
            "ssh-rsa",
            "ssh-mldsa44-ed25519",
        ])
        for algorithm in AC.allAlgorithms {
            #expect(algorithm.canBeUsedForSSHAuth == (algorithm.openSSHName != nil))
            if let name = algorithm.openSSHName {
                #expect(isSameAlgorithm(AC.algorithm(openSSHName: name), algorithm))
            }
        }
    }

    // MARK: - Generation and round trips

    @Test(
        "every algorithm is available in the bundled OpenSSL",
        .enabled(if: usesBundledOpenSSL),
        arguments: AC.allAlgorithms
    )
    func available(algorithm: any AsymmetricAlgorithm.Type) {
        // `#expect(algorithm.isAvailable)` does not compile; see isSameAlgorithm.
        let isAvailable = algorithm.isAvailable
        #expect(isAvailable)
    }

    @Test("classic algorithms are available with any supported OpenSSL", arguments: classicAlgorithms)
    func classicAlgorithmsAvailable(algorithm: any AsymmetricAlgorithm.Type) {
        // `#expect(algorithm.isAvailable)` does not compile; see isSameAlgorithm.
        let isAvailable = algorithm.isAvailable
        #expect(isAvailable)
    }

    @Test("generates key pairs of the requested algorithm", arguments: availableAlgorithms)
    func generate(algorithm: any AsymmetricAlgorithm.Type) async throws {
        let pair = try await TestKeyPairs.fresh(algorithm)
        #expect(isSameAlgorithm(pair.algorithm, algorithm))
        #expect(isSameAlgorithm(pair.publicKey.algorithm, algorithm))
        #expect(pair.privateKey.publicKey == pair.publicKey)
        let other = try await TestKeyPairs.fresh(algorithm)
        #expect(other.privateKey != pair.privateKey)
    }

    @Test("DER round trip", arguments: availableAlgorithms)
    func derRoundTrip(algorithm: any AsymmetricAlgorithm.Type) async throws {
        let pair = try await TestKeyPairs.shared(algorithm)
        #expect(try PrivateKey(derRepresentation: pair.privateKey.derRepresentation) == pair.privateKey)
        #expect(try PublicKey(derRepresentation: pair.publicKey.derRepresentation) == pair.publicKey)
    }

    @Test("PKCS#8 round trip, plain and encrypted", arguments: availableAlgorithms)
    func pkcs8RoundTrip(algorithm: any AsymmetricAlgorithm.Type) async throws {
        let key = try await TestKeyPairs.shared(algorithm).privateKey

        let plain = try key.encode(format: .pkcs8)
        #expect(plain.hasPrefix("-----BEGIN PRIVATE KEY-----"))
        #expect(try PrivateKey(string: plain) == key)

        let encrypted = try key.encode(format: .pkcs8, passphrase: Self.passphrase)
        #expect(encrypted.hasPrefix("-----BEGIN ENCRYPTED PRIVATE KEY-----"))
        #expect(try PrivateKey(string: encrypted, passphrase: Self.passphrase) == key)
        #expect(throws: AsymmetricCryptographyError.passphraseRequired) { try PrivateKey(string: encrypted) }
        #expect(throws: AsymmetricCryptographyError.incorrectPassphrase) {
            try PrivateKey(string: encrypted, passphrase: "wrong")
        }
    }

    @Test("public PEM round trip", arguments: availableAlgorithms)
    func publicPEMRoundTrip(algorithm: any AsymmetricAlgorithm.Type) async throws {
        let publicKey = try await TestKeyPairs.shared(algorithm).publicKey
        let pem = try publicKey.encode(format: .pem)
        #expect(pem.hasPrefix("-----BEGIN PUBLIC KEY-----"))
        #expect(try PublicKey(string: pem) == publicKey)
    }

    @Test("OpenSSH round trip, plain and encrypted", arguments: availableOpenSSHAlgorithms)
    func openSSHRoundTrip(algorithm: any AsymmetricAlgorithm.Type) async throws {
        let pair = try await TestKeyPairs.shared(algorithm)

        let publicLine = try pair.publicKey.encode(format: .openSSH)
        // `#require(algorithm.openSSHName)` does not compile; see isSameAlgorithm.
        let openSSHName = algorithm.openSSHName
        #expect(try publicLine.hasPrefix("\(#require(openSSHName)) "))
        #expect(PublicKey(publicLine) != nil)
        #expect("127.0.0.1 \(publicLine)".isValid_HostKey)
        #expect(try PublicKey(string: publicLine) == pair.publicKey)
        #expect(try PublicKey(string: publicLine + " user@example.com") == pair.publicKey)

        let plain = try pair.privateKey.encode(format: .openSSH)
        #expect(plain.hasPrefix("-----BEGIN OPENSSH PRIVATE KEY-----"))
        #expect(PrivateKey(plain) != nil)
        #expect(try PrivateKey(string: plain) == pair.privateKey)

        let encrypted = try pair.privateKey.encode(format: .openSSH, passphrase: Self.passphrase)
        #expect(encrypted != plain)
        #expect(try PrivateKey(string: encrypted, passphrase: Self.passphrase) == pair.privateKey)
        #expect(throws: AsymmetricCryptographyError.passphraseRequired) { try PrivateKey(string: encrypted) }
        #expect(throws: AsymmetricCryptographyError.incorrectPassphrase) {
            try PrivateKey(string: encrypted, passphrase: "wrong")
        }
    }

    @Test("algorithm-specific PEM round trip, plain and encrypted", arguments: traditionalPEMAlgorithms)
    func traditionalPEMRoundTrip(algorithm: any AsymmetricAlgorithm.Type) async throws {
        let key = try await TestKeyPairs.shared(algorithm).privateKey
        let header = algorithm == AC.RSA.self ? "-----BEGIN RSA PRIVATE KEY-----" : "-----BEGIN EC PRIVATE KEY-----"

        let plain = try key.encode(format: .pem)
        #expect(plain.hasPrefix(header))
        #expect(try PrivateKey(string: plain) == key)

        let encrypted = try key.encode(format: .pem, passphrase: Self.passphrase)
        #expect(encrypted.hasPrefix(header))
        #expect(encrypted.contains("ENCRYPTED"))
        #expect(try PrivateKey(string: encrypted, passphrase: Self.passphrase) == key)
        #expect(throws: AsymmetricCryptographyError.passphraseRequired) { try PrivateKey(string: encrypted) }
    }

    @Test("an empty passphrase leaves the key unencrypted")
    func emptyPassphrase() throws {
        let key = try AsymmetricCryptography.EdDSA.Ed25519.generateKeyPair().privateKey
        #expect(try key.encode(format: .openSSH, passphrase: "").hasPrefix("-----BEGIN OPENSSH PRIVATE KEY-----"))
        #expect(try PrivateKey(string: key.encode(format: .openSSH, passphrase: "")) == key)
        #expect(try key.encode(format: .pkcs8, passphrase: "").hasPrefix("-----BEGIN PRIVATE KEY-----"))
    }

    // MARK: - Unsupported combinations

    @Test("formats the algorithm does not define are rejected", arguments: availableAlgorithms)
    func unsupportedFormats(algorithm: any AsymmetricAlgorithm.Type) async throws {
        let pair = try await TestKeyPairs.shared(algorithm)
        if !Self.openSSHAlgorithms.contains(where: { $0 == algorithm }) {
            #expect(throws: AsymmetricCryptographyError.unsupportedPrivateKeyFormat(.openSSH, algorithm)) {
                try pair.privateKey.encode(format: .openSSH)
            }
            #expect(throws: AsymmetricCryptographyError.unsupportedPublicKeyFormat(.openSSH, algorithm)) {
                try pair.publicKey.encode(format: .openSSH)
            }
        }
        if !Self.traditionalPEMAlgorithms.contains(where: { $0 == algorithm }) {
            #expect(throws: AsymmetricCryptographyError.unsupportedPrivateKeyFormat(.pem, algorithm)) {
                try pair.privateKey.encode(format: .pem)
            }
        }
    }

    @Test("RSA key size limits")
    func rsaKeySize() {
        #expect(throws: AsymmetricCryptographyError.invalidKeySize(1024)) {
            try AsymmetricCryptography.RSA.generateKeyPair(bits: 1024)
        }
        #expect(throws: AsymmetricCryptographyError.invalidKeySize(32768)) {
            try AsymmetricCryptography.RSA.generateKeyPair(bits: 32768)
        }
    }

    @Test("derivePublicKey checks the algorithm")
    func derivePublicKey() throws {
        let pair = try AC.EdDSA.Ed25519.generateKeyPair()
        let mismatch = AsymmetricCryptographyError.algorithmMismatch(
            expected: AC.ECDSA.P256.self,
            actual: AC.EdDSA.Ed25519.self
        )
        #expect(try AC.EdDSA.Ed25519.derivePublicKey(from: pair.privateKey) == pair)
        #expect(throws: mismatch) {
            try AC.ECDSA.P256.derivePublicKey(from: pair.privateKey)
        }
        #expect(mismatch.description == "Expected algorithm ECDSA-P256, got ED25519")
        #expect(
            AsymmetricCryptographyError.unsupportedPrivateKeyFormat(.openSSH, AC.SLHDSA.SHA2_128s.self).description
                == "SLH-DSA-SHA2-128s private keys cannot be encoded as openSSH"
        )
    }

    @Test("malformed input is rejected")
    func malformedInput() {
        for text in [
            "",
            "not a key",
            "ssh-ed25519",
            "ssh-ed25519 !!!",
            "-----BEGIN PRIVATE KEY-----\nAAAA\n-----END PRIVATE KEY-----",
        ] {
            #expect(throws: AsymmetricCryptographyError.invalidKeyData) { try PrivateKey(string: text) }
            #expect(throws: AsymmetricCryptographyError.invalidKeyData) { try PublicKey(string: text) }
        }
        #expect(throws: AsymmetricCryptographyError.invalidKeyData) { try PrivateKey(derRepresentation: Data()) }
        #expect(throws: AsymmetricCryptographyError.invalidKeyData) { try PublicKey(derRepresentation: Data([1, 2])) }
    }

    @Test("an OpenSSH public key whose blob names another type is rejected")
    func mismatchedOpenSSHPublicKey() throws {
        let line = try AsymmetricCryptography.EdDSA.Ed25519.generateKeyPair().publicKey.encode(format: .openSSH)
        let blob = try #require(line.split(separator: " ").last)
        #expect(throws: AsymmetricCryptographyError.invalidKeyData) { try PublicKey(string: "ssh-rsa \(blob)") }
    }

    @Test("unsupported OpenSSL key types are reported by name")
    func unsupportedAlgorithm() {
        // X25519 is a key agreement key, not a signature key.
        let x25519 = "-----BEGIN PRIVATE KEY-----\nMC4CAQAwBQYDK2VuBCIEIJBnXO0IVpixz1NANiecSZqO33LPr1TZsbEeUas+ctRD\n-----END PRIVATE KEY-----"
        #expect(throws: AsymmetricCryptographyError.unsupportedAlgorithm("X25519")) { try PrivateKey(string: x25519) }
    }

    // MARK: - Fixtures

    @Test("PEM fixtures parse to the matching public key")
    func pemFixtures() throws {
        typealias Fixtures = KeyValidationTestData
        let fixtures: [(any AsymmetricAlgorithm.Type, String, String, String, String?)] = [
            (
                AC.RSA.self,
                Fixtures.RSA.privateKey,
                Fixtures.RSA.encryptedPrivateKey,
                Fixtures.RSA.publicKey,
                Fixtures.RSA.traditionalPrivateKey
            ),
            (
                AC.ECDSA.P256.self,
                Fixtures.P256.privateKey,
                Fixtures.P256.encryptedPrivateKey,
                Fixtures.P256.publicKey,
                Fixtures.P256.traditionalPrivateKey
            ),
            (
                AC.ECDSA.P384.self,
                Fixtures.P384.privateKey,
                Fixtures.P384.encryptedPrivateKey,
                Fixtures.P384.publicKey,
                Fixtures.P384.traditionalPrivateKey
            ),
            (
                AC.ECDSA.P521.self,
                Fixtures.P521.privateKey,
                Fixtures.P521.encryptedPrivateKey,
                Fixtures.P521.publicKey,
                Fixtures.P521.traditionalPrivateKey
            ),
            (
                AC.EdDSA.Ed25519.self,
                Fixtures.Curve25519.privateKey,
                Fixtures.Curve25519.encryptedPrivateKey,
                Fixtures.Curve25519.publicKey,
                nil
            ),
        ]
        for (algorithm, plain, encrypted, publicPEM, traditional) in fixtures {
            let key = try PrivateKey(string: plain)
            #expect(isSameAlgorithm(key.algorithm, algorithm))
            #expect(try key.publicKey == PublicKey(string: publicPEM))
            #expect(try PrivateKey(string: encrypted, passphrase: Fixtures.testPassword) == key)
            if let traditional {
                #expect(try PrivateKey(string: traditional) == key)
            }
        }
    }

    @Test("unencrypted OpenSSH fixtures parse")
    func openSSHFixtures() throws {
        typealias Fixtures = KeyValidationTestData
        let fixtures: [(any AsymmetricAlgorithm.Type, String)] = [
            (AC.RSA.self, Fixtures.RSA.openSSHPrivateKey),
            (AC.ECDSA.P256.self, Fixtures.P256.openSSHPrivateKey),
            (AC.ECDSA.P384.self, Fixtures.P384.openSSHPrivateKey),
            (AC.ECDSA.P521.self, Fixtures.P521.openSSHPrivateKey),
            (AC.EdDSA.Ed25519.self, Fixtures.Curve25519.openSSHPrivateKey),
        ]
        for (algorithm, pem) in fixtures {
            let key = try PrivateKey(string: pem)
            #expect(isSameAlgorithm(key.algorithm, algorithm))
            #expect(try PrivateKey(string: key.encode(format: .openSSH)) == key)
        }
        #expect(
            try PrivateKey(string: Fixtures.Curve25519.openSSHPrivateKey).publicKey.encode(format: .openSSH)
                == "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIIMQcpIxd7XrCEeqjqair0YJgbOJzhna+0ZqQKFp/w1s"
        )
    }

    @Test("encrypted ssh-keygen fixtures decrypt", arguments: [
        (OpenSSHEncryptedTestData.Ed25519AES256CTR.privateKey, OpenSSHEncryptedTestData.Ed25519AES256CTR.publicKey),
        (OpenSSHEncryptedTestData.P384AES256CBC.privateKey, OpenSSHEncryptedTestData.P384AES256CBC.publicKey),
        (OpenSSHEncryptedTestData.RsaAES256GCM.privateKey, OpenSSHEncryptedTestData.RsaAES256GCM.publicKey),
        (OpenSSHEncryptedTestData.P256AES128CTR.privateKey, OpenSSHEncryptedTestData.P256AES128CTR.publicKey),
        (
            OpenSSHEncryptedTestData.Ed25519ChaCha20Poly1305.privateKey,
            OpenSSHEncryptedTestData.Ed25519ChaCha20Poly1305.publicKey
        ),
        (
            OpenSSHEncryptedTestData.RsaChaCha20Poly1305.privateKey,
            OpenSSHEncryptedTestData.RsaChaCha20Poly1305.publicKey
        ),
        (OpenSSHEncryptedTestData.P521TripleDESCBC.privateKey, OpenSSHEncryptedTestData.P521TripleDESCBC.publicKey),
    ])
    func encryptedOpenSSHFixtures(privateKey: String, publicKey: String) throws {
        let key = try PrivateKey(string: privateKey, passphrase: Self.passphrase)
        #expect(try key.publicKey == PublicKey(string: publicKey))
        #expect(try key.publicKey.encode(format: .openSSH) == publicKey.trimmingCharacters(in: .whitespaces))
        #expect(throws: AsymmetricCryptographyError.passphraseRequired) { try PrivateKey(string: privateKey) }
        #expect(throws: AsymmetricCryptographyError.incorrectPassphrase) {
            try PrivateKey(string: privateKey, passphrase: "wrong")
        }
    }

    @Test("a chacha20-poly1305 key altered after encryption fails its Poly1305 tag", arguments: [17, 1])
    func alteredChaCha20Poly1305Key(offsetFromEnd: Int) throws {
        let lines = OpenSSHEncryptedTestData.Ed25519ChaCha20Poly1305.privateKey.split(separator: "\n").map(String.init)
        var blob = try #require(Data(base64Encoded: lines.dropFirst().dropLast().joined()))
        // The 16-byte tag ends the file. Just before it is the last padding byte of the section, which a decryption
        // that skipped the tag would report as invalid key data instead.
        blob[blob.count - offsetFromEnd] ^= 1
        let altered = [lines[0], blob.base64EncodedString(), lines[lines.count - 1]].joined(separator: "\n")
        #expect(throws: AsymmetricCryptographyError.incorrectPassphrase) {
            try PrivateKey(string: altered, passphrase: Self.passphrase)
        }
    }

    // MARK: - Files and strings

    /// Writes `data` to a new temporary file, passes its URL to `body`, and deletes it.
    private static func withTemporaryFile<T>(_ data: Data, _ body: (URL) throws -> T) throws -> T {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("swiftSFTP-key-\(UUID().uuidString)")
        try data.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        return try body(url)
    }

    @Test("public keys read from text and DER files", arguments: availableAlgorithms)
    func publicKeyFiles(algorithm: any AsymmetricAlgorithm.Type) async throws {
        let key = try await TestKeyPairs.shared(algorithm).publicKey
        var formats: [PublicKeyFormat] = [.pem]
        if algorithm.openSSHName != nil {
            formats.append(.openSSH)
        }
        for format in formats {
            let text = try key.encode(format: format) + "\n"
            #expect(try Self.withTemporaryFile(Data(text.utf8)) { try PublicKey(file: $0) } == key)
        }
        #expect(try Self.withTemporaryFile(key.derRepresentation) { try PublicKey(derFile: $0) } == key)
    }

    @Test("private keys read from text and DER files", arguments: availableAlgorithms)
    func privateKeyFiles(algorithm: any AsymmetricAlgorithm.Type) async throws {
        let key = try await TestKeyPairs.shared(algorithm).privateKey
        let encrypted = try key.encode(format: .pkcs8, passphrase: Self.passphrase)
        #expect(try Self.withTemporaryFile(Data(encrypted.utf8)) {
            try PrivateKey(file: $0, passphrase: Self.passphrase)
        } == key)
        #expect(try Self.withTemporaryFile(key.derRepresentation) { try PrivateKey(derFile: $0) } == key)
    }

    @Test("ssh-keygen public key fixtures read from file, with their comment")
    func publicKeyFixtureFiles() throws {
        for name in ["ed25519", "p256", "p384", "p521", "rsa"] {
            let openSSH = URL(fileURLWithPath: "\(TS.keyPairsRoot)/\(name)-public-openssh-clear")
            let pem = URL(fileURLWithPath: "\(TS.keyPairsRoot)/\(name)-public-pem-clear")
            let privateKey = URL(fileURLWithPath: "\(TS.keyPairsRoot)/\(name)-private-openssh-clear")
            guard FileManager.default.fileExists(atPath: openSSH.path),
                  FileManager.default.fileExists(atPath: pem.path),
                  FileManager.default.fileExists(atPath: privateKey.path) else { return }

            let expected = try PrivateKey(file: privateKey).publicKey
            #expect(try PublicKey(file: openSSH) == expected)
            // The EC PEM fixtures spell out the curve parameters instead of naming the curve, so their DER, and with it
            // `==`, differs from the same key's; compare the canonical OpenSSH encoding instead.
            #expect(try PublicKey(file: pem).encode(format: .openSSH) == expected.encode(format: .openSSH))
        }
    }

    @Test("reading a missing or non-key file throws")
    func unreadableKeyFiles() throws {
        let missing = URL(fileURLWithPath: "/tmp/swiftSFTP-missing-\(UUID().uuidString)")
        #expect(throws: (any Error).self) { try PublicKey(file: missing) }
        #expect(throws: (any Error).self) { try PublicKey(derFile: missing) }
        #expect(throws: (any Error).self) { try PrivateKey(file: missing) }
        #expect(throws: (any Error).self) { try PrivateKey(derFile: missing) }

        try Self.withTemporaryFile(Data([0xFF, 0xFE, 0x00, 0xD8])) { url in
            #expect(throws: (any Error).self) { try PublicKey(file: url) }
            #expect(throws: (any Error).self) { try PrivateKey(file: url) }
        }
    }

    @Test("LosslessStringConvertible round trip", arguments: availableAlgorithms)
    func losslessStringConvertible(algorithm: any AsymmetricAlgorithm.Type) async throws {
        let pair = try await TestKeyPairs.shared(algorithm)
        let publicFormat: PublicKeyFormat = algorithm.openSSHName != nil ? .openSSH : .pem
        #expect(try pair.publicKey.description == (pair.publicKey.encode(format: publicFormat)))
        #expect(PublicKey(pair.publicKey.description) == pair.publicKey)
        #expect(try PublicKey(pair.publicKey.encode(format: .pem)) == pair.publicKey)
        #expect(try pair.privateKey.description == (pair.privateKey.encode(format: .pkcs8)))
        #expect(PrivateKey(pair.privateKey.description) == pair.privateKey)
        #expect(PublicKey("not a key") == nil)
        #expect(PrivateKey("not a key") == nil)
    }

    // MARK: - Codable

    @Test("Codable round trip")
    func codable() throws {
        let pair = try AsymmetricCryptography.ECDSA.P256.generateKeyPair()
        let encoded = try JSONEncoder().encode(pair)
        #expect(try JSONDecoder().decode(AsymmetricKeyPair.self, from: encoded) == pair)
    }

    @Test("decoding a key pair with a mismatched public key fails")
    func codableMismatch() throws {
        let pair = try AsymmetricCryptography.EdDSA.Ed25519.generateKeyPair()
        let other = try AsymmetricCryptography.EdDSA.Ed25519.generateKeyPair()
        let json = """
        {"privateKey":"\(pair.privateKey.derRepresentation.base64EncodedString())",\
        "publicKey":"\(other.publicKey.derRepresentation.base64EncodedString())"}
        """
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(AsymmetricKeyPair.self, from: Data(json.utf8))
        }
    }

    // MARK: - Layer 0

    @Test("BcryptPBKDF rejects out-of-range arguments")
    func bcryptArguments() {
        #expect(BcryptPBKDF(passphrase: "", salt: Data([1]), rounds: 16, keyLength: 32) == nil)
        #expect(BcryptPBKDF(passphrase: "a", salt: Data(), rounds: 16, keyLength: 32) == nil)
        #expect(BcryptPBKDF(passphrase: "a", salt: Data([1]), rounds: 0, keyLength: 32) == nil)
        #expect(BcryptPBKDF(passphrase: "a", salt: Data([1]), rounds: 1, keyLength: 0) == nil)
        #expect(BcryptPBKDF(passphrase: "a", salt: Data([1]), rounds: 1, keyLength: 48)?.count == 48)
    }
}
