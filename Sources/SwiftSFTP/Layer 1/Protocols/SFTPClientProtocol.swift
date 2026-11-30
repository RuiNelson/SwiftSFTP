import Foundation

/// A connected SFTP client interface.
///
/// `SFTPClientProtocol` models an SSH session plus an initialized SFTP subsystem. The initializer connects,
/// authenticates, and initializes SFTP, so a client that exists is logged in. Use
/// ``preflightConfigurationCheck(openSocketIn:hostKeyAcceptance:authentication:)`` to validate a configuration without
/// connecting.
///
/// Implementations normalize remote path components with PathWorks and map empty input to `"."`. Whitespace in remote
/// names is preserved. Use the explicit Windows-path conversion APIs when normalizing Windows notation.
///
/// Using the client after ``close()`` is a ``MisuseError``: a debug build stops there with an assertion failure, and a
/// release build throws it. Values no correct program passes, such as a non-positive timeout or buffer size, stop the
/// process with a precondition failure in every build.
///
/// Calling ``close()`` is optional: a client released without it closes itself, skipping the polite goodbye. Call it
/// when the moment of disconnection matters, or to unblock a call stuck on an unresponsive peer.
public protocol SFTPClientProtocol: Identifiable, Sendable, AnyObject {
    // MARK: Initialization

    /// Creates a client, opens the SSH connection, authenticates, and initializes the SFTP subsystem.
    ///
    /// The initializer first runs the checks of
    /// ``preflightConfigurationCheck(openSocketIn:hostKeyAcceptance:authentication:)``, then opens the socket,
    /// performs the SSH handshake, verifies the host key, authenticates, and initializes SFTP under `loginTimeOut`.
    /// `operationsTimeOut` applies to every blocking call after that. When a step fails, the client closes what it
    /// opened before throwing.
    ///
    /// Compression lists are ordered from most to least preferred. Duplicates are removed while preserving their first
    /// occurrence. An empty list means `[.none]`; `.none` is appended when absent to allow an uncompressed fallback. If
    /// the preferences cannot be configured, the client continues without compression in either direction. Check both
    /// members of ``compression`` when compression is required.
    ///
    /// - Parameters:
    ///   - openSocketIn: Hostname and port for the SSH server.
    ///   - hostKeyAcceptance: Host-key policy to apply during the SSH handshake.
    ///   - authentication: Username and authentication material.
    ///   - compressionPreference: Ordered compression preferences for each direction. `clientToServer` applies to data
    /// sent to the server; `serverToClient` applies to data received from it.
    ///   - cipherPreference: Ciphers to ask for first, in order of preference, for each direction. `clientToServer`
    /// applies to data sent to the server; `serverToClient` applies to data received from it. An empty list keeps
    /// libssh2's default order. The ciphers libssh2 supports that the list leaves out follow it, so a server that
    /// offers none of the listed ones still connects. Check ``cipher`` when a particular cipher is required.
    ///   - loginTimeOut: Positive timeout for the connection, handshake, authentication, and SFTP initialization, or
    /// `.infinity` for none. Any other value stops the process.
    ///   - operationsTimeOut: Positive timeout for ordinary blocking libssh2 operations. Pass `nil` or `.infinity` for
    /// no blocking timeout (libssh2 default). Zero, negative, and NaN values stop the process.
    ///   - deinitErrorHandler: Receives the failures of closing the client, and the file handles and shell agents
    /// opened from it, when they are released without `close()`. The default prints them in a debug build and ignores
    /// them in a release build.
    /// - Throws: ``SFTPClientInvalidConfig`` if validation fails or the libssh2 session cannot be created;
    /// ``HostKeyVerificationError`` when the server's host key is not accepted; ``UserAuthenticationError`` when the
    /// server does not accept the authentication; libssh2 and socket errors from connecting.
    init(
        _ openSocketIn: TCPLocation,
        hostKeyAcceptance: HostKeyAcceptance,
        authentication: UserAuthentication,
        compressionPreference: (clientToServer: [CompressionAlgorithm], serverToClient: [CompressionAlgorithm]),
        cipherPreference: (clientToServer: [CipherAlgorithm], serverToClient: [CipherAlgorithm]),
        loginTimeOut: TimeInterval,
        operationsTimeOut: TimeInterval?,
        deinitErrorHandler: @escaping DeinitErrorHandler
    ) async throws

