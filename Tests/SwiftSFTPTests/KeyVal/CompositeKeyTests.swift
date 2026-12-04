@testable import SwiftSFTP
import Foundation
import Testing

private typealias Composite = AsymmetricCryptography.Composite.MLDSA44Ed25519

/// ML-DSA-44 + Ed25519 composite keys: the encodings SwiftSFTP writes itself, since OpenSSL has no composite key type.
@Suite("ML-DSA-44/Ed25519 composite keys", .enabled(if: Composite.isAvailable))
struct CompositeKeyTests {
    /// DER of the `id-MLDSA44-Ed25519-SHA512` AlgorithmIdentifier (1.3.6.1.5.5.7.6.39, no parameters).
    private static let algorithmIdentifier = Data([
        0x30,
        0x0A,
        0x06,
        0x08,
        0x2B,
        0x06,
        0x01,
        0x05,
        0x05,
        0x07,
        0x06,
        0x27,
    ])

    /// The committed `ssh-keygen` key of the test server's user rattata, private and public.
    private static func fixture() throws -> (privateKey: String, publicKey: String) {
        func read(_ visibility: String) throws -> String {
            try String(contentsOfFile: "\(TS.keyPairsRoot)/mldsa44ed25519-\(visibility)-openssh-clear", encoding: .utf8)
        }
        return try (read("private"), read("public"))
    }

    /// `contents` as a DER element with tag `tag`, for building test encodings.
    private static func element(_ tag: UInt8, _ contents: Data) -> Data {
        DERWriter.element(tag: tag, contents)
    }

    /// The key blob of a one-line OpenSSH public key.
    private static func openSSHBlob(_ line: String) -> Data? {
        line.split(separator: " ").dropFirst().first.flatMap { Data(base64Encoded: String($0)) }
    }

    // MARK: - OpenSSH

    @Test("the ssh-keygen fixture parses and encodes back to the same key")
    func openSSHFixture() throws {
        let fixture = try Self.fixture()
        let key = try PrivateKey(string: fixture.privateKey)
        #expect(isSameAlgorithm(key.algorithm, Composite.self))
        #expect(key.validForSSHAuth)
        #expect(try key.publicKey == PublicKey(string: fixture.publicKey))

        let publicLine = try key.publicKey.encode(format: .openSSH)
        let fixtureFields = fixture.publicKey.split(whereSeparator: \.isWhitespace)
        #expect(publicLine == fixtureFields.prefix(2).joined(separator: " "))
        #expect("example.com \(publicLine)".isValid_HostKey)
        #expect(try PrivateKey(string: key.encode(format: .openSSH)) == key)
    }

    @Test("an OpenSSH key whose seeds do not give its public key is rejected")
    func openSSHMismatchedSeeds() throws {
        let fixture = try Self.fixture()
        let seeds = try #require(
            MLDSA44Ed25519Key(privateKeyDER: PrivateKey(string: fixture.privateKey).derRepresentation).privateKey
        )
        let lines = fixture.privateKey.split(whereSeparator: \.isNewline).map(String.init)
        let blob = try #require(Data(base64Encoded: lines.dropFirst().dropLast().joined()))
        let range = try #require(blob.range(of: seeds))

