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
    /// Applies the cipher preference before the handshake. An empty preference leaves libssh2's default order.
    ///
    /// The preferred ciphers go first, then every other cipher libssh2 supports in its own order, so a server that
    /// offers none of the preferred ones still connects. If the preference cannot be applied, the connection keeps
    /// libssh2's defaults.
    static func configureCiphers(session: borrowing LibSSH2Session, preference: [CipherAlgorithm]) {
        guard !preference.isEmpty else {
            return
        }

        let preferred = preference.map(\.rawValue)

        for methodType in [LibSSH2SessionMethodType.encryptClientToServer, .encryptServerToClient] {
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
