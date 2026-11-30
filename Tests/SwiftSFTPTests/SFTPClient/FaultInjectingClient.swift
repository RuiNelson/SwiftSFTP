@testable import SwiftSFTP
import Foundation

/// Failures to inject into a transfer, shared by a client, every fork of it, and every file handle they open.
///
/// Each hook runs in the task that made the call, so a hook can cancel that task with `withUnsafeCurrentTask`.
struct InjectedFaults: Sendable {
    /// Runs before each `fork`.
    var beforeFork: @Sendable () throws -> Void = {
    }

    /// Runs before each `openFile`, with the path about to be opened.
    var beforeOpenFile: @Sendable (_ path: String) throws -> Void = { _ in }
    /// Rewrites what each path `stat` returns.
    var afterStat: @Sendable (FileMetadata?) -> FileMetadata? = { $0 }
    /// Runs after each write the server accepted, and returns the byte count to report in its place.
    var afterWrite: @Sendable (_ data: Data, _ written: Int) throws -> Int = { $1 }
    /// Runs before each `rename`.
    var beforeRename: @Sendable () throws -> Void = {
    }

    /// Runs before each `deleteFile`, with the path about to be deleted.
    var beforeDeleteFile: @Sendable (_ path: String) throws -> Void = { _ in }
}

/// An error a fault throws, distinct from anything the library raises.
struct InjectedFailure: Error, Equatable {
}

/// Forwards to a real ``SFTPClient`` and applies ``InjectedFaults`` on the way.
final class FaultInjectingClient: SFTPClientProtocol {
    let base: SFTPClient
    let faults: InjectedFaults

    init(wrapping base: SFTPClient, faults: InjectedFaults) {
        self.base = base
        self.faults = faults
    }

    init(
        _ openSocketIn: TCPLocation,
        hostKeyAcceptance: HostKeyAcceptance,
        authentication: UserAuthentication,
        compressionPreference: (clientToServer: [CompressionAlgorithm], serverToClient: [CompressionAlgorithm]),
        cipherPreference: (clientToServer: [CipherAlgorithm], serverToClient: [CipherAlgorithm]),
        loginTimeOut: TimeInterval,
        operationsTimeOut: TimeInterval?,
        deinitErrorHandler: @escaping DeinitErrorHandler
    ) async throws {
        base = try await SFTPClient(
            openSocketIn,
            hostKeyAcceptance: hostKeyAcceptance,
            authentication: authentication,
            compressionPreference: compressionPreference,
            cipherPreference: cipherPreference,
            loginTimeOut: loginTimeOut,
            operationsTimeOut: operationsTimeOut,
            deinitErrorHandler: deinitErrorHandler
        )
        faults = InjectedFaults()
    }

    static func preflightConfigurationCheck(
        _ openSocketIn: TCPLocation,
        hostKeyAcceptance: HostKeyAcceptance,
        authentication: UserAuthentication
    ) throws(SFTPClientInvalidConfig) {
        try SFTPClient.preflightConfigurationCheck(
            openSocketIn,
            hostKeyAcceptance: hostKeyAcceptance,
            authentication: authentication
        )
    }

    static func getServerHostKey(
        _ openSocketIn: TCPLocation,
        timeOut: TimeInterval
    ) async throws -> String {
        try await SFTPClient.getServerHostKey(
            openSocketIn,
            timeOut: timeOut
        )
    }

    static func getServerPublicKey(_ location: TCPLocation, timeOut: TimeInterval) async throws -> PublicKey {
        try await SFTPClient.getServerPublicKey(location, timeOut: timeOut)
    }

    // MARK: Connection

    func close() async throws {
        try await base.close()
    }

    var closed: Bool {
        base.closed
    }

    func fork() async throws -> FaultInjectingClient {
        try faults.beforeFork()
        return try await FaultInjectingClient(wrapping: base.fork(), faults: faults)
    }

    // MARK: Session

    var banner: String {
        get async throws { try await base.banner }
    }

    var latency: TimeInterval {
        get async throws { try await base.latency }
    }

    var timeout: TimeInterval {
        get { base.timeout }
        set { base.timeout = newValue }
    }

    var teardownGracePeriod: TimeInterval {
        get { base.teardownGracePeriod }
        set { base.teardownGracePeriod = newValue }
    }

    var readAhead: Int {
        get { base.readAhead }
        set { base.readAhead = newValue }
    }

    var writeAhead: Int {
        get { base.writeAhead }
        set { base.writeAhead = newValue }
    }

    // MARK: Transfers

    /// Runs the library's own transfer on this client, so every step goes through the faults.
    func upload(
        from localURL: URL,
        to remotePath: String,
        resume: Bool,
        bufferSize: Int,
        permissions: POSIXPermissions,
        continuation: @escaping TransferProgress
    ) async throws {
        try await uploadInPlace(
            from: localURL,
            to: remotePath,
            resume: resume,
            bufferSize: bufferSize,
            permissions: permissions,
            continuation: continuation
        )
    }

    func download(
        from remotePath: String,
        to localURL: URL,
        resume: Bool,
        bufferSize: Int,
        continuation: @escaping TransferProgress
    ) async throws {
        try await downloadInPlace(
            from: remotePath,
            to: localURL,
            resume: resume,
            bufferSize: bufferSize,
            continuation: continuation
        )
    }

    var compression: (clientToServer: CompressionAlgorithm, serverToClient: CompressionAlgorithm) {
        base.compression
    }

    var cipher: (clientToServer: CipherAlgorithm?, serverToClient: CipherAlgorithm?) {
        base.cipher
    }

