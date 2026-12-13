# ``SwiftSFTP``

Transfer and manage files over SFTP, and run commands over SSH, from Swift.

@Metadata {
    @PageImage(purpose: card, source: "banner", alt: "SwiftSFTP: SFTP and SSH for Swift")
    @PageColor(orange)
}

## Overview

SwiftSFTP is a Swift client for SFTP, the file transfer protocol of SSH. It wraps
[libssh2](https://libssh2.org) and [OpenSSL](https://www.openssl.org), both compiled from pinned C sources by SwiftPM,
in an API that is `async`, strictly concurrency-checked, and built from plain Swift types.

```swift
import SwiftSFTP

let client = try await SFTPClient(
    "sftp.example.com",
    hostKeyAcceptance: .publicKey(serverKey),
    authentication: UserAuthentication(name: "alice", auth: .password("s3cr3t"))
)

for entry in try await client.listDirectory(path: "Documents") {
    print(entry.fileName, entry.attributes.fileSize)
}

try await client.upload(from: archive, to: "backups/photos-2026.zip") { _, _, _, _ in true }
```

Everything that talks to the server is `async` and cancellable. On top of single connections, SwiftSFTP offers
swarms of connections that share out work and stripe large transfers, resumable transfers, a block-level read cache,
a shell agent that runs copies, hashes, and archives on the server, and utilities to generate and validate SSH keys.
Underneath, the whole libssh2 API is available as a thin Swift layer for anything else SSH can do.

The library runs on macOS, iOS, tvOS, watchOS, visionOS, Mac Catalyst, Linux, Android, and Windows.

Two optional products build on the core library, and have documentation of their own:
[SwiftSFTPAVFoundation](https://ruinelson.github.io/SwiftSFTP/documentation/swiftsftpavfoundation) plays media
straight from a server with `AVPlayer`, and
[SwiftSFTPEXIFKit](https://ruinelson.github.io/SwiftSFTP/documentation/swiftsftpexifkit) reads and edits image
metadata without downloading the image.

## Topics

### Essentials

- <doc:GettingStarted>
- ``SFTPClient``
- ``SFTPClientProtocol``

### Guides

- <doc:Connections>
- <doc:Authentication>
- <doc:FileManagement>
- <doc:FileHandles>
- <doc:UploadsAndDownloads>
- <doc:Swarms>
- <doc:ShellAgent>
- <doc:BlockLevelCache>
- <doc:CryptographicUtilities>
- <doc:ErrorHandling>
- <doc:LowLevelAPI>
- <doc:MigratingTo4>

### Connecting

- ``TCPLocation``
- ``UserAuthentication``
- ``UserAuthenticationMode``
- ``HostKeyAcceptance``
- ``CompressionAlgorithm``
- ``CipherAlgorithm``
- ``recommendedCipherPreference``
- ``DeinitError``
- ``DeinitErrorHandler``
- ``debugPrintDeinitErrorHandler(_:)``

### Files and directories

- ``SFTPFileProtocol``
- ``SFTPFile``
- ``FileMetadata``
- ``FileAttributes``
- ``FilesystemStat``
- ``POSIXPermissions``
- ``OpenFlags``
- ``RenameOptions``
- ``FileSize``
- ``FileOffset``

### Transfers

- ``TransferProgress``
- ``FileCompareScan``

### Swarms of connections

- ``SFTPSwarm``
- ``SFTPSwarmProtocol``
- ``SwarmOptions``

### Running commands on the server

- ``SSHShellAgent``
- ``SSHShellAgentProtocol``
- ``ShellType``
- ``ShellFileStatus``
- ``ShellStatOptions``
- ``ShellAgentProgress``
- ``CalculateHashAlgorithm``
- ``TarCompression``
- ``ZipTool``

### Caching reads

- ``SFTPClientWithCache``
- ``SFTPBlockLevelReadCache``
- ``ReferenceCache``
- ``CacheStorage``
- ``InMemoryCacheStorage``
- ``CacheFileID``
- ``CacheRequestID``
- ``CachedFileStat``
- ``CacheBlockSource``

### Keys

- ``PrivateKey``
- ``PublicKey``
- ``AsymmetricKeyPair``
- ``AsymmetricCryptography``
- ``AsymmetricAlgorithm``
- ``CompositeAlgorithm``
- ``PrivateKeyFormat``
- ``PublicKeyFormat``
- ``SSHUserKeyAlgorithm``

### Errors

- ``SFTPClientInvalidConfig``
- ``UserAuthenticationError``
- ``HostKeyVerificationError``
- ``FileTransferErrors``
- ``SwarmError``
- ``ShellAgentError``
- ``SFTPURLError``
- ``MisuseError``
- ``AsymmetricCryptographyError``
- ``LibSSH2Error``
- ``LibSSH2SFTPStatus``

### The libssh2 layer

- ``LibSSH2Session``
- ``LibSSH2SFTP``
- ``LibSSH2SFTPHandle``
- ``LibSSH2Channel``
- ``LibSSH2KnownHosts``
- ``LibSSH2Agent``