    /// Validates a client configuration without opening a network connection.
    ///
    /// Runs the checks the initializer runs before it connects: the hostname, port, username, and authentication
    /// material are validated, a libssh2 session is created, and the host-key acceptance data is loaded into it. The
    /// session is freed before returning.
    ///
    /// - Parameters:
    ///   - openSocketIn: Hostname and port for the SSH server.
    ///   - hostKeyAcceptance: Host-key policy to validate.
    ///   - authentication: Username and authentication material.
    /// - Throws: ``SFTPClientInvalidConfig`` if validation fails or the libssh2 session cannot be created.
    static func preflightConfigurationCheck(
        _ openSocketIn: TCPLocation,
        hostKeyAcceptance: HostKeyAcceptance,
        authentication: UserAuthentication
    ) throws(SFTPClientInvalidConfig)

    /// Connects only long enough to fetch the server host key, then disconnects.
    ///
    /// This helper creates a temporary libssh2 session, applies `timeOut` for the handshake, returns the negotiated
    /// host key, and destroys the temporary session and socket before returning.
    ///
    /// - Parameters:
    ///   - openSocketIn: Hostname and port for the SSH server.
    ///   - timeOut: Positive timeout for this one-shot connection, or `.infinity` for none. Any other value stops the
    /// process.
    /// - Returns: The server host key as an OpenSSH `known_hosts` line, `{host} {algorithm} {base64}`, whose host field
    /// is ``TCPLocation/knownHostsFormat``.
    /// - Throws: libssh2/socket errors from connection and key exchange.
    static func getServerHostKey(
        _ openSocketIn: TCPLocation,
        timeOut: TimeInterval
    ) async throws -> String

    /// Connects only long enough to fetch the server host key, then disconnects, returning the key as a ``PublicKey``.
    ///
    /// Like ``getServerHostKey(_:timeOut:)``, this does not authenticate or verify the key. Check the returned key's
    /// ``PublicKey/validForSSHAuth`` before trusting it, and compare it with a key from a trusted source with `==`.
    ///
    /// - Parameters:
    ///   - location: Hostname and port for the SSH server.
    ///   - timeOut: Positive timeout for this one-shot connection, or `.infinity` for none. Any other value stops the
    /// process.
    /// - Returns: The server host key.
    /// - Throws: libssh2/socket errors from connection and key exchange; ``AsymmetricCryptographyError`` when the key
    /// is not one ``PublicKey`` supports, such as an `ssh-dss` key, or is not a valid key.
    static func getServerPublicKey(
        _ location: TCPLocation,
        timeOut: TimeInterval
    ) async throws -> PublicKey

    // MARK: Connection

    /// Closes the SFTP subsystem, disconnects and frees the SSH session, and closes the socket.
    ///
    /// Calling `close()` more than once is allowed by the concrete implementation; later calls return without doing
    /// anything.
    ///
    /// The polite SSH/SFTP goodbye needs the peer to answer, so the concrete implementation gives it a short grace
    /// period and then drops the socket regardless. That keeps `close()` bounded on a connection that has stopped
    /// responding, where every byte the goodbye waits for is about to be discarded anyway. Two consequences worth
    /// knowing:
    ///
    /// - `close()` works even while another task is still blocked inside libssh2 on this session. It shuts the socket
    /// down, which unblocks that call with an error rather than waiting for it. Any operation that task starts
    /// afterwards is a ``MisuseError/clientUsedAfterClosing``: cancel the task before closing to stop it cleanly.
    /// - Once the socket is gone, the server tears down its side of the channel, including file handles opened on it.
    /// Closing handles individually first is tidier, but it is not what makes the cleanup correct.
    ///
    /// Failures of the graceful phase are logged rather than thrown; a successful return means every libssh2 and socket
    /// resource was released. That includes file handles whose ``SFTPFileProtocol/close()`` timed out against an
    /// unresponsive peer: once the socket is down, their close is retried — which now fails fast, letting libssh2 free
    /// them — and the SFTP session is shut down so the requests queued on those handles are released too.
    ///
    /// - Throws: libssh2/socket errors encountered while releasing resources.
    func close() async throws

    /// Whether the client has been closed.
    var closed: Bool { get }

    // MARK: Forking

