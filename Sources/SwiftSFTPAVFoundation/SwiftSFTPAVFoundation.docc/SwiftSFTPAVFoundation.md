# ``SwiftSFTPAVFoundation``

Play audio and video straight from an SFTP server with AVFoundation.

@Metadata {
    @PageColor(orange)
}

## Overview

`SwiftSFTPAVFoundation` adds two methods to every `SFTPClientProtocol`, so to an `SFTPClient` and to an `SFTPSwarm`:
one that returns an `AVPlayerItem` and one that returns the underlying `AVURLAsset`. Both read the file in place on
the server, so playback starts as soon as AVFoundation has the bytes it needs, seeking fetches only the ranges around
the new position, and no local copy is ever made. The connections of a swarm fetch different parts of the file at the
same time.

```swift
import AVFoundation
import SwiftSFTP
import SwiftSFTPAVFoundation

let swarm = try await SFTPSwarm(client, numberOfForksToCreate: 3)
let player = AVPlayer(playerItem: await swarm.makePlayerItem(path: "/Videos/holiday.mp4"))
player.play()
```

The module is available on macOS, iOS, tvOS, visionOS, and Mac Catalyst. It is empty on watchOS, Linux, and Android,
which have no AVFoundation.

This module builds on [SwiftSFTP](https://ruinelson.github.io/SwiftSFTP/documentation/swiftsftp).

## Topics

### Essentials

- <doc:PlayingMedia>

### Creating players and assets

- ``SwiftSFTP/SFTPClientProtocol/makePlayerItem(path:contentType:readAhead:bufferSize:)``
- ``SwiftSFTP/SFTPClientProtocol/makeAsset(path:contentType:readAhead:bufferSize:options:)``
