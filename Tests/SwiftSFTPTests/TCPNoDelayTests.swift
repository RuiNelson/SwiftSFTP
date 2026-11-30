@testable import SwiftSFTP
import Foundation
import Testing

#if !os(Windows)
    @Suite("TCP_NODELAY", .serialized)
    struct TCPNoDelayTests {
        private func noDelayValue(noDelay: Bool?) throws -> Int32 {
            try SSHInit()
            defer { SSHExit() }

            let session = try SessionInit()
            defer { try? SessionFree(session: session) }
            SessionSetBlocking(session: session, blocking: true)
            SessionSetTimeout(session: session, timeoutMilliseconds: 15000)

            let socket = if let noDelay {
                try SessionHandshakeTCP(session: session, host: TS.hostname, port: TS.port, noDelay: noDelay)
            }
            else {
                try SessionHandshakeTCP(session: session, host: TS.hostname, port: TS.port)
            }
            defer { try? CloseSocket(socket) }

            var value: Int32 = -1
            var length = socklen_t(MemoryLayout<Int32>.size)
            #expect(getsockopt(socket, Int32(IPPROTO_TCP), TCP_NODELAY, &value, &length) == 0)
            return value
        }

        @Test("a connection sets TCP_NODELAY by default")
        func enabledByDefault() throws {
            #expect(try noDelayValue(noDelay: nil) != 0)
        }

        @Test("noDelay: false leaves Nagle's algorithm on")
        func disabled() throws {
            #expect(try noDelayValue(noDelay: false) == 0)
        }

        @Test("noDelay survives a Codable round trip")
        func codableRoundTrip() throws {
            for noDelay in [true, false] {
                let location = TCPLocation(hostname: "example.com", port: 2222, noDelay: noDelay)
                let decoded = try JSONDecoder().decode(TCPLocation.self, from: JSONEncoder().encode(location))
                #expect(decoded == location)
            }
        }
    }
#endif
