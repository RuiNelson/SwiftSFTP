import Foundation

/// Encoding and decoding of OpenSSH keys: one-line public keys (`ssh-ed25519 AAAA… comment`) and `openssh-key-v1`
/// private keys (OpenSSH `PROTOCOL.key`).
///
/// OpenSSL has no OpenSSH support, so this type moves key components between the SSH wire format and ``KeyMaterial``.
/// OpenSSH defines keys for Ed25519, ECDSA over the NIST curves, RSA, and ML-DSA-44 + Ed25519 only. Decoding checks the
/// format; whether the key itself is valid is checked by ``PublicKey`` and ``PrivateKey``, which all formats share.
enum OpenSSHKeyCodec {
    /// First line of an OpenSSH private key.
    static let privateKeyHeader = "-----BEGIN OPENSSH PRIVATE KEY-----"
    /// Last line of an OpenSSH private key.
    static let privateKeyFooter = "-----END OPENSSH PRIVATE KEY-----"

    /// Magic bytes opening the decoded private key blob.
    private static let magic = Data("openssh-key-v1\0".utf8)
    /// Base64 characters per line, as `ssh-keygen` writes them.
    private static let lineLength = 70
    /// bcrypt salt length `ssh-keygen` uses.
    private static let bcryptSaltLength = 16
    /// bcrypt rounds `ssh-keygen` uses by default.
    private static let bcryptRounds: UInt32 = 16
    /// Most bcrypt rounds a key file may ask for when it is decrypted.
    ///
    /// Each round costs about 9 ms on Apple silicon, so this bounds decryption at about 10 seconds, where a crafted
    /// file asking for up to 2³² − 1 rounds would otherwise stall the caller for over a year. It is 64 times
    /// `ssh-keygen`'s default, and ten times the `-a 100` that hardening guides usually recommend.
    static let maximumBcryptRounds: UInt32 = 1024
    /// Cipher `ssh-keygen` uses for new passphrase-protected keys.
    private static let encryptionCipher = OpenSSHCipher.aes256CTR
    /// Byte count of an Ed25519 public or private key.
    private static let ed25519KeyLength = 32

    // MARK: Public keys

    /// Encodes `key` as a one-line OpenSSH public key (`type base64`).
    static func encodePublicKey(_ key: KeyMaterial, algorithm: any AsymmetricAlgorithm.Type) throws -> String {
        guard let encoding = OpenSSHKeyAlgorithm(algorithm) else {
            throw AsymmetricCryptographyError.unsupportedPublicKeyFormat(.openSSH, algorithm)
        }
        return try "\(encoding.name) \(publicBlob(of: key, as: encoding).base64EncodedString())"
    }

    /// Decodes a one-line OpenSSH public key (`type base64 [comment]`).
    static func decodePublicKey(_ line: String) throws -> KeyMaterial {
        let fields = line.split(whereSeparator: \.isWhitespace).map(String.init)
        guard fields.count >= 2, let blob = Data(base64Encoded: fields[1]) else {
            throw AsymmetricCryptographyError.invalidKeyData
        }
        return try decodePublicKey(blob: blob, named: fields[0])
    }

    /// Decodes an SSH public key blob, which must name the key type `expectedName` when one is given.
    static func decodePublicKey(blob: Data, named expectedName: String? = nil) throws -> KeyMaterial {
        var reader = SSHWireReader(blob)
        guard let name = reader.readString(), expectedName == nil || name == expectedName else {
            throw AsymmetricCryptographyError.invalidKeyData
        }
        guard let algorithm = OpenSSHKeyAlgorithm(name: name) else {
            throw AsymmetricCryptographyError.unsupportedAlgorithm(name)
        }
        let key = try readPublicKey(algorithm, from: &reader)
        guard reader.isAtEnd else { throw AsymmetricCryptographyError.invalidKeyData }
        return key
    }

    // MARK: Private keys

