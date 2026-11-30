/// An SSH cipher that SwiftSFTP can ask the server for, or that a connection negotiated.
///
/// The cases follow libssh2's default order of preference. The legacy ciphers that the `LegacyAlgorithms` trait enables
/// have no case here: a connection that negotiates one reports `nil` from ``SFTPClientProtocol/cipher``.
public enum CipherAlgorithm: String, Codable, Sendable, CaseIterable {
    /// `chacha20-poly1305@openssh.com`. libssh2 computes it with its own portable C code, at a few hundred MB/s.
    case chacha20Poly1305 = "chacha20-poly1305@openssh.com"
    /// `aes256-gcm@openssh.com`, computed by OpenSSL, with the CPU's AES instructions where it has them.
    case aes256GCM = "aes256-gcm@openssh.com"
    /// `aes128-gcm@openssh.com`, computed by OpenSSL, with the CPU's AES instructions where it has them.
    case aes128GCM = "aes128-gcm@openssh.com"
    case aes256CTR = "aes256-ctr"
    case aes192CTR = "aes192-ctr"
    case aes128CTR = "aes128-ctr"
    case aes256CBC = "aes256-cbc"
    case aes192CBC = "aes192-cbc"
    case aes128CBC = "aes128-cbc"

    /// The name libssh2 reports for the cipher it negotiated, which is `rijndael-cbc@lysator.liu.se` for an
    /// `aes256-cbc` that the server offered under its old name.
    init?(negotiatedMethod: String?) {
        guard let negotiatedMethod else {
            return nil
        }

        if negotiatedMethod == "rijndael-cbc@lysator.liu.se" {
            self = .aes256CBC
            return
        }

        self.init(rawValue: negotiatedMethod)
    }
}
