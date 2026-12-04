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