    /// Creates an independent client with the same connection configuration.
    ///
    /// The fork has its own SSH session, socket, SFTP subsystem, identity, and keepalive state. It inherits the
    /// receiver's endpoint, operation and login timeouts, host-key acceptance policy, authentication, compression
    /// preferences in both directions, teardown grace period, read-ahead, write-ahead, and deinit error handler. It is
    /// logged in when it returns. A swarm's fork is a new swarm of as many connections.
    ///
    /// - Returns: A new, independent, logged-in client.
    /// - Throws: ``MisuseError/clientUsedAfterClosing`` when the receiver is closed, or the errors of the initializer.
    func fork() async throws -> Self

    // MARK: Session

    /// The SSH server banner received during handshake.
    ///
    /// - Throws: libssh2 errors.
    var banner: String { get async throws }

    /// Approximate round-trip latency for a lightweight SFTP operation.
    ///
    /// The concrete implementation measures the elapsed time needed to resolve ``currentWorkingDirectory``.
    ///
    /// - Throws: libssh2/SFTP errors.
    var latency: TimeInterval { get async throws }
    
    /// The session's timeout for blocking calls, in seconds; `.infinity` when there is none.
    ///
    /// Set a positive value, or `.infinity` to disable the timeout. Zero, negative, and NaN values stop the process.
    /// Reading or setting it after ``close()`` is a misuse: a debug build stops with an assertion failure, and a
    /// release build reads zero or ignores the new value.
    var timeout: TimeInterval { get set }

    /// Seconds the polite SSH/SFTP goodbye may take before ``close()`` drops the connection outright. Defaults to one
    /// second.
    ///
    /// A graceful shutdown needs the peer to answer, and a peer that stopped answering reads and writes will not answer
    /// that either. This caps how long ``close()`` and ``SFTPFileProtocol/close()`` wait for it, so teardown stays
    /// bounded on a wedged connection instead of spending one `operationsTimeOut` per step. Cutting the goodbye short
    /// costs nothing: dropping the socket is what releases the connection, and the server tears down its side of the
    /// channel when it does.
    ///
    /// Raise it for links slow enough that a legitimate goodbye needs longer, or set it to `.infinity` to switch the
    /// cap off entirely and let the goodbye run under `operationsTimeOut` alone, as it did before the cap existed.
    /// Zero, negative, and NaN values stop the process. A client created by ``fork()`` inherits the current value.
    ///
    /// > Warning: With `.infinity`, ``close()`` no longer drops the socket to get past a call that is still blocked
    /// inside libssh2; it waits for it. Combined with an `operationsTimeOut` of `nil` that means `close()` can block
    /// for as long as the peer stays silent.
    var teardownGracePeriod: TimeInterval { get set }

    /// Bytes a file read keeps requested ahead of its position. Defaults to 2 MiB, what OpenSSH's `sftp` keeps in
    /// flight (64 requests of 32 KiB).
    ///
    /// One connection fetches at most this much per round trip: 2 MiB caps a download near 70 MB/s at 30 ms of latency
    /// and 21 MB/s at 100 ms. A read keeps up to four times its own size ahead, so ask
    /// ``SFTPFileProtocol/read(upTo:)`` for at least a quarter of this value to use all of it.
    ///
    /// Requests sent ahead cannot be taken back. After a seek, a cancelled read, or a close, the next exchange on the
    /// connection waits for up to this many bytes to arrive and be dropped. On links slower than about this value per
    /// second, closing a handle right after cancelling its read can outlast ``teardownGracePeriod``: lower this or
    /// raise that. Reads that know where they stop say so with ``SFTPFileProtocol/read(upTo:readAheadLimit:)``, as the
    /// transfer conveniences do.
    ///
    /// Values are clamped to 128 KiB...8 MiB, the most libssh2 keeps in flight for one handle. A client created by
    /// ``fork()`` inherits the current value.
    var readAhead: Int { get set }