        for offset in [range.lowerBound, range.upperBound - 1] { // the ML-DSA-44 seed, then the Ed25519 key
            var tampered = blob
            tampered[offset] ^= 1
            let text = [lines[0], tampered.base64EncodedString(), lines[lines.count - 1]].joined(separator: "\n")
            #expect(throws: AsymmetricCryptographyError.invalidKeyData) { try PrivateKey(string: text) }
        }
    }

    @Test("a known_hosts line with a malformed composite key is rejected")
    func malformedHostKey() throws {
        let line = try Composite.generateKeyPair().publicKey.encode(format: .openSSH)
        var blob = try #require(Self.openSSHBlob(line))
        blob.removeLast()
        #expect(!"example.com ssh-mldsa44-ed25519 \(blob.base64EncodedString())".isValid_HostKey)
        #expect(throws: AsymmetricCryptographyError.invalidKeyData) {
            try PublicKey(string: "ssh-mldsa44-ed25519 \(blob.base64EncodedString())")
        }
    }

    // MARK: - RFC 10073 DER

    @Test("PKCS#8 and SubjectPublicKeyInfo hold the bytes OpenSSH stores, as RFC 10073 defines")
    func derLayout() throws {
        let key = try PrivateKey(string: Self.fixture().privateKey)
        let composite = try MLDSA44Ed25519Key(privateKeyDER: key.derRepresentation)
        let seeds = try #require(composite.privateKey)
        #expect(seeds.count == 64)
        #expect(composite.publicKey.count == 1344)

        let version = Self.element(DERTag.integer, Data([0]))
        #expect(key.derRepresentation == Self.element(
            DERTag.sequence,
            version + Self.algorithmIdentifier + Self.element(DERTag.octetString, seeds)
        ))
        #expect(key.publicKey.derRepresentation == Self.element(
            DERTag.sequence,
            Self.algorithmIdentifier + Self.element(DERTag.bitString, Data([0]) + composite.publicKey)
        ))

        // The OpenSSH public key blob carries the same 1344 bytes.
        let publicLine = try key.publicKey.encode(format: .openSSH)
        let blob = try #require(Self.openSSHBlob(publicLine))
        #expect(blob.suffix(1344) == composite.publicKey)
    }

    @Test("a version 2 PKCS#8 key must carry its own public key")
    func pkcs8Version2() throws {
        let key = try Composite.generateKeyPair()
        let composite = try MLDSA44Ed25519Key(privateKeyDER: key.privateKey.derRepresentation)
        let seeds = try #require(composite.privateKey)
        func oneAsymmetricKey(publicKey: Data) -> Data {
            Self.element(
                DERTag.sequence,
                Self.element(DERTag.integer, Data([1])) + Self.algorithmIdentifier
                    + Self.element(DERTag.octetString, seeds) + Self.element(0x81, Data([0]) + publicKey)
            )
        }

        #expect(try PrivateKey(derRepresentation: oneAsymmetricKey(publicKey: composite.publicKey)) == key.privateKey)
        var otherPublicKey = composite.publicKey
        otherPublicKey[0] ^= 1
        #expect(throws: AsymmetricCryptographyError.invalidKeyData) {
            try PrivateKey(derRepresentation: oneAsymmetricKey(publicKey: otherPublicKey))
        }
    }

    @Test("composite DER of the wrong size, or with algorithm parameters, is rejected")
    func malformedDER() throws {
        let version = Self.element(DERTag.integer, Data([0]))
        let withParameters = Self.element(
            DERTag.sequence,
            Self.algorithmIdentifier.dropFirst(2) + Data([0x05, 0x00]) // NULL parameters
        )
        let privateKeys = [
            Self.element(
                DERTag.sequence,
                version + Self.algorithmIdentifier + Self.element(DERTag.octetString, Data(count: 63))
            ),
            Self.element(DERTag.sequence, version + withParameters + Self.element(DERTag.octetString, Data(count: 64))),
            Self.element(
                DERTag.sequence,
                version + Self.algorithmIdentifier + Self.element(DERTag.octetString, Data(count: 64))
            )
                + Data([0]), // trailing byte
        ]
        for der in privateKeys {
            #expect(throws: AsymmetricCryptographyError.invalidKeyData) { try PrivateKey(derRepresentation: der) }
        }

        let publicKey = try Composite.generateKeyPair().publicKey
        let raw = try MLDSA44Ed25519Key(publicKeyDER: publicKey.derRepresentation).publicKey
        let publicKeys = [
            Self.element(
                DERTag.sequence,
                Self.algorithmIdentifier + Self.element(DERTag.bitString, Data([0]) + raw.dropLast())
            ),
            Self.element(DERTag.sequence, withParameters + Self.element(DERTag.bitString, Data([0]) + raw)),
            Self.element(DERTag.sequence, Self.algorithmIdentifier + Self.element(DERTag.bitString, Data([1]) + raw)),
        ]
        for der in publicKeys {
            #expect(throws: AsymmetricCryptographyError.invalidKeyData) { try PublicKey(derRepresentation: der) }
        }
    }

    // MARK: - Decomposition

    @Test("a composite key pair decomposes into its Ed25519 and ML-DSA-44 key pairs")
    func decomposeKeyPair() throws {
        let pair = try AsymmetricKeyPair(privateKey: PrivateKey(string: Self.fixture().privateKey))
        let (classical, postQuantum) = try Composite.decompose(pair)
        #expect(isSameAlgorithm(classical.algorithm, AsymmetricCryptography.EdDSA.Ed25519.self))
        #expect(isSameAlgorithm(postQuantum.algorithm, AsymmetricCryptography.MLDSA.MLDSA44.self))

        // The components are the halves of the composite public key.
        let composite = try MLDSA44Ed25519Key(publicKeyDER: pair.publicKey.derRepresentation)
        let mlDSAPublicKey = try postQuantum.publicKey.openSSLKey().rawPublicKey()
        let ed25519PublicKey = try classical.publicKey.openSSLKey().rawPublicKey()
        #expect(mlDSAPublicKey + ed25519PublicKey == composite.publicKey)

        // Decomposing the public key alone gives the same public keys.
        let publicKeys = try Composite.decompose(pair.publicKey)
        #expect(publicKeys.classical == classical.publicKey)
        #expect(publicKeys.postQuantum == postQuantum.publicKey)

        // The components are ordinary keys, which round-trip on their own.
        #expect(try PrivateKey(string: classical.privateKey.encode(format: .openSSH)) == classical.privateKey)
        #expect(try PrivateKey(string: postQuantum.privateKey.encode(format: .pkcs8)) == postQuantum.privateKey)
    }

    @Test("decompose refuses keys of another algorithm")
    func decomposeOtherAlgorithm() throws {
        let pair = try AsymmetricCryptography.EdDSA.Ed25519.generateKeyPair()
        let mismatch = AsymmetricCryptographyError.algorithmMismatch(
            expected: Composite.self,
            actual: AsymmetricCryptography.EdDSA.Ed25519.self
        )
        #expect(throws: mismatch) { try Composite.decompose(pair) }
        #expect(throws: mismatch) { try Composite.decompose(pair.publicKey) }
    }

    @Test("composing the decomposed components gives back the composite key")
    func composeRoundTrip() throws {
        let pair = try AsymmetricKeyPair(privateKey: PrivateKey(string: Self.fixture().privateKey))
        let components = try Composite.decompose(pair)
        #expect(try Composite.compose(classical: components.classical, postQuantum: components.postQuantum) == pair)

        let publicKeys = try Composite.decompose(pair.publicKey)
        #expect(try Composite.compose(classical: publicKeys.classical, postQuantum: publicKeys.postQuantum)
            == pair.publicKey)
    }

    @Test("separately generated Ed25519 and ML-DSA-44 keys compose, also after a PKCS#8 round trip")
    func composeFreshKeys() throws {
        let ed25519 = try AsymmetricCryptography.EdDSA.Ed25519.generateKeyPair()
        let mlDSA = try AsymmetricCryptography.MLDSA.MLDSA44.generateKeyPair()
        let composite = try Composite.compose(classical: ed25519, postQuantum: mlDSA)
        #expect(isSameAlgorithm(composite.algorithm, Composite.self))
        #expect(try Composite.compose(classical: ed25519.publicKey, postQuantum: mlDSA.publicKey)
            == composite.publicKey)

        let components = try Composite.decompose(composite)
        #expect(components.classical == ed25519)
        #expect(components.postQuantum.publicKey == mlDSA.publicKey)

        // OpenSSL's PKCS#8 keeps the ML-DSA seed, so a key read back from it still composes.
        let reread = try AsymmetricKeyPair(privateKey: PrivateKey(string: mlDSA.privateKey.encode(format: .pkcs8)))
        #expect(try Composite.compose(classical: ed25519, postQuantum: reread) == composite)
    }

    @Test("compose refuses components of the wrong algorithms")
    func composeWrongAlgorithms() throws {
        let ed25519 = try AsymmetricCryptography.EdDSA.Ed25519.generateKeyPair()
        let mlDSA = try AsymmetricCryptography.MLDSA.MLDSA44.generateKeyPair()
        let classicalMismatch = AsymmetricCryptographyError.algorithmMismatch(
            expected: AsymmetricCryptography.EdDSA.Ed25519.self,
            actual: AsymmetricCryptography.MLDSA.MLDSA44.self
        )
        #expect(throws: classicalMismatch) { try Composite.compose(classical: mlDSA, postQuantum: ed25519) }
        #expect(throws: classicalMismatch) {
            try Composite.compose(classical: mlDSA.publicKey, postQuantum: ed25519.publicKey)
        }
        #expect(throws: AsymmetricCryptographyError.algorithmMismatch(
            expected: AsymmetricCryptography.MLDSA.MLDSA44.self,
            actual: AsymmetricCryptography.EdDSA.Ed25519.self
        )) {
            try Composite.compose(classical: ed25519, postQuantum: ed25519)
        }
    }

    @Test("an ML-DSA-44 key without its seed cannot be composed")
    func composeWithoutSeed() throws {
        let ed25519 = try AsymmetricCryptography.EdDSA.Ed25519.generateKeyPair()
        let mlDSA = try AsymmetricCryptography.MLDSA.MLDSA44.generateKeyPair()

        let seedless = try #require(Self.withoutSeed(mlDSA.privateKey.derRepresentation))
        let expandedOnly = try AsymmetricKeyPair(privateKey: PrivateKey(derRepresentation: seedless))
        #expect(expandedOnly.publicKey == mlDSA.publicKey)
        #expect(throws: AsymmetricCryptographyError.seedUnavailable) {
            try Composite.compose(classical: ed25519, postQuantum: expandedOnly)
        }
    }

    /// The ML-DSA PKCS#8 `der` with only its expanded key, the `expandedKey` choice of RFC 9881, or `nil` when `der` is
    /// not the `both` choice OpenSSL writes: SEQUENCE { seed OCTET STRING, expandedKey OCTET STRING }.
    private static func withoutSeed(_ der: Data) -> Data? {
        var outer = DERReader(der)
        guard let infoContents = outer.read(tag: DERTag.sequence) else { return nil }
        var info = DERReader(infoContents)
        guard let version = info.read(tag: DERTag.integer),
              let algorithm = info.read(tag: DERTag.sequence),
              let privateKeyContents = info.read(tag: DERTag.octetString) else { return nil }
        var privateKey = DERReader(privateKeyContents)
        guard let bothContents = privateKey.read(tag: DERTag.sequence) else { return nil }
        var both = DERReader(bothContents)
        guard both.read(tag: DERTag.octetString) != nil, // the seed
              let expandedKey = both.read(tag: DERTag.octetString) else { return nil }
        return element(
            DERTag.sequence,
            element(DERTag.integer, version) + element(DERTag.sequence, algorithm)
                + element(DERTag.octetString, element(DERTag.octetString, expandedKey))
        )
    }

    // MARK: - SSH

    @Test("composite keys authenticate as their own SSH user key family")
    func sshUserKeyAlgorithm() throws {
        let key = try PrivateKey(string: Self.fixture().privateKey)
        #expect(SSHUserKeyAlgorithm(privateKey: key) == .mldsa44Ed25519)

        let candidates = PrivateKeyAuthPlanner.candidates(from: [key])
        #expect(candidates.map(\.algorithm) == [.mldsa44Ed25519])
        #expect(try candidates.first.map { try PrivateKey(string: $0.keyData) } == key)
    }
}
