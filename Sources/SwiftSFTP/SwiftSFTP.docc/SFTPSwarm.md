# ``SwiftSFTP/SFTPSwarm``

A set of SFTP connections to one server, kept open and used as one client.

## Overview

A swarm conforms to ``SFTPClientProtocol``, so code written against the protocol works with a client and a swarm
alike. Every operation goes to a connection that no other operation is using, transfers of large files are split into
stripes over all the connections, and broken connections are replaced:

```swift
let swarm = try await SFTPSwarm(client, numberOfForksToCreate: 3)    // four connections in all
try await swarm.upload(from: movie, to: "/home/alice/videos/holiday.mp4") { _, _, _, _ in true }
```

## Topics

### Essentials

- <doc:Swarms>
- <doc:UploadsAndDownloads>