    func setKeepAlive(
        every interval: TimeInterval?,
        requestsReply: Bool,
        onFailure: (@Sendable (LibSSH2Error) async -> Void)?
    ) async throws {
        try await base.setKeepAlive(every: interval, requestsReply: requestsReply, onFailure: onFailure)
    }

    // MARK: Inspection

    var currentWorkingDirectory: String {
        get async throws { try await base.currentWorkingDirectory }
    }

    func listDirectory(path: String, recursive: Bool) async throws -> [FileMetadata] {
        try await base.listDirectory(path: path, recursive: recursive)
    }

    func statFile(path: String, followLink: Bool) async throws -> FileMetadata? {
        try await base.statFile(path: path, followLink: followLink)
    }

    func statDirectory(path: String, followLink: Bool) async throws -> FileMetadata? {
        try await base.statDirectory(path: path, followLink: followLink)
    }

    func stat(path: String, followLink: Bool) async throws -> FileMetadata? {
        try await faults.afterStat(base.stat(path: path, followLink: followLink))
    }

    func filesystemStat(path: String) async throws -> FilesystemStat {
        try await base.filesystemStat(path: path)
    }

    // MARK: File and directory operations

    func createDirectory(path: String, makePath: Bool, mode: POSIXPermissions) async throws {
        try await base.createDirectory(path: path, makePath: makePath, mode: mode)
    }

    func setAttributes(path: String, attributes: FileAttributes) async throws {
        try await base.setAttributes(path: path, attributes: attributes)
    }

    func setAttributes(
        path: String,
        size: FileSize?,
        owner: (uid: Int, gid: Int)?,
        date: (modification: Date, access: Date)?,
        permissions: POSIXPermissions?
    ) async throws {
        try await base.setAttributes(path: path, size: size, owner: owner, date: date, permissions: permissions)
    }

    func rename(from: String, to: String) async throws {
        try faults.beforeRename()
        try await base.rename(from: from, to: to)
    }

    func renameNonPosix(from: String, to: String, options: RenameOptions) async throws {
        try await base.renameNonPosix(from: from, to: to, options: options)
    }

    func deleteFile(path: String) async throws {
        try faults.beforeDeleteFile(path)
        try await base.deleteFile(path: path)
    }

    func deleteDirectory(path: String) async throws {
        try await base.deleteDirectory(path: path)
    }

    func delete(path: String) async throws {
        try await base.delete(path: path)
    }

    // MARK: Symlinks

    func followLink(path: String) async throws -> String {
        try await base.followLink(path: path)
    }

    func createSymLink(path: String, destination: String) async throws {
        try await base.createSymLink(path: path, destination: destination)
    }

    // MARK: Files

    func openFile(
        _ flags: OpenFlags,
        path: String,
        permissions: POSIXPermissions
    ) async throws -> any SFTPFileProtocol {
        try faults.beforeOpenFile(path)
        return try await FaultInjectingFile(
            wrapping: base.openFile(flags, path: path, permissions: permissions),
            faults: faults
        )
    }
}

/// Forwards to a real file handle and applies ``InjectedFaults/afterWrite`` to its writes.
final class FaultInjectingFile: SFTPFileProtocol {
    let base: any SFTPFileProtocol
    let faults: InjectedFaults

    init(wrapping base: any SFTPFileProtocol, faults: InjectedFaults) {
        self.base = base
        self.faults = faults
    }

    var offset: UInt64 {
        get { base.offset }
        set { base.offset = newValue }
    }

    func read() async throws -> Data? {
        try await base.read()
    }

    func read(upTo: Int) async throws -> Data? {
        try await base.read(upTo: upTo)
    }

    @discardableResult func write(_ data: Data) async throws -> Int {
        try await faults.afterWrite(data, base.write(data))
    }

    func fsync() async throws {
        try await base.fsync()
    }

    func close() async throws {
        try await base.close()
    }

    var closed: Bool {
        base.closed
    }

    func set(_ attributes: FileAttributes) async throws {
        try await base.set(attributes)
    }

    func set(
        size: FileSize?,
        owner: (uid: Int, gid: Int)?,
        date: (modification: Date, access: Date)?,
        permissions: POSIXPermissions?
    ) async throws {
        try await base.set(size: size, owner: owner, date: date, permissions: permissions)
    }

    var stat: FileAttributes {
        get async throws { try await base.stat }
    }

    var statFilesystem: FilesystemStat {
        get async throws { try await base.statFilesystem }
    }
}

// MARK: - Fault helpers

/// Lets a fault fire once across every worker of a transfer.
final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var fired = false

    /// Returns `true` the first time it is called, and `false` ever after.
    func claim() -> Bool {
        lock.withLock {
            defer { fired = true }
            return !fired
        }
    }
}

/// A switch one part of a test flips for another part to read.
final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false

    var isSet: Bool {
        lock.withLock { value }
    }

    func set() {
        lock.withLock { value = true }
    }
}

/// Holds a transfer's task so that something inside the transfer can cancel it, even before the task is stored.
final class CancellationSlot: @unchecked Sendable {
    private let lock = NSLock()
    private var task: Task<Void, any Error>?
    private var requested = false

    func hold(_ task: Task<Void, any Error>) {
        lock.withLock {
            self.task = task
            if requested {
                task.cancel()
            }
        }
    }

    func cancel() {
        lock.withLock {
            requested = true
            task?.cancel()
        }
    }
}

/// Cancels the task that is running the caller.
func cancelCurrentTask() {
    withUnsafeCurrentTask { $0?.cancel() }
}
