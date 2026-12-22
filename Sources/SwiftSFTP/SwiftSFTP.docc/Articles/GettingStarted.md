# Getting Started

Add SwiftSFTP to your project, connect to a server, and list a directory.

## Overview

SwiftSFTP is a Swift package with four products. `SwiftSFTP` is the core library, as a dynamic library, and
`SwiftSFTPStatic` is the same library linked statically. `SwiftSFTPAVFoundation` and `SwiftSFTPEXIFKit` are optional
integrations that you add only if you need them.

### Add the package

Add SwiftSFTP to your package dependencies:

```swift
dependencies: [
    .package(url: "https://github.com/RuiNelson/SwiftSFTP.git", from: "4.2.1"),
]
```

Then add the product you need to your target:

```swift
.target(
    name: "YourTarget",
    dependencies: [
        .product(name: "SwiftSFTP", package: "SwiftSFTP"),
    ]
)
```

Each integration product is a dynamic library that also supplies the `SwiftSFTP` module, so depend on it *instead of*
`SwiftSFTP`, never beside it: `.product(name: "SwiftSFTPAVFoundation", package: "SwiftSFTP")` for media playback, and
`.product(name: "SwiftSFTPEXIFKit", package: "SwiftSFTP")` for image metadata.

In Xcode, choose **File ▸ Add Package Dependencies…**, enter `https://github.com/RuiNelson/SwiftSFTP.git`, and add one
of the products to your target.

### Package traits

Two package traits are disabled by default:

- `EXIFKit` gives the `SwiftSFTPEXIFKit` module its content. Without it, packages never resolve or fetch EXIFKit, and
  the module is empty. Enabling a package trait in Xcode needs Xcode 26.4 or later.
- `LegacyAlgorithms` builds libssh2 with the methods it disables by default, to reach very old servers (for example
  OpenSSH 5.x): SHA-1 key exchange, `ssh-rsa` and `ssh-dss` host keys, SHA-1, MD5 and RIPEMD-160 MACs, MD5-encrypted
  PEM keys, and the 3DES, Blowfish, RC4 and CAST ciphers. These methods are weak: where the server does not need them,
  restrict what a session offers with ``SessionMethodPreference(session:methodType:preferences:)``. libssh2 has
  announced that it will remove them, and the trait will stop having an effect then.

```swift
.package(url: "https://github.com/RuiNelson/SwiftSFTP.git", from: "4.2.1", traits: ["EXIFKit"])
```

### Supported platforms

SwiftSFTP declares support for macOS 12, iOS 15, Mac Catalyst 15, tvOS 15, visionOS 1, watchOS 9, and Android API
28, and builds for Linux (glibc and musl) and Windows. The package uses Swift tools version 6.4 and the Swift 6
language mode.

SwiftPM compiles libssh2 and OpenSSL from source for each destination: there are no binary targets, build plugins, or
system libraries to install, with one exception. libssh2 links the platform's zlib, which glibc Linux builds need as a
development package (`sudo apt-get install zlib1g-dev` on Debian and Ubuntu). Windows builds compile a pinned copy of
zlib instead. The first build compiles OpenSSL, and later builds are incremental.

The OpenSSL that SwiftSFTP compiles uses private symbol names and a private header namespace, so it coexists with any
other OpenSSL or BoringSSL in the same app.

### Your first connection

Every operation that talks to the server is `async`, so call it from an asynchronous context with `try await`:

```swift
import Foundation
import SwiftSFTP

// 1. Connect and log in. The initializer does all of it: a client that exists is ready to use.
let client = try await SFTPClient(
    "sftp.example.com",               // a TCPLocation; the port defaults to 22
    hostKeyAcceptance: .acceptAny,    // for a first try only: see Authentication and Host Keys
    authentication: UserAuthentication(name: "alice", auth: .password("s3cr3t"))
)

// 2. Work with files.
let home = try await client.currentWorkingDirectory    // "/home/alice"
for entry in try await client.listDirectory(path: home) {
    print(entry.fileName, entry.attributes.fileSize)
}

// 3. Close the connection. Optional: a released client closes itself, without waiting for the server.
try await client.close()
```

``HostKeyAcceptance/acceptAny`` trusts whatever server answers, which is fine for a first try and nothing else: see
<doc:Authentication> to pin the server's key or read it from a `known_hosts` file.

For password logins, the whole configuration also fits in one URL:

```swift
let client = try await SFTPClient("sftp://alice:s3cr3t@sftp.example.com:2222")
```

### Paths

SFTP paths use forward slashes on every server. A relative path is relative to the working directory, which is
usually the user's home directory. **OpenSSH for Windows** writes a drive path as `/C:/Users/...`: convert Windows
notation with `sftpPathFromWindows`, as <doc:FileManagement> explains.

### Concurrency

The client, its file handles, and swarms are `Sendable`, and the library is built with strict concurrency checking.
One ``SFTPClient`` is one SSH session, and runs its operations one at a time. To run work in parallel, open more
connections with ``SFTPClient/fork()``, or let an ``SFTPSwarm`` keep several open and share work between them.
Cancelling a task stops the operation it is running within about 100 milliseconds, even when the server has stopped
answering.

## Where to go next

- Read <doc:Connections> for every option of the initializer, timeouts, and closing.
- Read <doc:UploadsAndDownloads> to move files with progress, cancellation, and resuming.
- Read <doc:ErrorHandling> to learn what can go wrong and how to react to it.
