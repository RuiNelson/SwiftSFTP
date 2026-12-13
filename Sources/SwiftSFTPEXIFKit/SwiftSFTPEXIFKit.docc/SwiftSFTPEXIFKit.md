# ``SwiftSFTPEXIFKit``

Read, edit, and remove the metadata of images on an SFTP server with EXIFKit.

@Metadata {
    @PageColor(orange)
}

## Overview

`SwiftSFTPEXIFKit` connects SwiftSFTP to [EXIFKit](https://github.com/RuiNelson/EXIFKit). EXIFKit follows the offsets
inside an image and asks only for the byte ranges that hold metadata, so reading the EXIF and the thumbnail of a large
photo or RAW file takes one to four small reads instead of a download.

```swift
import SwiftSFTP
import SwiftSFTPEXIFKit // Re-exports EXIFKit.

var metadata = try await client.imageMetadata(path: "/Photos/IMG_0001.HEIC")
print(metadata.make, metadata.dateTimeOriginal)
let thumbnail = try await metadata.readThumbnail()

metadata.ifd0.set(tagID: Tag.artist, value: .ascii("Photographer"))
try await client.writeImageMetadata(metadata, path: "/Photos/IMG_0001.HEIC")
```

The module has content only when the package's `EXIFKit` trait is enabled; see <doc:ReadingAndEditingImageMetadata>.
It builds on every platform SwiftSFTP supports, Linux and Android included.

This module builds on [SwiftSFTP](https://ruinelson.github.io/SwiftSFTP/documentation/swiftsftp).

## Topics

### Essentials

- <doc:ReadingAndEditingImageMetadata>

### Working with a path on the server

- ``SwiftSFTP/SFTPClientProtocol/imageMetadata(path:format:options:)``
- ``SwiftSFTP/SFTPClientProtocol/writeImageMetadata(_:path:to:format:options:synchronizesWithFsync:)``
- ``SwiftSFTP/SFTPClientProtocol/removeImageMetadata(path:to:format:options:synchronizesWithFsync:)``

### Working with an open file handle

- ``SwiftSFTP/SFTPFileProtocol/imageMetadata(format:options:)``
- ``SwiftSFTP/SFTPFileProtocol/writeImageMetadata(_:to:format:options:synchronizesWithFsync:)``
- ``SwiftSFTP/SFTPFileProtocol/removeImageMetadata(to:format:options:synchronizesWithFsync:)``
- ``EXIFKit/EXIFKit/read(file:format:options:)``
- ``EXIFKit/EXIFKit/write(_:from:to:format:options:synchronizesWithFsync:)``
- ``EXIFKit/EXIFKit/strip(from:to:format:options:synchronizesWithFsync:)``

### Errors

- ``SFTPFileHandleForEXIFKitError``
