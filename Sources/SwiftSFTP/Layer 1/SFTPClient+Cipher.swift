import Foundation

// MARK: SFTPClientProtocol + Cipher

public extension SFTPClient {
    /// The cipher negotiated for each direction of the connection, or `nil` for a direction before the handshake, after
    /// closing the client, or when the server chose a legacy cipher that ``CipherAlgorithm`` has no case for.
    var cipher: (clientToServer: CipherAlgorithm?, serverToClient: CipherAlgorithm?) {
        withSessionIO {
            guard !closed else {
                return (nil, nil)
            }

            return (
                clientToServer: CipherAlgorithm(
                    negotiatedMethod: SessionMethods(session: session, methodType: .encryptClientToServer)
                ),
                serverToClient: CipherAlgorithm(
                    negotiatedMethod: SessionMethods(session: session, methodType: .encryptServerToClient)
                )
            )
        }
    }
}

// MARK: Cipher configuration

extension SFTPClient {
    /// Applies the cipher preferences before the handshake. An empty preference leaves libssh2's default order for its
    /// direction.
    ///
    /// The preferred ciphers go first, then every other cipher libssh2 supports in its own order, so a server that
    /// offers none of the preferred ones still connects. If a preference cannot be applied, that direction keeps
    /// libssh2's defaults.
    static func configureCiphers(
        session: borrowing LibSSH2Session,
        clientToServerPreference: [CipherAlgorithm],
        serverToClientPreference: [CipherAlgorithm]
    ) {
        for (methodType, preference) in [
            (LibSSH2SessionMethodType.encryptClientToServer, clientToServerPreference),
            (.encryptServerToClient, serverToClientPreference),
        ] where !preference.isEmpty {
            let preferred = preference.map(\.rawValue)
            let supported = (try? SessionSupportedAlgs(session: session, methodType: methodType)) ?? []
            let names = preferred + supported.filter { !preferred.contains($0) }
            try? SessionMethodPreference(
                session: session,
                methodType: methodType,
                preferences: names.joined(separator: ",")
            )
        }
    }
}

/// The cipher preference that suits the platform SwiftSFTP is built for, and the default of every initializer that
/// takes a `cipherPreference`.
///
/// - Windows, 32-bit Arm, and 32-bit x86 build OpenSSL without assembly, so AES runs in portable C there, a few times
/// slower than ChaCha20-Poly1305: the preference is ``CipherAlgorithm/chacha20Poly1305``.
/// - Every other platform builds OpenSSL with assembly, which uses the CPU's AES instructions, faster than libssh2's
/// portable C ChaCha20-Poly1305: the preference is ``CipherAlgorithm/aes256GCM``.
///
/// The ciphers the preference leaves out follow in libssh2's own order, so a server that does not offer the preferred
/// cipher still connects with another one.
public var recommendedCipherPreference: (clientToServer: [CipherAlgorithm], serverToClient: [CipherAlgorithm]) {
    #if os(Windows) || arch(arm) || arch(i386)
        (clientToServer: [.chacha20Poly1305], serverToClient: [.chacha20Poly1305])
    #else
        (clientToServer: [.aes256GCM], serverToClient: [.aes256GCM])
    #endif
}