    /// Bytes a file write keeps on their way to the server ahead of its acknowledgements. Defaults to 2 MiB, what
    /// OpenSSH's `sftp` keeps in flight (64 requests of 32 KiB).
    ///
    /// One connection uploads at most this much per round trip: 2 MiB caps an upload near 70 MB/s at 30 ms of latency
    /// and 21 MB/s at 100 ms. The SSH channel window the server grants caps it as well, whatever this value: OpenSSH
    /// grants 2 MiB. ``SFTPFileProtocol/write(_:)`` still returns only once every byte is acknowledged, so the pipeline
    /// empties at the end of each call: write several times this value per call to keep the connection busy, as the
    /// upload conveniences do by default.
    ///
    /// Requests already sent cannot be taken back. A cancelled write leaves up to this many bytes on their way to the
    /// remote file, so its size, rather than the handle's position, is the resume point.
    ///
    /// Values are clamped to 32 KiB...8 MiB. The lower bound is what a write kept in flight before this setting
    /// existed. A client created by ``fork()`` inherits the current value.
    var writeAhead: Int { get set }

    /// Negotiated compression in each direction, or `(.none, .none)` before handshake or after closing the client.
    ///
    /// `clientToServer` describes data sent to the server; `serverToClient` describes data received from it. Both
    /// `zlib` and `zlib@openssh.com` are reported as `.zlib`. Each direction is negotiated independently and can be
    /// `.none` even when compression was requested, if the server chose the uncompressed fallback.
    var compression: (clientToServer: CompressionAlgorithm, serverToClient: CompressionAlgorithm) { get }

    /// Negotiated cipher in each direction, or `nil` before the handshake, after closing the client, or for a legacy
    /// cipher that ``CipherAlgorithm`` has no case for.
    ///
    /// `clientToServer` describes data sent to the server; `serverToClient` describes data received from it. Set
    /// `cipherPreference` when connecting to ask for another cipher than libssh2's first choice.
    var cipher: (clientToServer: CipherAlgorithm?, serverToClient: CipherAlgorithm?) { get }

    /// Enables, reconfigures, or disables periodic SSH keepalive messages.
    ///
    /// Pass an interval in seconds to start or reconfigure keepalives, or `nil` to stop them. The first keepalive is
    /// sent before this method returns. A later send failure stops the keepalive loop and invokes `onFailure` once.
    /// Positive finite intervals are rounded up to whole seconds; libssh2 uses an effective minimum of two seconds.
    /// Closing, disabling, or reconfiguring keepalive does not invoke the callback.
    ///
    /// - Parameters:
    ///   - interval: Interval in seconds between keepalive attempts, or `nil` to disable keepalives. A value that is
    /// not positive and finite stops the process.
    ///   - requestsReply: Whether each keepalive should request a reply from the server.
    ///   - onFailure: Optional asynchronous callback for a failure after the method has returned.
    /// - Throws: The initial ``LibSSH2Error``.
    func setKeepAlive(
        every interval: TimeInterval?,
        requestsReply: Bool,
        onFailure: (@Sendable (LibSSH2Error) async -> Void)?
    ) async throws

    // MARK: Inspection

    /// The remote current working directory resolved to a canonical path.
    ///
    /// The concrete implementation uses the SFTP `realpath` operation for `"."`.
    ///
    /// - Throws: libssh2/SFTP errors.
    var currentWorkingDirectory: String { get async throws }

    /// Lists the entries of a remote directory, in the order the server returns them.
    ///
    /// Returned entries exclude `"."` and `".."`. When `recursive` is `true`, subdirectories are traversed depth-first:
    /// the entries of a subdirectory follow the subdirectory's own entry. The input path is sanitized before use.
    ///
    /// Every entry the server returns is kept, including entries whose names differ only in Unicode normalization, such
    /// as `café` spelled with a precomposed `é` and with `e` followed by a combining accent. Servers that compare names
    /// byte by byte hold those as different files, while `String` compares them as equal.
    ///
    /// - Parameters:
    ///   - path: Remote directory path to open.
    ///   - recursive: Whether to include descendants of subdirectories.
    /// - Returns: Metadata for entries under `path`. The directory itself is not included.
    /// - Throws: libssh2/SFTP errors.
    func listDirectory(path: String, recursive: Bool) async throws -> [FileMetadata]

    /// Returns metadata for a regular file, or `nil` if the path is missing or is not a regular file.
    ///
    /// - Parameters:
    ///   - path: Remote file path to inspect. The path is sanitized before use.
    ///   - followLink: When `true`, follow symbolic links; when `false`, inspect the link itself.
    /// - Throws: libssh2/SFTP errors other than a missing path.
    func statFile(path: String, followLink: Bool) async throws -> FileMetadata?

