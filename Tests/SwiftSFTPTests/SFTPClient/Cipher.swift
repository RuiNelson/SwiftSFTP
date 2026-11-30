@testable import SwiftSFTP
import Foundation
import Testing

@Suite("SFTPClient: cipher preference", .serialized)
struct SFTPClientCipher {
    struct Case: CustomTestStringConvertible, Sendable {
        let clientToServer: [CipherAlgorithm]
        let serverToClient: [CipherAlgorithm]
        let negotiatedClientToServer: CipherAlgorithm
        let negotiatedServerToClient: CipherAlgorithm

        var testDescription: String {
            "\(clientToServer.map(\.rawValue)) / \(serverToClient.map(\.rawValue))"
        }

        /// The same preference and result in both directions.
        init(_ preference: [CipherAlgorithm], _ negotiated: CipherAlgorithm) {
            self.init(preference, negotiated, preference, negotiated)
        }

        init(
            _ clientToServer: [CipherAlgorithm],
            _ negotiatedClientToServer: CipherAlgorithm,
            _ serverToClient: [CipherAlgorithm],
            _ negotiatedServerToClient: CipherAlgorithm
        ) {
            self.clientToServer = clientToServer
            self.serverToClient = serverToClient
            self.negotiatedClientToServer = negotiatedClientToServer
            self.negotiatedServerToClient = negotiatedServerToClient
        }
    }

    /// What each preference negotiates with the test server, which offers ChaCha20, both GCM ciphers and the three CTR
    /// ciphers, but no CBC.
    static let cases: [Case] = [
        Case([], .chacha20Poly1305),
        Case([.aes256GCM], .aes256GCM),
        Case([.aes128GCM], .aes128GCM),
        Case([.aes256CTR], .aes256CTR),
        Case([.aes128CTR, .aes256GCM], .aes128CTR),
        Case([.chacha20Poly1305], .chacha20Poly1305),
        // The server has no CBC: the next preference, then libssh2's default order, take over.
        Case([.aes128CBC, .aes256CBC, .aes128GCM], .aes128GCM),
        Case([.aes128CBC], .chacha20Poly1305),
        // Duplicates keep their first position.
        Case([.aes256GCM, .aes128GCM, .aes256GCM], .aes256GCM),
        // Each direction has its own preference, and an empty one leaves libssh2's order in that direction.
        Case([.aes256GCM], .aes256GCM, [.chacha20Poly1305], .chacha20Poly1305),
        Case([.aes128CTR], .aes128CTR, [.aes128GCM], .aes128GCM),
        Case([.aes128GCM], .aes128GCM, [], .chacha20Poly1305),
        Case([], .chacha20Poly1305, [.aes256CTR], .aes256CTR),
    ]

    @Test(
        "negotiates the preferred cipher of each direction, transfers data, and keeps the preference when forking",
        arguments: cases
    )
    func cipherPreference(_ testCase: Case) async throws {
        let client = try await retryingTransientConnectionFailure {
            try await SFTPClient(
                TCPLocation(hostname: TS.hostname, port: TS.port),
                authentication: UserAuthentication(name: TS.testUser, auth: .password(TS.password)),
                cipherPreference: (clientToServer: testCase.clientToServer, serverToClient: testCase.serverToClient),
                loginTimeOut: 5,
                operationsTimeOut: 5
            )
        }
        do {
            let protocolClient: any SFTPClientProtocol = client
            #expect(protocolClient.cipher.clientToServer == testCase.negotiatedClientToServer)
            #expect(protocolClient.cipher.serverToClient == testCase.negotiatedServerToClient)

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
            #expect(fork.cipher.clientToServer == testCase.negotiatedClientToServer)
            #expect(fork.cipher.serverToClient == testCase.negotiatedServerToClient)
            try await fork.close()
        }
        catch {
            try? await client.close()
            throw error
        }
        try await client.close()
    }

    @Test("the recommended preference is ChaCha20 where OpenSSL has no assembly, and AES-256-GCM elsewhere")
    func recommendedPreferenceSuitsThePlatform() {
        #if os(Windows) || arch(arm) || arch(i386)
            let expected: CipherAlgorithm = .chacha20Poly1305
        #else
            let expected: CipherAlgorithm = .aes256GCM
        #endif
        #expect(recommendedCipherPreference.clientToServer == [expected])
        #expect(recommendedCipherPreference.serverToClient == [expected])
    }

    @Test("a client that is not given a preference negotiates the recommended cipher in both directions")
    func defaultPreferenceNegotiatesTheRecommendedCipher() async throws {
        let client = try await retryingTransientConnectionFailure {
            try await SFTPClient(
                TCPLocation(hostname: TS.hostname, port: TS.port),
                authentication: UserAuthentication(name: TS.testUser, auth: .password(TS.password)),
                loginTimeOut: 5,
                operationsTimeOut: 5
            )
        }
        #expect(client.cipher.clientToServer == recommendedCipherPreference.clientToServer.first)
        #expect(client.cipher.serverToClient == recommendedCipherPreference.serverToClient.first)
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