    /// Encodes `key` as an OpenSSH private key, encrypted with aes256-ctr and bcrypt when `passphrase` is set.
    static func encodePrivateKey(
        _ key: KeyMaterial,
        algorithm keyAlgorithm: any AsymmetricAlgorithm.Type,
        passphrase: String?
    ) throws -> String {
        guard let algorithm = OpenSSHKeyAlgorithm(keyAlgorithm) else {
            throw AsymmetricCryptographyError.unsupportedPrivateKeyFormat(.openSSH, keyAlgorithm)
        }
        let cipher = passphrase == nil ? OpenSSHCipher.none : encryptionCipher

        var section = SSHWireWriter()
        let check = UInt32.random(in: .min ... .max)
        section.appendUInt32(check)
        section.appendUInt32(check)
        section.appendString(algorithm.name)
        try appendPrivateComponents(of: key, as: algorithm, to: &section)
        section.appendString("") // comment
        section.appendPadding(blockSize: cipher.blockSize)

        var kdfName = "none"
        var kdfOptions = Data()
        var payload = section.data
        if let passphrase {
            let salt = Data((0 ..< bcryptSaltLength).map { _ in UInt8.random(in: .min ... .max) })
            var options = SSHWireWriter()
            options.appendData(salt)
            options.appendUInt32(bcryptRounds)
            kdfName = "bcrypt"
            kdfOptions = options.data

            let derived = try deriveKey(cipher: cipher, passphrase: passphrase, salt: salt, rounds: bcryptRounds)
            payload = try cipher.encrypt(payload, key: derived.key, iv: derived.iv)
        }

        var outer = SSHWireWriter()
        outer.appendRaw(magic)
        outer.appendString(cipher.rawValue)
        outer.appendString(kdfName)
        outer.appendData(kdfOptions)
        outer.appendUInt32(1) // number of keys
        try outer.appendData(publicBlob(of: key, as: algorithm))
        outer.appendData(payload)
        return armor(outer.data)
    }

    /// Decodes the OpenSSH private key in `text`, decrypting it with `passphrase` when it is encrypted.
    ///
    /// Text around the `BEGIN` and `END` lines is ignored.
    static func decodePrivateKey(_ text: String, passphrase: String?) throws -> KeyMaterial {
        guard let blob = unarmor(text), blob.starts(with: magic) else {
            throw AsymmetricCryptographyError.invalidKeyData
        }

        var reader = SSHWireReader(blob, offset: magic.count)
        guard let cipherName = reader.readString(),
              let kdfName = reader.readString(),
              let kdfOptions = reader.readData(),
              let keyCount = reader.readUInt32(),
              let publicBlob = reader.readData(),
              let payload = reader.readData() else { throw AsymmetricCryptographyError.invalidKeyData }
        // OpenSSH only ever writes one key per file.
        guard keyCount == 1 else { throw AsymmetricCryptographyError.invalidKeyData }
        guard let cipher = OpenSSHCipher(rawValue: cipherName) else {
            throw AsymmetricCryptographyError.unsupportedEncryption(cipherName)
        }

        let section: Data
        if cipher == .none {
            guard kdfName == "none", reader.isAtEnd else { throw AsymmetricCryptographyError.invalidKeyData }
            section = payload
        }
        else {
            guard kdfName == "bcrypt" else { throw AsymmetricCryptographyError.unsupportedEncryption(kdfName) }
            guard let passphrase else { throw AsymmetricCryptographyError.passphraseRequired }

            var options = SSHWireReader(kdfOptions)
            guard let salt = options.readData(),
                  let rounds = options.readUInt32(),
                  options.isAtEnd,
                  let tag = reader.readRaw(count: cipher.tagLength),
                  reader.isAtEnd,
                  payload.count % cipher.blockSize == 0 else { throw AsymmetricCryptographyError.invalidKeyData }
            guard rounds <= maximumBcryptRounds else {
                throw AsymmetricCryptographyError.unsupportedEncryption(
                    "bcrypt with \(rounds) rounds (at most \(maximumBcryptRounds) supported)"
                )
            }

            let derived = try deriveKey(cipher: cipher, passphrase: passphrase, salt: salt, rounds: rounds)
            do {
                section = try cipher.decrypt(payload, key: derived.key, iv: derived.iv, tag: tag)
            }
            catch {
                // Only an AEAD tag mismatch fails here, which means the derived key is wrong.
                throw AsymmetricCryptographyError.incorrectPassphrase
            }
        }

        var sectionReader = SSHWireReader(section)
        guard let check1 = sectionReader.readUInt32(), let check2 = sectionReader.readUInt32() else {
            throw AsymmetricCryptographyError.invalidKeyData
        }
        // Matching check values are how OpenSSH detects a wrong passphrase for non-AEAD ciphers.
        guard check1 == check2 else {
            throw cipher == .none
                ? AsymmetricCryptographyError.invalidKeyData
                : AsymmetricCryptographyError.incorrectPassphrase
        }
        guard let name = sectionReader.readString() else { throw AsymmetricCryptographyError.invalidKeyData }
        guard let algorithm = OpenSSHKeyAlgorithm(name: name) else {
            throw AsymmetricCryptographyError.unsupportedAlgorithm(name)
        }

        let key = try readPrivateKey(algorithm, from: &sectionReader)
        guard sectionReader.readData() != nil else { throw AsymmetricCryptographyError.invalidKeyData } // comment
        var expectedPad: UInt8 = 1
        while let pad = sectionReader.readRaw(count: 1) {
            guard pad.first == expectedPad else { throw AsymmetricCryptographyError.invalidKeyData }
            expectedPad &+= 1
        }
        guard try Self.publicBlob(of: key, as: algorithm) == publicBlob else {
            throw AsymmetricCryptographyError.invalidKeyData
        }
        return key
    }

