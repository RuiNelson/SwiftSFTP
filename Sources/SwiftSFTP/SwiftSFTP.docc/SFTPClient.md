# ``SwiftSFTP/SFTPClient``

One SSH session with the SFTP subsystem started on it, logged in when it exists.

## Overview

The initializer connects, verifies the server's host key, authenticates, and starts SFTP. When a step fails, it closes
what it opened and throws, so a client that exists is ready to use:

```swift
let client = try await SFTPClient(
    "sftp.example.com",
    hostKeyAcceptance: .publicKey(serverKey),
    authentication: UserAuthentication(name: "alice", auth: .password("s3cr3t"))
)

let entries = try await client.listDirectory(path: "Documents")
```

A client runs its operations one at a time, over one connection. To run work in parallel, open more connections with
``fork()``, or use an ``SFTPSwarm``. A client closes itself when it is released, but ``close()`` waits for the server
and throws when releasing something failed.

## Topics

### Essentials

- <doc:Connections>
- <doc:Authentication>
- <doc:GettingStarted>

### Guides

- <doc:FileManagement>
- <doc:FileHandles>
- <doc:UploadsAndDownloads>
- <doc:ShellAgent>
- <doc:BlockLevelCache>
