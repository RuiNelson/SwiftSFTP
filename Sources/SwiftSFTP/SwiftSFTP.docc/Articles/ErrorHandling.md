# Error Handling

Learn what each error means, which values stop the process, and how to react to failures.

## Overview

Every error SwiftSFTP throws is a Swift `Error` with a readable description. The sections below list the error types,
what each of their cases means, and the values that are a programming error rather than a runtime failure.

## Errors, misuse, and impossible values

SwiftSFTP tells three kinds of failure apart:

- **Runtime errors** are thrown. A correct program has to expect them: a dropped connection, a rejected password, a
  missing remote file, an empty path typed by a user.
- **Misuse** of the library is a bug in the calling code. A debug build stops with an assertion failure where it
  happens, so that you find it. A release build throws a `MisuseError` instead, so that neither a made-up value nor a
  step that never ran reaches the caller as a success.
- **Impossible values**, which no correct program passes, stop the process with a precondition failure in every build;
  see [Preconditions](doc:ErrorHandling#Preconditions).

| Misuse | Debug build | Release build |
|--------|-------------|---------------|
| Using a client, or a file handle or shell agent opened from it, after the client's `close()`, including an operation that was waiting for the connection when another task closed it | Assertion failure | Throws `MisuseError.clientUsedAfterClosing` |
| Using a file handle after its `close()` | Assertion failure | Throws `MisuseError.fileUsedAfterClosing` |
| Using a shell agent after its `close()` | Assertion failure | Throws `MisuseError.shellAgentUsedAfterClosing` |
| Using a swarm after its `close()` | Assertion failure | Throws `MisuseError.clientUsedAfterClosing` |

An operation already running when another task closes the client fails with the socket error that the close caused,
which is a runtime error. A shell agent whose command failed part way closes itself, and its later operations throw
`ShellAgentError.channelClosedAfterFailure`, a runtime error too. SwiftSFTP depends on no logging library and logs
nothing itself.

## Preconditions

These values stop the process in every build:

| Where | Value |
|-------|-------|
| `loginTimeOut`, `operationsTimeOut`, `timeout`, `teardownGracePeriod`, the `timeOut:` of `getServerHostKey` and `getServerPublicKey` | Zero, negative, or NaN; `.infinity` means no timeout |
| `setKeepAlive(every:)` | Zero, negative, NaN, infinite, or too large for libssh2; `nil` disables keepalives |
| `UserAuthentication` | An empty `.privateKeys([])` |
| `HostKeyAcceptance` | An empty `.publicKeys([])` |
| File handles | A `read(upTo:)` or `pread(upTo:at:)` of less than one byte |
| Transfers | A `bufferSize` or `chunkSize` below one; a local URL that is not a `file://` URL; a negative or non-finite `age` for `cleanupResumableUploads` or `cleanupResumableDownloads` |
| `compareFiles` | A `maximumBlockSize` of zero; a `minimumCoverage` outside `0 < minimumCoverage <= 1` |
| `SFTPSwarm` | A negative `numberOfForksToCreate`; an empty client list, a client listed twice, or a swarm inside a swarm; a count below one for `increaseClients` or `decreaseClients`, or one that would leave no connection; a `stripeSize` below one |
| `SwarmOptions`, auto-tune | A negative `tries`, or a negative or non-finite `delay`; a `clientCountLimit` below one, or a negative `maximumBackAndForths` |
| Shell agent | An empty input list (`tar`, `zip`, `sevenZip`, `concat`); a `compressionLevel` outside `0...9` |
| `ReferenceCache` and `InMemoryCacheStorage` | Negative sizes and intervals, and the other out-of-range values their documentation names |

## Configuration errors (`SFTPClientInvalidConfig`)

Thrown by `SFTPClient.preflightConfigurationCheck`, and by the initializer before it connects:

| Case | Cause |
|------|-------|
| `.invalidHostname` | The host name is empty or malformed |
| `.invalidPort` | The port is outside 1–65535 |
| `.invalidUsername` | The user name is empty |
| `.invalidPassword` | The password is empty |
| `.invalidPrivateKey(Error)` | A private key of a type that SSH cannot authenticate with |
| `.invalidHostKeyFormat(Error)` | A malformed `known_hosts` file or line, or a pinned key of an algorithm OpenSSH does not define |
| `.couldNotCreateSession(Error)` | libssh2 could not create a session |

## Authentication errors (`UserAuthenticationError`)

Thrown by the initializer after the handshake and the host key check, when the server does not accept the credentials:

| Case | Cause |
|------|-------|
| `.rejected(Error)` | The server rejected the credentials; with several private keys, the error is the last key's |
| `.noKeyMatchesServerAlgorithms(serverAlgorithms:)` | No private key can produce a signature algorithm that the server lists in `server-sig-algs`, so none was tried |

## Host key verification errors (`HostKeyVerificationError`)

Thrown by the initializer after the handshake, unless `hostKeyAcceptance` is `.acceptAny`:

| Case | Cause |
|------|-------|
| `.keyMismatch` | Keys are listed for the server, but it presented another one: possibly a man-in-the-middle attack |
| `.unknownHostKey` | No key is listed for the server |

## Transfer errors (`FileTransferErrors`)

| Case | Cause |
|------|-------|
| `.transferCancelled` | The progress callback returned `false` |
| `.localFileNotFound` | The local source file does not exist |
| `.localFileAlreadyExists(path:)` | The local destination exists already |
| `.shortWrite(expected:actual:)` | The server accepted fewer bytes than were sent |
| `.shortRead(expected:actual:)` | The source ended before the range to transfer was read, for example a remote file that shrank during a download |
| `.remoteFileNotFound(path:)` | The remote source does not exist, or is not a regular file |
| `.remoteDirectoryNotFound(path:)` | The remote directory does not exist, or is not a directory |
| `.remoteFileAlreadyExists(path:)` | The remote destination exists already |
| `.remotePathIsADirectory(path:)` | A file was expected, and the path is a directory |
| `.remotePathIsAFile(path:)` | A directory was expected, and the path is a file |
| `.resumableTrailerVersionUnsupported(version:path:)` | A swarm's striped transfer with `resume: true` found a temporary file whose trailer is of a version this release does not read, most likely written by another release of SwiftSFTP. The file at `path` is kept; pass `resume: false` or delete it to start over |
| `.resumableTruncateUnsupported(path:)` | A swarm's striped transfer moved every byte, but the server (or, for a download, the local file system) would not cut the trailer off, so the file was not renamed into place. Once the server is fixed, a call with `resume: true` finishes it without sending the payload again |
| `.resumableDestinationNameTooLong(byteCount:maximum:)` | The destination's file name is longer than the 4096 bytes a trailer can record; refused before anything is created |
| `.transferAlreadyInProgress(path:)` | Another striped transfer in this process is writing the same temporary file, or a striped upload found, as it finished, that another swarm or process had replaced its temporary file; see [Transfers to the same destination](doc:Swarms#Transfers-to-the-same-destination) |

## Swarm errors (`SwarmError`)

Thrown by `SFTPSwarm` operations, besides the errors of the connection an operation ran on:

| Case | Cause |
|------|-------|
| `.closed` | The swarm was closed while the operation waited for a connection |
| `.noConnections(lastError:)` | Every connection broke and none could be replaced; `lastError` is the most recent failure, of a connection or of an attempt to replace one |

## Shell agent errors (`ShellAgentError`)

Thrown by `shellAgent(shellType:)` and by `SSHShellAgent` operations:

| Case | Cause |
|------|-------|
| `.couldNotHeuristicallyDetectShellType` | The server's shell could not be identified as a supported one |
| `.hostDoesNotSupportOperation` | The server's shell family cannot do this, for example a hash algorithm it lacks |
| `.commandFailed(exitCode:stdout:stderr:)` | The remote command exited with a non-zero status |
| `.unexpectedOutput(String)` | The command's output could not be parsed, for example a hash line |
| `.invalidArgument(String)` | An empty path (to `stat`, or an archive or destination path), an empty download URL, or an unknown 7-Zip program name |
| `.channelClosedAfterFailure` | An earlier command failed part way and the agent closed itself; open a new agent |

## libssh2 errors (`LibSSH2Error`)

Errors from the SSH and SFTP layer. The ones you are most likely to meet:

| Case | Cause |
|------|-------|
| `.couldNotResolveHostname(hostname:message:)` | DNS does not know the host name |
| `.badSocket(_:)` | The server could not be reached, for example because it refused the connection |
| `.timeout(_:)` | An operation took longer than its timeout |
| `.keyExchangeFailure(_:)` | The SSH handshake failed, for example because client and server share no algorithm |
| `.socketDisconnect(_:)`, `.socketSend(_:)`, `.socketReceive(_:)` | The connection dropped |
| `.sftp(status:)` | The server refused an SFTP request, with a `LibSSH2SFTPStatus` such as `.noSuchFile`, `.permissionDenied`, `.fileAlreadyExists`, `.noSpaceOnFilesystem`, or `.operationUnsupported` (for an extension such as `fsync` or `statvfs`) |

Every case has a readable `description`.

## Handling errors in practice

When connecting, tell the user what to fix:

```swift
do {
    let client = try await SFTPClient(location, hostKeyAcceptance: .publicKey(hostKey), authentication: credentials)
    // …
}
catch is SFTPClientInvalidConfig {
    // The settings are wrong: point at the field to correct.
}
catch HostKeyVerificationError.keyMismatch {
    // The server's identity changed: warn the user, and do not connect.
}
catch UserAuthenticationError.rejected {
    // Wrong password or key: ask for the credentials again.
}
catch LibSSH2Error.couldNotResolveHostname, LibSSH2Error.badSocket, LibSSH2Error.timeout {
    // The server could not be reached: check the address, or try again later.
}
```

When transferring, tell apart what the user can act on:

```swift
do {
    try await client.upload(from: report, to: "/home/alice/reports/q3.pdf") { _, _, _, _ in true }
}
catch FileTransferErrors.remoteFileAlreadyExists {
    // Ask whether to replace it; if so, delete it and upload again.
}
catch LibSSH2Error.sftp(status: .permissionDenied) {
    // The account may not write there.
}
catch LibSSH2Error.sftp(status: .noSpaceOnFilesystem), LibSSH2Error.sftp(status: .quotaExceeded) {
    // The server's disk, or the account's quota, is full.
}
catch is CancellationError {
    // The user cancelled: nothing to report.
}
```
