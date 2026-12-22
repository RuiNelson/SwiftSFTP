@testable import SwiftSFTP
import Foundation
import Testing

/// Requests larger than what is left of the server's channel window, which libssh2 sends in parts.
///
/// They run against the Dropbear test servers (`./Scripts/test-server-up.sh`), whose windows are small enough for that.
/// A request resent from its start after a short write desynchronizes the SFTP stream, and the call then times out.
@Suite("SFTPClient: Short Writes", .serialized)
struct SFTPClientShortWrites {
    // MARK: - posix-rename

    @Test("rename with paths larger than the window")
    func renameLongPaths() async throws {
        try await withLongDirectory { client, directory in
            let (source, destination) = ("\(directory)/a", "\(directory)/b")
            try await createFile(client, path: source)
            try await client.rename(from: source, to: destination)

            #expect(try await client.stat(path: source, followLink: true) == nil)
            #expect(try await client.stat(path: destination, followLink: true) != nil)
        }
    }

    @Test("rename with long paths right after a large upload")
    func renameLongPathsAfterUpload() async throws {
        try await withLongDirectory { client, directory in
            let (source, destination) = ("\(directory)/a", "\(directory)/b")
            let data = Data(repeating: 0xA5, count: 4 * 1024 * 1024)
            let file = try await client.openFile(
                [.write, .create, .truncate],
                path: source,
                permissions: .serverDefault
            )
            try await file.write(data)
            try await file.close()
            try await client.rename(from: source, to: destination)

            let metadata = try await client.stat(path: destination, followLink: true)
            #expect(metadata?.attributes.fileSize == UInt64(data.count))
        }
    }

    // MARK: - rename

    @Test("renameNonPosix with paths larger than the window")
    func renameNonPosixLongPaths() async throws {
        try await withLongDirectory { client, directory in
            let (source, destination) = ("\(directory)/a", "\(directory)/b")
            try await createFile(client, path: source)

            // libssh2 does not resume a short write of a plain SSH_FXP_RENAME.
            await withKnownIssue {
                try await client.renameNonPosix(from: source, to: destination)
            }
        }
    }

    // MARK: - statvfs, fstatvfs and fsync

    @Test("filesystemStat with a request larger than the window")
    func filesystemStat() async throws {
        try await withDropbearClient(port: TS.dropbearTinyWindowPort) { client in
            for _ in 0 ..< 3 {
                let stat = try await client.filesystemStat(path: TS.fixturesPath)
                #expect(stat.availableSize > 0)
            }
        }
    }

    @Test("statFilesystem of an open file with a request larger than the window")
    func fileStatFilesystem() async throws {
        try await withTinyWindowFile { file in
            for _ in 0 ..< 3 {
                let stat = try await file.statFilesystem
                #expect(stat.availableSize > 0)
            }
        }
    }

    @Test("fsync with a request larger than the window")
    func fsync() async throws {
        try await withTinyWindowFile { file in
            for _ in 0 ..< 3 {
                try await file.write(Data("SwiftSFTP".utf8))
                try await file.fsync()
            }
        }
    }

    // MARK: - Helpers

    private func createFile(_ client: SFTPClient, path: String) async throws {
        let file = try await client.openFile([.write, .create, .truncate], path: path, permissions: .serverDefault)
        try await file.close()
    }

    private func withDropbearClient(port: Int, _ body: (SFTPClient) async throws -> Void) async throws {
        let client: SFTPClient
        do {
            client = try await loginWithRetry { try await makeClient(port: port, timeout: 5) }
        }
        catch {
            Issue.record("Dropbear test server unavailable: \(error)")
            return
        }
        do {
            try await body(client)
        }
        catch {
            try? await client.close()
            throw error
        }
        try await client.close()
    }

    /// Runs `body` with a new file open for writing on the server with the 36-byte window.
    private func withTinyWindowFile(_ body: (any SFTPFileProtocol) async throws -> Void) async throws {
        // Relative and short, so the requests that stat and delete the file fit in the window.
        let path = String(UUID().uuidString.prefix(6))

        try await withDropbearClient(port: TS.dropbearTinyWindowPort) { client in
            let file = try await client.openFile(
                [.write, .create, .truncate],
                path: path,
                permissions: .serverDefault
            )
            try await body(file)
            try await file.close()
        }
        try await withDropbearClient(port: TS.dropbearPort) { client in
            try await client.deleteFile(path: path)
        }
    }

    /// Runs `body` with a directory whose path has over 3000 bytes, so a rename inside it does not fit in the 6000-byte
    /// window, but a request with a single path does.
    private func withLongDirectory(_ body: (SFTPClient, String) async throws -> Void) async throws {
        let root = uniqueRemotePath("short-write")
        let directory = root + String(repeating: "/" + String(repeating: "d", count: 250), count: 12)

        try await withDropbearClient(port: TS.dropbearPort) { client in
            try await client.createDirectory(path: directory, makePath: true, mode: .serverDefault)
            try await body(client, directory)
        }
        // On a connection of its own, since a failed test may have broken the other one.
        try await withDropbearClient(port: TS.dropbearPort) { client in
            try await client.delete(path: root)
        }
    }
}