    // MARK: Components

    /// The SSH public key blob of `key`: its type name followed by its public components.
    private static func publicBlob(of key: KeyMaterial, as algorithm: OpenSSHKeyAlgorithm) throws -> Data {
        var writer = SSHWireWriter()
        writer.appendString(algorithm.name)
        switch (algorithm, key) {
        case let (.ed25519, .openSSL(key)):
            try writer.appendData(key.rawPublicKey())
        case let (.ecdsa(curve), .openSSL(key)):
            writer.appendString(curve.openSSHCurveName)
            try writer.appendData(key.ecPublicPoint())
        case let (.rsa, .openSSL(key)):
            let components = try key.rsaPublicComponents()
            writer.appendMPInt(components.publicExponent)
            writer.appendMPInt(components.modulus)
        case let (.mlDSA44Ed25519, .mlDSA44Ed25519(key)):
            writer.appendData(key.publicKey)
        default:
            throw AsymmetricCryptographyError.invalidKeyData
        }
        return writer.data
    }

    /// Reads the public components that follow the type name in a public key blob.
    private static func readPublicKey(
        _ algorithm: OpenSSHKeyAlgorithm,
        from reader: inout SSHWireReader
    ) throws -> KeyMaterial {
        switch algorithm {
        case .ed25519:
            guard let publicKey = reader.readData(), publicKey.count == ed25519KeyLength else {
                throw AsymmetricCryptographyError.invalidKeyData
            }
            return try .openSSL(OpenSSLKey(
                rawPublicKey: publicKey,
                algorithm: AsymmetricCryptography.EdDSA.Ed25519.self
            ))

        case let .ecdsa(curve):
            guard reader.readString() == curve.openSSHCurveName, let point = reader.readData() else {
                throw AsymmetricCryptographyError.invalidKeyData
            }
            return try .openSSL(OpenSSLKey(curve: curve, publicPoint: point))

        case .rsa:
            guard let exponent = reader.readMPInt(), let modulus = reader.readMPInt(),
                  !exponent.isEmpty, !modulus.isEmpty else { throw AsymmetricCryptographyError.invalidKeyData }
            return try .openSSL(OpenSSLKey(rsaModulus: modulus, publicExponent: exponent))

        case .mlDSA44Ed25519:
            // The ML-DSA-44 public key followed by the Ed25519 public key.
            guard let publicKey = reader.readData() else { throw AsymmetricCryptographyError.invalidKeyData }
            return try .mlDSA44Ed25519(MLDSA44Ed25519Key(publicKey: publicKey))
        }
    }

