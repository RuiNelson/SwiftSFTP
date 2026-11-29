import Foundation

/// A cipher OpenSSH protects private keys with, with the parameters of OpenSSH's cipher table (`cipher.c`).
enum OpenSSHCipher: String {
    case none
    case tripleDESCBC = "3des-cbc"
    case aes128CTR = "aes128-ctr"
    case aes192CTR = "aes192-ctr"
    case aes256CTR = "aes256-ctr"
    case aes128CBC = "aes128-cbc"
    case aes192CBC = "aes192-cbc"
    case aes256CBC = "aes256-cbc"
    case aes128GCM = "aes128-gcm@openssh.com"
    case aes256GCM = "aes256-gcm@openssh.com"
    case chaCha20Poly1305 = "chacha20-poly1305@openssh.com"

    /// Cipher key length in bytes.
    var keyLength: Int {
        switch self {
        case .none: 0
        case .aes128CTR, .aes128CBC, .aes128GCM: 16
        case .tripleDESCBC, .aes192CTR, .aes192CBC: 24
        case .aes256CTR, .aes256CBC, .aes256GCM: 32
        // Two ChaCha20 keys: the main key, then the one SSH packets encrypt their length with.
        case .chaCha20Poly1305: 64
        }
    }

    /// IV length in bytes.
    var ivLength: Int {
        switch self {
        case .none, .chaCha20Poly1305: 0
        case .tripleDESCBC: 8
        case .aes128GCM, .aes256GCM: 12
        default: 16
        }
    }

    /// Block size the private section is padded to, and its length a multiple of.
    var blockSize: Int {
        switch self {
        case .none, .tripleDESCBC, .chaCha20Poly1305: 8
        default: 16
        }
    }

    /// Length of the authentication tag that follows the encrypted private section.
    var tagLength: Int {
        switch self {
        case .aes128GCM, .aes256GCM: 16
        case .chaCha20Poly1305: OpenSSLMAC.poly1305TagLength
        default: 0
        }
    }

    /// OpenSSL's name for the cipher. ChaCha20-Poly1305 is OpenSSH's own construction, built in
    /// ``OpenSSHChaCha20Poly1305`` from OpenSSL's ChaCha20 and Poly1305.
    private var openSSLName: String {
        switch self {
        case .none: "NULL"
        case .tripleDESCBC: "DES-EDE3-CBC"
        case .aes128CTR: "AES-128-CTR"
        case .aes192CTR: "AES-192-CTR"
        case .aes256CTR: "AES-256-CTR"
        case .aes128CBC: "AES-128-CBC"
        case .aes192CBC: "AES-192-CBC"
        case .aes256CBC: "AES-256-CBC"
        case .aes128GCM: "AES-128-GCM"
        case .aes256GCM: "AES-256-GCM"
        case .chaCha20Poly1305: preconditionFailure("chacha20-poly1305@openssh.com has no OpenSSL equivalent")
        }
    }

    /// Encrypts a padded private section. Only non-AEAD ciphers are supported, since key files are only written with
    /// aes256-ctr.
    func encrypt(_ plaintext: Data, key: Data, iv: Data) throws -> Data {
        precondition(tagLength == 0, "Writing \(rawValue)-encrypted OpenSSH keys is not supported")
        return try OpenSSLCipher(name: openSSLName).encrypt(plaintext, key: key, iv: iv)
    }

    /// Decrypts a private section, verifying `tag` for AEAD ciphers.
    func decrypt(_ ciphertext: Data, key: Data, iv: Data, tag: Data) throws -> Data {
        if self == .chaCha20Poly1305 {
            return try OpenSSHChaCha20Poly1305.decrypt(ciphertext, key: key, tag: tag)
        }
        return try OpenSSLCipher(name: openSSLName).decrypt(ciphertext, key: key, iv: iv, tag: tag)
    }
}

/// OpenSSH's `chacha20-poly1305@openssh.com` (`PROTOCOL.chacha20poly1305`), as `ssh-keygen` applies it to a private
/// section: with sequence number 0 and nothing encrypted ahead of the section, so only the main key is used.
///
/// The main key encrypts 32 zero bytes with block counter 0 to make the Poly1305 key, which authenticates the
/// ciphertext, and encrypts the section itself from block counter 1. OpenSSH uses the original ChaCha20, with a 64-bit
/// block counter and a 64-bit nonce, the sequence number in big-endian order.
enum OpenSSHChaCha20Poly1305 {
    /// Byte count of each of the two ChaCha20 keys.
    private static let keyLength = 32

    /// Decrypts `ciphertext` with the main key, the first half of `key`, after checking `tag` against it.
    ///
    /// - Throws: ``AsymmetricCryptographyError/incorrectPassphrase`` when `tag` does not match: for a key file the key
    /// comes from the passphrase, so a mismatch means the wrong one, as an AES-GCM tag does.
    static func decrypt(_ ciphertext: Data, key: Data, tag: Data) throws -> Data {
        precondition(key.count == 2 * keyLength, "chacha20-poly1305@openssh.com takes two 32-byte keys")
        let mainKey = key.prefix(keyLength)
        let chacha = try OpenSSLCipher(name: "ChaCha20")

        let polyKey = try chacha.encrypt(
            Data(count: OpenSSLMAC.poly1305KeyLength),
            key: mainKey,
            iv: iv(blockCounter: 0)
        )
        let expected = try OpenSSLMAC.poly1305(ciphertext, key: polyKey)
        guard matches(tag, expected) else {
            throw AsymmetricCryptographyError.incorrectPassphrase
        }
        return try chacha.decrypt(ciphertext, key: mainKey, iv: iv(blockCounter: 1))
    }

    /// Whether `tag` is `expected`, compared in time that does not depend on where they differ.
    private static func matches(_ tag: Data, _ expected: Data) -> Bool {
        guard tag.count == expected.count else {
            return false
        }
        var difference: UInt8 = 0
        for (byte, expectedByte) in zip(tag, expected) {
            difference |= byte ^ expectedByte
        }
        return difference == 0
    }

    /// The 16-byte IV OpenSSL's ChaCha20 takes for `blockCounter` and sequence number 0.
    ///
    /// OpenSSL loads its IV into the four state words that follow the key, the first of them the block counter, all
    /// little-endian. The original ChaCha20 holds a 64-bit block counter in the first two words and the nonce in the
    /// last two, so the counter in little-endian order followed by the nonce, all zeros, is the same state.
    private static func iv(blockCounter: UInt64) -> Data {
        withUnsafeBytes(of: blockCounter.littleEndian) { Data($0) } + Data(count: 8)
    }
}
