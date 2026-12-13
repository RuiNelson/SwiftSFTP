# Reading and Editing Image Metadata

Read, edit, and remove the metadata of images on an SFTP server, without downloading them.

## Overview

Enable SwiftSFTP's `EXIFKit` package trait and use `.product(name: "SwiftSFTPEXIFKit", package: "SwiftSFTP")` as your
target's dependency to read, edit, and remove image metadata with [EXIFKit](https://github.com/RuiNelson/EXIFKit):

```swift
.package(url: "https://github.com/RuiNelson/SwiftSFTP.git", from: "4.2.0", traits: ["EXIFKit"])
```

The trait is disabled by default: packages that don't enable it never resolve or fetch EXIFKit, and the
`SwiftSFTPEXIFKit` module is then empty. In Xcode, enable the trait on the package dependency (Xcode 26.4 or later). The product supplies the `SwiftSFTP` and `SwiftSFTPEXIFKit` modules in
one dynamic library, with EXIFKit linked in. `SwiftSFTPEXIFKit` re-exports EXIFKit, so import it instead of adding
EXIFKit's own product, which would link a second copy. The product builds on every platform SwiftSFTP supports,
including Linux and Android.

EXIFKit follows the offsets inside the image and asks only for the ranges that hold metadata, so a large photo is never
downloaded to read its EXIF. It reads in aligned blocks and merges adjacent ones into one request, so a typical JPEG,
HEIF, JPEG XL, or RAW file needs one to four reads.

## Reading by path

`imageMetadata(path:format:options:)` opens the remote file read-only, reads its metadata, and closes the file before
it returns, also when reading fails:

```swift
import SwiftSFTP
import SwiftSFTPEXIFKit

let metadata = try await client.imageMetadata(path: "/Photos/DSC_0042.NEF")
print(metadata.make, metadata.model, metadata.iso)
let thumbnail = try await metadata.readThumbnail()
```

EXIFKit normally reads the embedded thumbnail only on demand, from the file the metadata came from. Because this call
closes the file, it reads the thumbnail first, when the image has one, and keeps it in the returned metadata with
EXIFKit's `loadingThumbnail()`. That costs one more request, and `readThumbnail()` and edits then work without the
file.

## Reading from an open handle

To read a handle you opened yourself, call `imageMetadata(format:options:)` on it, or the equivalent
`EXIFKit.read(file:format:options:)`. Either way, the handle stays yours to close, and the metadata fetches the
thumbnail from it only if you ask:

```swift
let file = try await client.openFile([.read], path: "/Photos/IMG_0001.HEIC", permissions: [])
let metadata = try await file.imageMetadata(format: .heif)
let thumbnail = try await metadata.readThumbnail()
try await file.close()
```

## Editing and removing metadata

`writeImageMetadata(_:path:to:format:options:synchronizesWithFsync:)` replaces an image's metadata, and
`removeImageMetadata(path:to:format:options:synchronizesWithFsync:)` removes its EXIF. Both work in place, or into
another file when you pass `to:`:

```swift
var metadata = try await client.imageMetadata(path: "/Photos/DSC_0042.NEF")
metadata.setGPSCoordinates(latitude: 38.7223, longitude: -9.1393)
try await client.writeImageMetadata(metadata, path: "/Photos/DSC_0042.NEF")

try await client.removeImageMetadata(path: "/Photos/IMG_0001.HEIC", to: "/Shared/IMG_0001.HEIC")
```

The new image is written to a temporary file next to the destination and then renamed over it with the OpenSSH POSIX
rename extension. A failure therefore leaves the image, and any file already at the destination, as they were, and
removes the temporary file. The result takes the image's permission bits, but not its owner. An edit copies every byte
of the image that is not metadata, so editing a remote image reads all of it once.

An edit copies the embedded thumbnail. Metadata from `imageMetadata(path:)` already holds it; metadata read from a
handle fetches it from that handle, so keep the handle open until the edit returns, or call `loadingThumbnail()` first.

Before the rename, the new image is flushed to stable storage with `fsync@openssh.com`. For servers without that
extension, pass `synchronizesWithFsync: false`: writes are already in the remote file once the server acknowledges
them, and only the flush is skipped.

To edit between handles you opened yourself, call `writeImageMetadata(_:to:format:options:synchronizesWithFsync:)` or
`removeImageMetadata(to:format:options:synchronizesWithFsync:)` on the source handle, or the equivalent
`EXIFKit.write(_:from:to:format:options:synchronizesWithFsync:)` and
`EXIFKit.strip(from:to:format:options:synchronizesWithFsync:)`. Open the destination for reading as well as writing.
EXIFKit truncates it and writes the new image from the start, so a failure there can leave a partial image:

```swift
let destination = try await client.openFile(
    [.read, .write, .create, .truncate],
    path: "/Photos/DSC_0042-edited.NEF",
    permissions: [.ownerRead, .ownerWrite]
)
try await file.writeImageMetadata(metadata, to: destination)
try await destination.close()
```

Passing the same handle as source and destination throws `SFTPFileHandleForEXIFKitError.sameSourceAndDestination`.
Two different handles on one remote file cannot be told apart, so never use them as source and destination of one edit.

## Format and options

The format is detected from the file's contents; pass `format:`, such as `.nef` or `.heif`, to skip detection.

`options` takes EXIFKit's `ReadOptions`. Its `readAheadBytes` is the block size: the conveniences use 128 KiB, twice
EXIFKit's own default, because each read is a network round trip. Larger blocks mean fewer round trips but more bytes
transferred, and 0 reads exact ranges. `maximumMetadataBytes` and `maximumReadOperations` cap what one extraction may
read, which protects against malformed files that point all over a large remote file:

```swift
let metadata = try await client.imageMetadata(
    path: "/Photos/DSC_0042.NEF",
    format: .nef,
    options: ReadOptions(maximumReadOperations: 64, readAheadBytes: 256 * 1024)
)
```

## Lifetime and concurrency

Metadata read from a handle keeps that handle, so that `readThumbnail()` can fetch the thumbnail later and an edit can
copy it. Close the handle only once you no longer need either; a thumbnail read after the handle or its client is
closed is a misuse: a debug build stops, and a release build throws `MisuseError`. To close it early, keep `try await metadata.loadingThumbnail()` instead, which holds the
thumbnail in memory and no longer refers to the handle.

An SFTP handle has one read/write position, while EXIFKit reads independent parts of a file concurrently. The adapter
therefore runs the operations on each handle one at a time, each seek together with the reads or the write it positions,
also when the metadata's thumbnail and an edit use the same handle at once. It asks libssh2 to read ahead only to the
end of each range. Don't use the handle for anything else while EXIFKit works with it.

## Errors

SFTP failures surface unchanged: for example, `FileTransferErrors.remoteFileNotFound(path:)` when the path does not
exist, and the `MisuseError` a read throws in a release build after the handle or client is closed. Ranges past the end throw EXIFKit's
`FileAccessError.invalidRange(offset:count:size:)`, a file that ends before its reported size throws
`FileAccessError.shortRead(expected:actual:)`, and a server that omits the file size from its attributes throws
`SFTPFileHandleForEXIFKitError.sizeUnavailable`. Files EXIFKit cannot parse, and edits a format cannot hold, such as
EXIF too large for a JPEG, throw EXIFKit's own errors.
