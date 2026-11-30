@testable import SwiftSFTP
import Foundation
import Testing

/// The pool's bookkeeping, with clients that never log in: forking one fails at once, as against a server that is down.
@Suite("Swarm pool")
struct SwarmPoolTests {
    @Test("shrinking while every connection is broken and its replacement is logging in")
    func decreaseWhileEveryConnectionIsBroken() async throws {
        let clients = try (0 ..< 3).map { _ in try unconnectedClient() }
        // A long delay keeps the replacements pending for the whole test.
        let pool = SwarmPool(
            clients: clients,
            options: SwarmOptions(replaceBrokenConnections: (tries: 2, delay: 60)),
            settings: SwarmSettings(from: clients[0])
        )
        for client in clients {
            await pool.markBroken(ObjectIdentifier(client), failure: LibSSH2Error.socketDisconnect(nil))
        }
        var counts = await pool.counts
        #expect(counts.healthy == 0 && counts.target == 3)

        // Retiring a healthy connection would mean retiring one of none.
        let closing = await pool.decrease(by: 1)
        #expect(closing.isEmpty)
        counts = await pool.counts
        #expect(counts.healthy == 0 && counts.target == 2)

        // One retired connection stays open to fork replacements from.
        #expect(await pool.openClients.count == 1)
        for client in await pool.close() {
            await SwarmPool.closeQuietly(client)
        }
    }

    @Test("shrinking while a replacement logs in gives up the replacement, not a working connection")
    func decreaseWhileReplacementIsPending() async throws {
        let clients = try (0 ..< 3).map { _ in try unconnectedClient() }
        // A long delay keeps the replacement pending for the whole test.
        let pool = SwarmPool(
            clients: clients,
            options: SwarmOptions(replaceBrokenConnections: (tries: 2, delay: 60)),
            settings: SwarmSettings(from: clients[0])
        )
        await pool.markBroken(ObjectIdentifier(clients[0]), failure: LibSSH2Error.socketDisconnect(nil))
        var counts = await pool.counts
        #expect(counts.healthy == 2 && counts.target == 3)

        // The two working connections are exactly the new target: none of them leaves.
        let closing = await pool.decrease(by: 1)
        #expect(closing.isEmpty)
        counts = await pool.counts
        #expect(counts.healthy == 2 && counts.target == 2)
        #expect(await pool.openClients.count == 2)

        for client in await closing + (pool.close()) {
            await SwarmPool.closeQuietly(client)
        }
    }

    @Test("a broken connection with open handles stays open until they close")
    func brokenConnectionWaitsForHandles() async throws {
        let clients = try (0 ..< 2).map { _ in try unconnectedClient() }
        let pool = SwarmPool(
            clients: clients,
            options: SwarmOptions(replaceBrokenConnections: (tries: 0, delay: 0)),
            settings: SwarmSettings(from: clients[0])
        )
        let member = ObjectIdentifier(clients[0])
        let handle = Foundation.UUID()
        await pool.handleOpened(handle, on: member)
        await pool.markBroken(member, failure: LibSSH2Error.timeout(nil))
        #expect(await pool.counts.healthy == 1)
        #expect(await pool.openClients.count == 2)

        // Reporting the close twice, as close() and deinit both do, changes nothing.
        await pool.handleClosed(handle, on: member)
        await pool.handleClosed(handle, on: member)
        let open = await pool.openClients
        #expect(open.count == 1)
        #expect(open.first === clients[1])
        _ = await pool.close()
    }

    @Test("a leased connection takes a settings change before its operation")
    func leaseAppliesNewSettings() async throws {
        let client = try unconnectedClient()
        let settings = SwarmSettings(from: client)
        let pool = SwarmPool(clients: [client], options: .default, settings: settings)
        settings.update { $0.readAhead = 4 * 1024 * 1024 }

        let readAhead = try await pool.withLease { $0.client.readAhead }
        #expect(readAhead == 4 * 1024 * 1024)
        _ = await pool.close()
    }

    @Test("two quick settings changes leave every connection on the later one, a busy one included")
    func quickChangesSettleOnTheLast() async throws {
        // The tasks of the two changes run in either order; before the fix, about a third of the rounds left a
        // connection on the first value for good.
        for round in 0 ..< 5 {
            let clients = try (0 ..< 2).map { _ in try unconnectedClient() }
            let swarm = try await SFTPSwarm(clients)
            // A call in flight on the first connection holds its session I/O lock: the first change's task waits there
            // while the second change starts.
            let holding = DispatchSemaphore(value: 0)
            let release = DispatchSemaphore(value: 0)
            Thread.detachNewThread {
                clients[0].withSessionIO {
                    holding.signal()
                    release.wait()
                }
            }
            await withCheckedContinuation { continuation in
                DispatchQueue.global().async {
                    holding.wait()
                    continuation.resume()
                }
            }

            swarm.timeout = 5
            try await Task.sleep(nanoseconds: 50_000_000)
            swarm.timeout = 30
            try await Task.sleep(nanoseconds: 50_000_000)
            release.signal()
            try await Task.sleep(nanoseconds: 300_000_000)

            #expect(clients.map(\.timeout) == [30, 30], "round \(round)")
            for client in clients {
                let seen = try await swarm.pool.withLease(preferring: ObjectIdentifier(client)) { $0.client.timeout }
                #expect(seen == 30, "round \(round)")
            }
            try? await swarm.close()
        }
    }