    /// Appends the private components that follow the type name in the private section.
    private static func appendPrivateComponents(
        of key: KeyMaterial,
        as algorithm: OpenSSHKeyAlgorithm,
        to writer: inout SSHWireWriter
    ) throws {
        switch (algorithm, key) {
        case let (.ed25519, .openSSL(key)):
            let publicKey = try key.rawPublicKey()
            writer.appendData(publicKey)
            try writer.appendData(key.rawPrivateKey() + publicKey)

        case let (.ecdsa(curve), .openSSL(key)):
            writer.appendString(curve.openSSHCurveName)
            try writer.appendData(key.ecPublicPoint())
            try writer.appendMPInt(key.ecPrivateScalar())

        case let (.mlDSA44Ed25519, .mlDSA44Ed25519(key)):
            // The public key, then the ML-DSA-44 seed followed by the Ed25519 private key.
            guard let privateKey = key.privateKey else { throw AsymmetricCryptographyError.invalidKeyData }
            writer.appendData(key.publicKey)
            writer.appendData(privateKey)

        case let (.rsa, .openSSL(key)):
            let components = try key.rsaPrivateComponents()
            for component in [
                components.modulus,
                components.publicExponent,
                components.privateExponent,
                components.coefficient,
                components.p,
                components.q,
            ] {
                writer.appendMPInt(component)
            }

        default:
            throw AsymmetricCryptographyError.invalidKeyData
        }
    }

    /// Reads the private components that follow the type name in the private section.
    private static func readPrivateKey(
        _ algorithm: OpenSSHKeyAlgorithm,
        from reader: inout SSHWireReader
    ) throws -> KeyMaterial {
        switch algorithm {
        case .ed25519:
            // The public key, then the private key followed by the public key again.
            guard let publicKey = reader.readData(), publicKey.count == ed25519KeyLength,
                  let keyPair = reader.readData(), keyPair.count == 2 * ed25519KeyLength,
                  keyPair.suffix(ed25519KeyLength) == publicKey else {
                throw AsymmetricCryptographyError.invalidKeyData
            }
            let key = try OpenSSLKey(
                rawPrivateKey: keyPair.prefix(ed25519KeyLength),
                algorithm: AsymmetricCryptography.EdDSA.Ed25519.self
            )
            guard try key.rawPublicKey() == publicKey else { throw AsymmetricCryptographyError.invalidKeyData }
            return .openSSL(key)

        case let .ecdsa(curve):
            guard reader.readString() == curve.openSSHCurveName,
                  let point = reader.readData(),
                  let scalar = reader.readMPInt(), !scalar.isEmpty else {
                throw AsymmetricCryptographyError.invalidKeyData
            }
            return try .openSSL(OpenSSLKey(curve: curve, publicPoint: point, privateScalar: scalar))

        case .mlDSA44Ed25519:
            // The public key, then the ML-DSA-44 seed followed by the Ed25519 private key, which must give it.
            guard let publicKey = reader.readData(), let privateKey = reader.readData() else {
                throw AsymmetricCryptographyError.invalidKeyData
            }
            let key = try MLDSA44Ed25519Key(privateKey: privateKey)
            guard key.publicKey == publicKey else { throw AsymmetricCryptographyError.invalidKeyData }
            return .mlDSA44Ed25519(key)

        case .rsa:
            guard let modulus = reader.readMPInt(),
                  let publicExponent = reader.readMPInt(),
                  let privateExponent = reader.readMPInt(),
                  let coefficient = reader.readMPInt(),
                  let p = reader.readMPInt(),
                  let q = reader.readMPInt(),
                  ![modulus, publicExponent, privateExponent, coefficient, p, q].contains(where: \.isEmpty) else {
                throw AsymmetricCryptographyError.invalidKeyData
            }
            return try .openSSL(OpenSSLKey(rsaPrivateKey: RSAPrivateKeyComponents(
                modulus: modulus,
                publicExponent: publicExponent,
                privateExponent: privateExponent,
                p: p,
                q: q,
                coefficient: coefficient
            )))
        }
    }