    /// Returns metadata for a directory, or `nil` if the path is missing or is not a directory.
    ///
    /// - Parameters:
    ///   - path: Remote directory path to inspect. The path is sanitized before use.
    ///   - followLink: When `true`, follow symbolic links; when `false`, inspect the link itself.
    /// - Throws: libssh2/SFTP errors other than a missing path.
    func statDirectory(path: String, followLink: Bool) async throws -> FileMetadata?

    /// Returns metadata for any remote filesystem object, or `nil` if the path is missing.
    ///
    /// - Parameters:
    ///   - path: Remote path to inspect. The path is sanitized before use.
    ///   - followLink: When `true`, follow symbolic links; when `false`, inspect the link itself.
    /// - Throws: libssh2/SFTP errors other than a missing path.
    func stat(path: String, followLink: Bool) async throws -> FileMetadata?

    /// Returns `statvfs`-style filesystem information for the filesystem containing `path`.
    ///
    /// This is backed by the SFTP `statvfs@openssh.com` extension; servers that do not support it may throw an
    /// unsupported-operation SFTP error.
    ///
    /// - Parameter path: Remote path on the filesystem to inspect. The path is sanitized before use.
    /// - Throws: libssh2/SFTP errors.
    func filesystemStat(path: String) async throws -> FilesystemStat

    // MARK: File and directory operations

    /// Creates a remote directory.
    ///
    /// The concrete implementation treats empty input as `"."` through path sanitization and no-ops for `"."` and
    /// `"/"`. Existing targets are checked without following symbolic links: directories are treated as success,
    /// while regular files throw ``FileTransferErrors``. When `makePath` is `true`, parent directories are created
    /// recursively before the final `mkdir`.
    ///
    /// - Parameters:
    ///   - path: Remote directory path to create. The path is sanitized before use.
    ///   - makePath: Whether to create missing parent directories.
    ///   - mode: POSIX mode to request for created directories.
    /// - Throws: ``FileTransferErrors`` or libssh2/SFTP errors.
    func createDirectory(path: String, makePath: Bool, mode: POSIXPermissions) async throws

    /// Sets attributes on an existing remote filesystem object.
    ///
    /// The concrete implementation applies path-based `setstat` to the path.
    ///
    /// - Parameters:
    ///   - path: Remote path to modify. The path is sanitized before use.
    ///   - attributes: Attributes to write. Only fields selected by `attributes.flags` are sent.
    /// - Throws: libssh2/SFTP errors.
    func setAttributes(path: String, attributes: FileAttributes) async throws

    /// Updates selected attributes on an existing remote filesystem object, applying only the non-nil parameters.
    ///
    /// Calling with all parameters after `path` set to `nil` is a no-op.
    ///
    /// - Parameters:
    ///   - path: Remote path to modify. The path is sanitized before use.
    ///   - size: New file size in bytes.
    ///   - owner: New owning user and group IDs.
    ///   - date: New last-modification and last-access timestamps.
    ///   - permissions: New POSIX permission bits.
    /// - Throws: libssh2/SFTP errors.
    func setAttributes(
        path: String,
        size: FileSize?,
        owner: (uid: Int, gid: Int)?,
        date: (modification: Date, access: Date)?,
        permissions: POSIXPermissions?
    ) async throws

    /// Renames or moves a remote filesystem object using the OpenSSH POSIX rename extension.
    ///
    /// - Parameters:
    ///   - from: Existing remote path. The path is sanitized before use.
    ///   - to: Destination remote path. The path is sanitized before use.
    /// - Throws: libssh2/SFTP errors, including unsupported-operation when the server lacks the POSIX rename extension.
    func rename(from: String, to: String) async throws

    /// Renames or moves a remote filesystem object using the standard SFTP rename operation.
    ///
    /// - Parameters:
    ///   - from: Existing remote path. The path is sanitized before use.
    ///   - to: Destination remote path. The path is sanitized before use.
    ///   - options: Rename behavior flags such as overwrite, atomic, or native.
    /// - Throws: libssh2/SFTP errors.
    func renameNonPosix(from: String, to: String, options: RenameOptions) async throws