    @Test("a file opened through the swarm reads and writes at an offset in one step")
    func swarmFilePositionalIO() async throws {
        let client = try unconnectedClient()
        let pool = SwarmPool(clients: [client], options: .default, settings: SwarmSettings(from: client))
        let inner = PositionalRecordingFile()
        let file = SwarmFile(inner, on: ObjectIdentifier(client), pool: pool)

        #expect(try await file.pread(upTo: 4, at: 10) == Data(count: 4))
        #expect(try await file.pwrite(Data([1, 2]), at: 20) == 2)
        // Not by setting the offset, reading or writing, and setting it back, which another task could see.
        #expect(inner.calls == ["pread 4 at 10", "pwrite 2 at 20"])
        _ = await pool.close()
    }

    @Test("only network and session failures count as a broken connection")
    func classification() {
        #expect(LibSSH2Error.socketDisconnect(nil).indicatesBrokenConnection)
        #expect(LibSSH2Error.timeout(nil).indicatesBrokenConnection)
        #expect(LibSSH2Error.channelOutOfOrder(nil).indicatesBrokenConnection)
        #expect(LibSSH2Error.sftp(status: .connectionLost).indicatesBrokenConnection)
        #expect(LibSSH2Error.sftp(status: .badMessage).indicatesBrokenConnection)
        #expect(MisuseError.clientUsedAfterClosing.indicatesBrokenConnection)

        #expect(!LibSSH2Error.sftp(status: .noSuchFile).indicatesBrokenConnection)
        #expect(!LibSSH2Error.sftp(status: .permissionDenied).indicatesBrokenConnection)
        #expect(!FileTransferErrors.transferCancelled.indicatesBrokenConnection)
        #expect(!CancellationError().indicatesBrokenConnection)
        #expect(!SwarmError.closed.indicatesBrokenConnection)
        #expect(!CocoaError(.fileWriteOutOfSpace).indicatesBrokenConnection)
    }
}

/// A client that never logs in; forking it fails at once.
private func unconnectedClient() throws -> SFTPClient {
    try SFTPClient(
        unconnectedTo: TCPLocation(hostname: "localhost", port: 1),
        authentication: UserAuthentication(name: "unused", auth: .password("unused"))
    )
}

/// A file that records the calls it gets, and reads and writes at an offset in one step, as an ``SFTPFile`` does.
private final class PositionalRecordingFile: SFTPFileProtocol, AtomicPositionalIO, @unchecked Sendable {
    private let lock = NSLock()
    private var _calls: [String] = []

    var calls: [String] {
        lock.withLock { _calls }
    }

    private func record(_ call: String) {
        lock.withLock { _calls.append(call) }
    }

    var offset: FileOffset {
        get { 0 }
        set { record("offset = \(newValue)") }
    }

    var closed: Bool {
        false
    }

    func read(upTo: Int) async throws -> Data? {
        record("read \(upTo)")
        return Data(count: upTo)
    }

    func read(upTo: Int, readAheadLimit _: FileOffset?) async throws -> Data? {
        record("read \(upTo)")
        return Data(count: upTo)
    }

    func write(_ data: Data) async throws -> Int {
        record("write \(data.count)")
        return data.count
    }

    func fsync() async throws {
    }

    func close() async throws {
    }

    func set(_: FileAttributes) async throws {
    }

    func set(
        size _: FileSize?,
        owner _: (uid: Int, gid: Int)?,
        date _: (modification: Date, access: Date)?,
        permissions _: POSIXPermissions?
    ) async throws {
    }

    var stat: FileAttributes {
        get async throws { throw CancellationError() }
    }

    var statFilesystem: FilesystemStat {
        get async throws { throw CancellationError() }
    }

    func positionalRead(upTo: Int, at fileOffset: FileOffset) async throws -> Data? {
        record("pread \(upTo) at \(fileOffset)")
        return Data(count: upTo)
    }

    func positionalWrite(_ data: Data, at fileOffset: FileOffset) async throws -> Int {
        record("pwrite \(data.count) at \(fileOffset)")
        return data.count
    }
}
