@testable import SwiftSFTP
import Foundation
import Testing

@Suite("SFTPClient: cipher preference", .serialized)
struct SFTPClientCipher {
    /// The preference and the cipher both directions then negotiate with the test server, which offers ChaCha20, both
    /// GCM ciphers and the three CTR ciphers, but no CBC.
    static let cases: [(preference: [CipherAlgorithm], negotiated: CipherAlgorithm)] = [
        ([], .chacha20Poly1305),
        ([.aes256GCM], .aes256GCM),
        ([.aes128GCM], .aes128GCM),
        ([.aes256CTR], .aes256CTR),
        ([.aes128CTR, .aes256GCM], .aes128CTR),
        ([.chacha20Poly1305], .chacha20Poly1305),
        // The server has no CBC: the next preference, then libssh2's default order, take over.
        ([.aes128CBC, .aes256CBC, .aes128GCM], .aes128GCM),
        ([.aes128CBC], .chacha20Poly1305),
        // Duplicates keep their first position.
        ([.aes256GCM, .aes128GCM, .aes256GCM], .aes256GCM),
    ]

    @Test(
        "negotiates the preferred cipher, transfers data, and keeps the preference when forking",
        arguments: cases
    )
    func cipherPreference(preference: [CipherAlgorithm], negotiated: CipherAlgorithm) async throws {
        let client = try await retryingTransientConnectionFailure {
            try await SFTPClient(
                TCPLocation(hostname: TS.hostname, port: TS.port),
                authentication: UserAuthentication(name: TS.testUser, auth: .password(TS.password)),
                cipherPreference: preference,
                loginTimeOut: 5,
                operationsTimeOut: 5
            )
        }
        do {
            let protocolClient: any SFTPClientProtocol = client
            #expect(protocolClient.cipher.clientToServer == negotiated)
            #expect(protocolClient.cipher.serverToClient == negotiated)

            let remotePath = uniqueRemotePath("cipher")
            let file = try await client.openFile([.read, .write, .create, .truncate], path: remotePath)
            do {
                let payload = Data((0 ..< 256 * 1024).map { UInt8(truncatingIfNeeded: $0 &* 31) })
                try await file.write(payload)
                file.offset = 0
                var received = Data()
                while let chunk = try await file.read(upTo: 32 * 1024) {
                    received.append(chunk)
                }
                #expect(received == payload)
            }
            catch {
                try? await file.close()
                try? await client.delete(path: remotePath)
                throw error
            }
            try await file.close()
            try await client.delete(path: remotePath)

            let fork = try await retryingTransientConnectionFailure {
                try await client.fork()
            }
            #expect(fork.cipher.clientToServer == negotiated)
            #expect(fork.cipher.serverToClient == negotiated)
            try await fork.close()
        }
        catch {
            try? await client.close()
            throw error
        }
        try await client.close()
    }

    @Test("a client that is closed reports no cipher")
    func closedClientReportsNoCipher() async throws {
        let client = try await retryingTransientConnectionFailure {
            try await SFTPClient(
                TCPLocation(hostname: TS.hostname, port: TS.port),
                authentication: UserAuthentication(name: TS.testUser, auth: .password(TS.password)),
                loginTimeOut: 5,
                operationsTimeOut: 5
            )
        }
        try await client.close()
        #expect(client.cipher.clientToServer == nil)
        #expect(client.cipher.serverToClient == nil)
    }

    @Test("a cipher name libssh2 reports maps back to its case")
    func negotiatedNames() {
        for cipher in CipherAlgorithm.allCases {
            #expect(CipherAlgorithm(negotiatedMethod: cipher.rawValue) == cipher)
        }
        #expect(CipherAlgorithm(negotiatedMethod: "rijndael-cbc@lysator.liu.se") == .aes256CBC)
        #expect(CipherAlgorithm(negotiatedMethod: "3des-cbc") == nil)
        #expect(CipherAlgorithm(negotiatedMethod: nil) == nil)
    }
}
