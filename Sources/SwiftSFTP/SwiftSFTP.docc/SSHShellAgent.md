# ``SwiftSFTP/SSHShellAgent``

A persistent shell on a client's SSH session, for work that stays on the server.

## Overview

Get an agent from ``SFTPClient/shellAgent(shellType:)``. It copies, moves, concatenates, archives, extracts, hashes,
and inspects files with the server's own tools, so their bytes never cross the network:

```swift
let agent = try await client.shellAgent()
try await agent.copy(from: "/srv/media/intro.mov", to: "/srv/backup/intro.mov")
let sha256 = try await agent.calculateHash(file: "/srv/backup/intro.mov", algorithm: .sha256)
```

## Topics

### Essentials

- <doc:ShellAgent>