    /// Deletes a remote regular file or symlink.
    ///
    /// Use ``deleteDirectory(path:)`` for empty directories or ``delete(path:)`` for recursive directory deletion.
    ///
    /// - Parameter path: Remote file path. The path is sanitized before use.
    /// - Throws: libssh2/SFTP errors.
    func deleteFile(path: String) async throws

    /// Deletes an empty remote directory.
    ///
    /// - Parameter path: Remote directory path. The path is sanitized before use.
    /// - Throws: libssh2/SFTP errors.
    func deleteDirectory(path: String) async throws

    /// Deletes a remote file, symlink, or directory tree.
    ///
    /// Missing paths are treated as a no-op. Directories are listed and deleted recursively before removing the
    /// directory itself. Symlinks are inspected without following and deleted as links.
    ///
    /// - Parameter path: Remote path to delete. The path is sanitized before use.
    /// - Throws: libssh2/SFTP errors.
    func delete(path: String) async throws

    // MARK: Symlinks

    /// Reads the immediate target of a remote symbolic link.
    ///
    /// - Parameter path: Remote symlink path. The path is sanitized before use.
    /// - Returns: The target path stored in the symlink.
    /// - Throws: libssh2/SFTP errors.
    func followLink(path: String) async throws -> String

    /// Creates a remote symbolic link.
    ///
    /// The concrete implementation sanitizes both `path` and `destination` before creating the link.
    ///
    /// - Parameters:
    ///   - path: Remote symlink path to create.
    ///   - destination: Symlink target path.
    /// - Throws: libssh2/SFTP errors.
    func createSymLink(path: String, destination: String) async throws

    // MARK: Transfers

    /// Uploads a local file to a remote file.
    ///
    /// Parent directories of `remotePath` are created as needed and are **not** removed again if the upload fails. When
    /// `resume` is `false`, the remote file must not exist yet. When `resume` is `true` and it exists, the upload
    /// continues an interrupted one; when it does not exist, `resume` changes nothing.
    ///
    /// ``SFTPClient`` writes the remote file directly, over its one connection: a resumed upload appends what the
    /// remote file is missing, starting at its current size. ``SFTPSwarm`` does the same over one connection for a file
    /// of its ``SFTPSwarmProtocol/smallFileThreshold`` or less; a larger file goes in stripes over every connection,
    /// into a temporary file renamed onto `remotePath` once complete, and can be resumed from that temporary file.
    /// ``SFTPSwarmProtocol`` describes it.
    ///
    /// - Important: Uploads to one `remotePath` must not overlap; keeping them apart is the caller's job. Only a second
    /// striped upload through the same swarm is refused, with ``FileTransferErrors/transferAlreadyInProgress(path:)``.
    /// Uploads through other clients, swarms, processes, or machines write over each other and can leave the remote
    /// file corrupt. Striped ones share one temporary file, and the check before publishing tells them apart only by
    /// the source's name, size, and modification time: one of two uploads of the same source can publish the other's
    /// incomplete file, with zeros where stripes are missing and the other's writes still in flight landing in it, past
    /// its end too.
    ///
    /// Cancelling the calling task stops the transfer promptly and throws `CancellationError`. File handles are closed
    /// on the way out, capped at a short grace period on a server that has stopped answering.
    ///
    /// - Parameters:
    ///   - localURL: Local file URL to upload. Any other URL stops the process.
    ///   - remotePath: Remote file path to create.
    ///   - resume: Whether to continue an interrupted upload to `remotePath`.
    ///   - bufferSize: Maximum local read size per transfer step. Each step's write returns only once the server has
    /// acknowledged all of it, so steps several times ``writeAhead`` keep the connection busy. Must be greater than
    /// zero.
    ///   - permissions: POSIX permissions to request when creating the remote file.
    ///   - continuation: Progress callback. Return `true` to continue, or `false` to stop, which throws
    /// ``FileTransferErrors/transferCancelled``.
    /// - Throws: `CancellationError` when the task is cancelled; ``FileTransferErrors`` for a missing local file, an
    /// existing remote file when `resume` is `false`, a remote directory, a stop requested by `continuation`, or a
    /// short write; otherwise SFTP and local-file errors.
    func upload(
        from localURL: URL,
        to remotePath: String,
        resume: Bool,
        bufferSize: Int,
        permissions: POSIXPermissions,
        continuation: @escaping TransferProgress
    ) async throws