    // MARK: Helpers

    /// Derives the cipher key and IV for `cipher` from `passphrase` with bcrypt_pbkdf.
    private static func deriveKey(
        cipher: OpenSSHCipher,
        passphrase: String,
        salt: Data,
        rounds: UInt32
    ) throws -> (key: Data, iv: Data) {
        guard let derived = BcryptPBKDF(
            passphrase: passphrase,
            salt: salt,
            rounds: rounds,
            keyLength: cipher.keyLength + cipher.ivLength
        ) else { throw AsymmetricCryptographyError.invalidKeyData }
        return (derived.prefix(cipher.keyLength), derived.suffix(cipher.ivLength))
    }

    /// Wraps `blob` in OpenSSH private key armour.
    private static func armor(_ blob: Data) -> String {
        let base64 = Array(blob.base64EncodedString())
        let lines = stride(from: 0, to: base64.count, by: lineLength).map {
            String(base64[$0 ..< min($0 + lineLength, base64.count)])
        }
        return ([privateKeyHeader] + lines + [privateKeyFooter]).joined(separator: "\n") + "\n"
    }

    /// The blob between the OpenSSH private key armour lines in `text`, or `nil` when there is none.
    private static func unarmor(_ text: String) -> Data? {
        guard let header = text.range(of: privateKeyHeader),
              let footer = text.range(of: privateKeyFooter, range: header.upperBound ..< text.endIndex) else {
            return nil
        }
        let base64 = text[header.upperBound ..< footer.lowerBound].filter { !$0.isWhitespace }
        return Data(base64Encoded: String(base64))
    }
}

/// A key type OpenSSH defines, as the codec encodes it.
private enum OpenSSHKeyAlgorithm {
    case ed25519
    case ecdsa(any ECDSAAlgorithm.Type)
    case rsa
    case mlDSA44Ed25519

    /// The OpenSSH encoding of keys of `algorithm`, or `nil` when OpenSSH does not define them.
    init?(_ algorithm: any AsymmetricAlgorithm.Type) {
        if algorithm == AsymmetricCryptography.EdDSA.Ed25519.self {
            self = .ed25519
        }
        else if algorithm == AsymmetricCryptography.RSA.self {
            self = .rsa
        }
        else if algorithm == AsymmetricCryptography.Composite.MLDSA44Ed25519.self {
            self = .mlDSA44Ed25519
        }
        else if let curve = algorithm as? any ECDSAAlgorithm.Type {
            self = .ecdsa(curve)
        }
        else {
            return nil
        }
    }

    /// The algorithm OpenSSH names `name`, or `nil` for other names.
    init?(name: String) {
        guard let algorithm = AsymmetricCryptography.algorithm(openSSHName: name) else { return nil }
        self.init(algorithm)
    }

    /// The key type name, as it opens every blob of this algorithm.
    var name: String {
        switch self {
        case .ed25519: "ssh-ed25519"
        case let .ecdsa(curve): "ecdsa-sha2-\(curve.openSSHCurveName)"
        case .rsa: "ssh-rsa"
        case .mlDSA44Ed25519: "ssh-mldsa44-ed25519"
        }
    }
}

extension AsymmetricCryptography.ECDSA.P256 {
    static let openSSHCurveName = "nistp256"
}

extension AsymmetricCryptography.ECDSA.P384 {
    static let openSSHCurveName = "nistp384"
}

extension AsymmetricCryptography.ECDSA.P521 {
    static let openSSHCurveName = "nistp521"
}