    /// Downloads a remote file to a local file.
    ///
    /// When `resume` is `false`, the local file must not exist yet. When `resume` is `true` and it exists, the download
    /// continues an interrupted one; when it does not exist, `resume` changes nothing.
    ///
    /// ``SFTPClient`` writes the local file directly, over its one connection: a resumed download appends what the
    /// local file is missing, starting at its current size. ``SFTPSwarm`` does the same over one connection for a file
    /// of its ``SFTPSwarmProtocol/smallFileThreshold`` or less; a larger file goes in stripes over every connection,
    /// into a temporary file moved onto `localURL` once complete, and can be resumed from that temporary file.
    ///
    /// - Important: Downloads to one `localURL` must not overlap; keeping them apart is the caller's job. Only a second
    /// striped download in the same process is refused, with ``FileTransferErrors/transferAlreadyInProgress(path:)``.
    /// Downloads in place, and downloads from other processes, write over each other and can leave the local file
    /// corrupt.
    ///
    /// Cancelling the calling task stops the transfer promptly and throws `CancellationError`. The remote file is
    /// closed on the way out, capped at a short grace period on a server that has stopped answering.
    ///
    /// - Parameters:
    ///   - remotePath: Existing remote regular file to download.
    ///   - localURL: Local file URL to create. Any other URL stops the process.
    ///   - resume: Whether to continue an interrupted download to `localURL`.
    ///   - bufferSize: Maximum remote read size per transfer step. Must be greater than zero.
    ///   - continuation: Progress callback. Return `true` to continue, or `false` to stop, which throws
    /// ``FileTransferErrors/transferCancelled``.
    /// - Throws: `CancellationError` when the task is cancelled; ``FileTransferErrors`` for a missing or non-regular
    /// source, an existing local file when `resume` is `false`, a local directory, or a stop requested by
    /// `continuation`; otherwise SFTP and local-file errors.
    func download(
        from remotePath: String,
        to localURL: URL,
        resume: Bool,
        bufferSize: Int,
        continuation: @escaping TransferProgress
    ) async throws

    // MARK: Files

    /// Opens a remote file and returns a handle object.
    ///
    /// Close the returned handle with ``SFTPFileProtocol/close()`` when the outcome matters, such as before renaming a
    /// file just written; a handle released without it closes itself in the background. The concrete implementation
    /// validates the remote path before opening: directory paths are rejected, and non-create opens require an existing
    /// regular file. Existing regular files may still be opened with `.create`; use `.exclusive` or higher-level
    /// helpers such as ``SFTPClientProtocol/upload(from:to:resume:bufferSize:permissions:continuation:)`` when
    /// replacement should be rejected. `permissions` is passed to libssh2 when creating files; otherwise it is ignored
    /// by the server.
    ///
    /// - Parameters:
    ///   - flags: SFTP open flags such as read, write, create, truncate, append, or exclusive.
    ///   - path: Remote file path. The path is sanitized before use.
    ///   - permissions: POSIX mode to request when creating a file.
    /// - Returns: An open SFTP file handle.
    /// - Throws: ``FileTransferErrors`` or libssh2/SFTP errors.
    func openFile(
        _ flags: OpenFlags,
        path: String,
        permissions: POSIXPermissions
    ) async throws -> any SFTPFileProtocol
}

public extension SFTPClientProtocol {
    /// Disables periodic SSH keepalive messages.
    func disableKeepAlive() async throws {
        try await setKeepAlive(every: nil, requestsReply: false, onFailure: nil)
    }

    /// Enables or disables periodic SSH keepalive messages without a failure callback.
    func setKeepAlive(every interval: TimeInterval?) async throws {
        try await setKeepAlive(every: interval, requestsReply: false, onFailure: nil)
    }

    /// Enables or disables periodic SSH keepalive messages without a failure callback.
    func setKeepAlive(every interval: TimeInterval?, requestsReply: Bool) async throws {
        try await setKeepAlive(every: interval, requestsReply: requestsReply, onFailure: nil)
    }

    /// Enables or disables periodic SSH keepalive messages with a failure callback.
    func setKeepAlive(
        every interval: TimeInterval?,
        onFailure: @escaping @Sendable (LibSSH2Error) async -> Void
    ) async throws {
        try await setKeepAlive(every: interval, requestsReply: false, onFailure: onFailure)
    }
}
